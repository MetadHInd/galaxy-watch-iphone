import SwiftUI

/// The whole route, to zoom and review point by point. Workout cards ask for
/// their own small drawing with `RoutePreview`. Nothing is kept or sent.
struct WorkoutRouteView: View {
    let workout: HistoryWorkout
    let nonce: UInt32
    @ObservedObject var directory: WatchDirectory
    @Environment(\.scenePhase) private var scene
    @State private var request = UUID()
    @State private var state = LoadState.loading

    private enum LoadState {
        case loading, missing, invalid, failed
        case loaded(RouteDrawing)
    }

    var body: some View {
        Group {
            if scene == .active && directory.selected?.nonce == nonce {
                switch state {
                case .loading:
                    ProgressView("Loading saved route…")
                case .missing:
                    unavailable("No saved route", "No matching route was returned for this workout. Some workouts have no accessible GPS samples.")
                case .invalid:
                    unavailable("No usable points", "The saved route has no valid locations within the workout time.")
                case .failed:
                    unavailable("Route unavailable", "Unlock your iPhone and try again. Very large routes may exceed the display limit.")
                case .loaded(let drawing):
                    RouteMap(drawing: drawing, workout: workout)
                }
            } else {
                Color.page.ignoresSafeArea()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.page)
        .navigationTitle("Workout route")
        .navigationBarTitleDisplayMode(.inline)
        .privacySensitive()
        .task(id: scene == .active && directory.selected?.nonce == nonce ? request : nil) {
            state = .loading
            guard scene == .active, directory.selected?.nonce == nonce else { return }
            let current = request
            do {
                let drawing = try await RouteDrawing.load(workout: workout, nonce: nonce)
                try Task.checkCancellation()
                guard current == request, scene == .active, directory.selected?.nonce == nonce else { return }
                if let drawing { state = drawing.trace.points.isEmpty ? .invalid : .loaded(drawing) }
                else { state = .missing }
            } catch {
                if !Task.isCancelled && current == request { state = .failed }
            }
        }
        .onDisappear { state = .loading }
    }

    private func unavailable(_ title: LocalizedStringKey, _ message: LocalizedStringKey) -> some View {
        ContentUnavailableView {
            Label(title, systemImage: "map")
        } description: { Text(message) } actions: {
            Button("Try again") { request = UUID() }
                .buttonStyle(.borderedProminent).tint(Color.action)
        }
    }
}

/// The route as a small drawing, and no space at all when the workout has none.
struct RoutePreview: View {
    let workout: HistoryWorkout
    let nonce: UInt32
    let height: Double
    @State private var drawing: RouteDrawing?
    @Environment(\.scenePhase) private var scene

    var body: some View {
        // A stack, so the task also runs while there is nothing to show
        VStack(spacing: 0) {
            if let drawing { RouteSketch(drawing: drawing).frame(height: height) }
        }
        .frame(maxWidth: .infinity)
        .task(id: scene == .active) {
            guard scene == .active, drawing == nil else { return }
            guard let loaded = try? await RouteDrawing.load(workout: workout, nonce: nonce),
                  !Task.isCancelled, loaded.trace.points.count > 1 else { return }
            drawing = loaded
        }
    }
}

private struct RouteSketch: View {
    let drawing: RouteDrawing

    var body: some View {
        Canvas { context, size in
            let trace = drawing.trace, box = trace.bounds
            let scale = min((size.width - 48) / max(box.width, 10), (size.height - 36) / max(box.height, 10))
            guard scale > 0, let first = trace.projected.first, let last = trace.projected.last else { return }
            let fit = CGAffineTransform(a: scale, b: 0, c: 0, d: scale,
                                        tx: size.width / 2 - box.midX * scale, ty: size.height / 2 - box.midY * scale)
            let path = drawing.path.applying(fit)
            // A wide wash under the line, like a brush that went over it first
            context.stroke(path, with: .color(Color(hex: Hue.teal.pigment).opacity(0.25)),
                           style: StrokeStyle(lineWidth: 14, lineCap: .round, lineJoin: .round))
            context.stroke(path, with: .color(Hue.teal.accent), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            for (point, hue) in [(first, Hue.green), (last, Hue.amber)] {
                let at = point.applying(fit)
                context.fill(Path(ellipseIn: CGRect(x: at.x - 7, y: at.y - 7, width: 14, height: 14)), with: .color(Color.card))
                context.fill(Path(ellipseIn: CGRect(x: at.x - 5, y: at.y - 5, width: 10, height: 10)), with: .color(hue.accent))
            }
        }
        .background(Color(hex: Hue.teal.pigment).opacity(0.1))
        .accessibilityElement()
        .accessibilityLabel("Drawing of the route, north up")
    }
}

struct RouteDrawing {
    let trace: RouteTrace
    let path: Path

    static func load(workout: HistoryWorkout, nonce: UInt32) async throws -> Self? {
        guard workout.end >= workout.start else { throw CocoaError(.fileReadCorruptFile) }
        let samples = try await WorkoutRouteReader().load(workout: workout, nonce: nonce)
        guard !samples.isEmpty else { return nil }
        let trace = RouteTrace(points: samples, interval: DateInterval(start: workout.start, end: workout.end))
        var path = Path()
        for indices in try trace.drawingIndices() {
            guard let first = indices.first else { continue }
            let point = trace.projected[first]
            path.move(to: point)
            // A zero-length subpath with round caps represents an isolated fix.
            if indices.count == 1 { path.addLine(to: point) }
            for i in indices.dropFirst() { path.addLine(to: trace.projected[i]) }
        }
        return Self(trace: trace, path: path)
    }
}

private struct RouteMap: View {
    let drawing: RouteDrawing
    let workout: HistoryWorkout
    @State private var zoom = 1
    @State private var cursor = 0.0
    private var trace: RouteTrace { drawing.trace }
    private var index: Int { min(Int(cursor.rounded()), trace.points.count - 1) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(LocalizedStringKey(workout.title)).font(.title2.bold())
                Text(workout.start.formatted()).foregroundStyle(Color.quiet)
                map
                HStack {
                    Label("First", systemImage: "circle.fill").foregroundStyle(Hue.green.accent)
                    Label("Last", systemImage: "square.fill").foregroundStyle(Hue.amber.accent)
                    Spacer()
                    Label("Selected", systemImage: "circle")
                }.font(.caption)
                if trace.points.count > 1 {
                    Picker("Zoom", selection: $zoom) {
                        ForEach([1, 2, 4, 8, 16], id: \.self) { Text("\($0)×").tag($0) }
                    }.pickerStyle(.segmented)
                    LabeledContent("Recorded at", value: selectedTime)
                    Slider(value: $cursor, in: 0...Double(trace.points.count - 1), step: 1)
                        .accessibilityLabel("Recorded point")
                        .accessibilityValue(selectedTime)
                    Text("Drag to review recorded points. Zoom follows the selected point.")
                        .font(.footnote).foregroundStyle(Color.quiet)
                } else {
                    Text("Only one point was recorded, so there is no path to draw.")
                    Text(selectedTime)
                }
                Divider()
                LabeledContent("Recorded points", value: trace.points.count.formatted())
                if trace.segments.count > 1 {
                    Text("\(trace.segments.count) separate sections. Breaks indicate invalid readings or gaps longer than two minutes.")
                }
                Text("WearBridge · Apple Health. This north-up map is drawn locally without street tiles or live location. The scale is approximate.")
                    .font(.footnote).foregroundStyle(Color.quiet)
            }.padding()
        }
    }

    private var selectedTime: String {
        trace.points[index].date.formatted(date: .abbreviated, time: .standard)
    }

    private var map: some View {
        Canvas { context, size in
            let transform = trace.transform(size: size, zoom: CGFloat(zoom), index: index)
            // Transform the context, keeping the prepared geometry unchanged
            // while scrubbing. All sections and isolated fixes use one stroke.
            var plot = context
            plot.concatenate(transform)
            plot.stroke(drawing.path, with: .color(Hue.teal.accent),
                        style: StrokeStyle(lineWidth: 4 / transform.a, lineCap: .round, lineJoin: .round))
            func box(_ i: Int, _ radius: CGFloat) -> CGRect {
                let point = trace.projected[i].applying(transform)
                return CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
            }
            context.fill(Path(ellipseIn: box(0, 9)), with: .color(Hue.green.accent))
            if trace.points.count > 1 { context.fill(Path(box(trace.points.count - 1, 6)), with: .color(Hue.amber.accent)) }
            context.stroke(Path(ellipseIn: box(index, 13)), with: .foreground, lineWidth: 2)
            let meters = 70 / Double(transform.a)
            let scale = meters >= 1000
                ? "\((meters / 1000).formatted(.number.precision(.fractionLength(1)))) km"
                : "\(meters.formatted(.number.precision(.fractionLength(0...2)))) m"
            context.fill(Path(CGRect(x: 12, y: size.height - 16, width: 70, height: 2)), with: .foreground)
            context.draw(Text(scale).font(.caption), at: CGPoint(x: 12, y: size.height - 20), anchor: .bottomLeading)
        }
        .aspectRatio(1, contentMode: .fit)
        .background(Color.card)
        .overlay(alignment: .topTrailing) { Label("N", systemImage: "arrow.up").font(.caption.bold()).padding(10) }
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("North-up workout route, \(trace.points.count) points, \(trace.segments.count) sections, \(zoom) times zoom")
    }
}
