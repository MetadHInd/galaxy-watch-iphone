import Charts
import HealthKit
import SwiftUI

// MARK: - How each figure looks

extension HistoryMetric {
    var hue: Hue {
        switch self {
        case .steps: .green
        case .flights: .amber
        case .meters: .blue
        case .sleep: .violet
        case .heartRate: .rose
        case .workouts: .teal
        }
    }

    var image: String {
        switch self {
        case .steps: "figure.walk"
        case .flights: "figure.stairs"
        case .meters: "point.topleft.down.to.point.bottomright.curvepath"
        case .sleep: "moon.zzz.fill"
        case .heartRate: "heart.fill"
        case .workouts: "figure.run"
        }
    }

    var short: String {
        switch self {
        case .flights: String(localized: "Floors")
        case .meters: String(localized: "Distance")
        case .sleep: String(localized: "Sleep")
        default: label
        }
    }

    func format(_ value: Double) -> String {
        switch self {
        case .meters: WatchFigure.text(.distance, value, .current)
        case .sleep: WatchFigure.text(.sleep, value, .current)
        case .heartRate: WatchFigure.text(.heartRate, value, .current)
        default: WatchFigure.text(.steps, value, .current)
        }
    }

    /// With its unit, for a sentence.
    func written(_ value: Double) -> String {
        switch self {
        case .steps: String(localized: "\(format(value)) steps")
        case .flights: String(localized: "\(format(value)) floors")
        default: format(value)
        }
    }
}

extension SleepStage {
    var title: String {
        switch self {
        case .deep: String(localized: "Deep")
        case .core: String(localized: "Core")
        case .rem: "REM"
        case .asleep: String(localized: "Asleep")
        case .awake: String(localized: "Awake")
        }
    }

    /// Checked to be told apart by color-blind eyes in both modes. The height of each piece says the same.
    var color: Color {
        switch self {
        case .deep: Tone(light: 0x4C52B0, dark: 0x5B62D2).color
        case .core: Color(hex: Hue.teal.pigment)
        case .rem: Color(hex: Hue.violet.pigment)
        case .asleep: Color(hex: Hue.slate.pigment)
        case .awake: Color(hex: Hue.amber.pigment)
        }
    }

    var height: Double {
        switch self {
        case .deep: 1
        case .core: 0.78
        case .rem, .asleep: 0.56
        case .awake: 0.3
        }
    }
}

/// The name of a card, with its icon in color.
struct CardTitle: View {
    let text: String
    let image: String
    let hue: Hue

    var body: some View {
        HStack(spacing: 10) {
            IconBadge(image: image, hue: hue)
            Text(LocalizedStringKey(text)).font(.headline)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Today

/// A stain of paint inside a ring that fills up to the goal.
private struct GoalRing<Content: View>: View {
    let metric: HistoryMetric
    let progress: Double?
    let side: Double
    @ViewBuilder let content: () -> Content
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let line = side * 0.05, part = shown || still ? progress ?? 0 : 0
        ZStack {
            BlotView(seed: UInt64(HistoryMetric.allCases.firstIndex(of: metric) ?? 0) + 40, pigment: metric.hue.pigment)
                .padding(line * 1.6)
            Circle().stroke(Color(hex: metric.hue.pigment).opacity(0.2), lineWidth: line).padding(line / 2)
            Circle().trim(from: 0, to: part)
                .stroke(metric.hue.accent, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .padding(line / 2)
                .opacity(part > 0 ? 1 : 0)
            content()
                // The stain covers this circle completely
                .frame(width: (side - line * 3.2) * Blot.core * 1.75)
        }
        .frame(width: side, height: side)
        .animation(still ? nil : .easeOut(duration: 0.8), value: part)
        .onAppear { shown = true }
    }
}

/// Today at a glance: steps in the middle, distance and floors below, goals one tap away.
struct TodayCard: View {
    @ObservedObject var directory: WatchDirectory
    let watch: WatchDirectory.Watch
    let data: HistorySnapshot
    @State private var editing = false
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        VStack(spacing: 14) {
            figure(.steps, side: type.isAccessibilitySize ? 180 : 256)
            let small = type.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 16)) : AnyLayout(HStackLayout(alignment: .top, spacing: 24))
            small {
                figure(.meters, side: 132)
                figure(.flights, side: 132)
            }
            if let advice {
                Text(advice).font(.subheadline).foregroundStyle(Color.quiet).multilineTextAlignment(.center)
            }
            Button {
                withAnimation(still ? nil : .snappy) { editing.toggle() }
            } label: {
                Label(editing ? String(localized: "Done") : hasGoals ? String(localized: "Change goals") : String(localized: "Set your goals"), systemImage: editing ? "checkmark" : "target")
                    .frame(minHeight: 32)
            }
            .buttonStyle(.bordered).buttonBorderShape(.capsule).tint(Hue.green.accent)
            if editing { GoalEditor(directory: directory, watch: watch) }
        }
        .frame(maxWidth: .infinity)
        .sensoryFeedback(.selection, trigger: editing)
    }

    private var hasGoals: Bool { DailyGoal.metrics.contains { goal($0) != nil } }

    private func goal(_ metric: HistoryMetric) -> Int? { watch.goals?[metric.rawValue] }

    /// One line for all three: they are measured together.
    private var advice: String? {
        if let metric = DailyGoal.metrics.first(where: { data.unavailable.contains($0) }) { return metric.advice(unavailable: true) }
        return DailyGoal.metrics.first { data.today[$0] == nil }?.advice(unavailable: false)
    }

    private func figure(_ metric: HistoryMetric, side: Double) -> some View {
        let value = data.today[metric], target = goal(metric)
        let unreadable = data.unavailable.contains(metric) && value == nil
        let progress = DailyGoal.progress(value, goal: target)
        let amount = unreadable ? String(localized: "Locked") : metric.format(value ?? 0)
        let big = metric == .steps
        return VStack(spacing: 4) {
            GoalRing(metric: metric, progress: progress, side: side) {
                VStack(spacing: 2) {
                    Image(systemName: metric.image).font(big ? .title2 : .body).foregroundStyle(metric.hue.accent)
                    if !type.isAccessibilitySize {
                        Text(amount)
                            .font(.system(big ? .largeTitle : .headline, design: .rounded).bold().monospacedDigit())
                            .contentTransition(.numericText())
                        if big { Text(target.map { String(localized: "of \(metric.format(Double($0)))") } ?? String(localized: "steps today")).font(.subheadline) }
                    }
                }
                .lineLimit(1).minimumScaleFactor(0.5)
            }
            if type.isAccessibilitySize { Text(amount).font(.title.bold()) }
            if !big || type.isAccessibilitySize { Text(metric.short).font(.subheadline.bold()) }
            if progress == 1 {
                Label("Goal reached", systemImage: "checkmark.seal.fill").font(.footnote).foregroundStyle(metric.hue.accent)
            } else if let target, !big || type.isAccessibilitySize {
                Text("of \(metric.format(Double(target)))").font(.footnote).foregroundStyle(Color.quiet)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(metric.short) today")
        .accessibilityValue((unreadable ? String(localized: "Apple Health could not be read") : metric.format(value ?? 0))
            + (target.map { String(localized: ", \(Int((progress ?? 0) * 100)) percent of your goal of \(metric.format(Double($0)))") } ?? String(localized: ", no goal set")))
    }
}

/// All of today's steps, whoever counted them. Asks before reading what other devices saved.
struct StepSourcesCard: View {
    /// Changes when the figures above were read again.
    let updated: Date
    @State private var steps: DaySteps?
    @State private var asks = false
    private let store = HKHealthStore()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardTitle(text: "All your steps", image: HistoryMetric.steps.image, hue: .green)
            if asks {
                Text("The ring counts only what the watch saw. With your permission, this adds the steps of your iPhone.").font(.subheadline)
                Button {
                    Task { await DayStepsReader.ask(store); await read() }
                } label: { Text("Add my iPhone’s steps").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent).tint(Color.action).controlSize(.large)
            } else if let steps {
                Text(steps.total.formatted()).font(.system(.largeTitle, design: .rounded).bold().monospacedDigit())
                    .accessibilityLabel("\(steps.total) steps today in Apple Health")
                line(String(localized: "Watch"), "applewatch", steps.watch)
                line("iPhone", "iphone", steps.phone)
                if steps.others > 0 { line(String(localized: "Other apps"), "app.badge", steps.others) }
                Text(steps.phone == 0
                     ? String(localized: "No iPhone steps. If you carried it, allow Steps in the Health app: your picture, Apps, WearBridge.")
                     : String(localized: "Each one counts only while you carry it. Apple Health joins them and counts a walk with both only once."))
                    .font(.footnote).foregroundStyle(Color.quiet)
            } else {
                Text("Unlock your iPhone to read them.").font(.subheadline).foregroundStyle(Color.quiet)
            }
        }
        .homeCard()
        .task(id: updated) { await read() }
    }

    private func read() async {
        asks = await DayStepsReader.needsAsking(store)
        steps = asks ? nil : await DayStepsReader.today(store)
    }

    private func line(_ name: String, _ image: String, _ count: Int) -> some View {
        LabeledContent { Text(count.formatted()).monospacedDigit() } label: { Label(name, systemImage: image) }
            .font(.subheadline).accessibilityElement(children: .combine)
    }
}

/// Every goal with minus, plus and its number. Each change is saved at once.
struct GoalEditor: View {
    @ObservedObject var directory: WatchDirectory
    let watch: WatchDirectory.Watch
    /// What is being written, until it is saved.
    @State private var typed: [HistoryMetric: String] = [:]
    @FocusState private var focus: HistoryMetric?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(DailyGoal.metrics, id: \.self) { row($0) }
            Text("Saved as you change them, on this iPhone, for \(watch.title). An empty goal is off.")
                .font(.footnote).foregroundStyle(Color.quiet)
        }
        .homeCard()
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focus = nil }
            }
        }
        .onChange(of: focus) { old, _ in if let old { save(old) } }
        .onDisappear { for metric in DailyGoal.metrics { save(metric) } }
    }

    private func goal(_ metric: HistoryMetric) -> Int? {
        directory.selected?.id == watch.id ? directory.selected?.goals?[metric.rawValue] : watch.goals?[metric.rawValue]
    }

    private func name(_ metric: HistoryMetric) -> String {
        switch metric {
        case .meters: String(localized: "Distance, in meters")
        case .flights: String(localized: "Floors")
        default: String(localized: "Steps")
        }
    }

    private func row(_ metric: HistoryMetric) -> some View {
        let current = goal(metric)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label { Text(name(metric)) } icon: { Image(systemName: metric.image).foregroundStyle(metric.hue.accent) }
                    .font(.subheadline.bold())
                Spacer()
                if current != nil {
                    Button("Turn off") {
                        typed[metric] = nil
                        directory.setGoal(nil, for: metric, watch: watch.id)
                    }
                    .font(.subheadline).frame(minHeight: 44)
                    .accessibilityLabel("Turn off the goal of \(metric.short.lowercased())")
                }
            }
            HStack(spacing: 10) {
                stepper(metric, up: false).disabled(current == nil)
                TextField("Off", text: Binding(get: { typed[metric] ?? current.map(String.init) ?? "" }, set: { typed[metric] = $0 }))
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.center)
                    .font(.system(.title3, design: .rounded).bold().monospacedDigit())
                    .focused($focus, equals: metric)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Color.page, in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityLabel("Daily goal, \(name(metric))")
                stepper(metric, up: true)
            }
            if let text = typed[metric], DailyGoal.typed(text) == .invalid {
                Text("Use a whole number from 1 to 100,000.").font(.footnote).foregroundStyle(Hue.rose.accent)
            }
        }
    }

    private func stepper(_ metric: HistoryMetric, up: Bool) -> some View {
        Button {
            save(metric)
            typed[metric] = nil
            directory.setGoal(DailyGoal.changed(goal(metric), metric, up: up), for: metric, watch: watch.id)
        } label: {
            Image(systemName: up ? "plus" : "minus").font(.headline).foregroundStyle(Color.onTint)
                .frame(width: 52, height: 44)
                .background(metric.hue.fill, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(up ? "Raise the goal of \(metric.short.lowercased())" : "Lower the goal of \(metric.short.lowercased())" as LocalizedStringKey)
    }

    /// A number that cannot be a goal stays on screen with its reason, and nothing changes.
    private func save(_ metric: HistoryMetric) {
        guard let text = typed[metric] else { return }
        switch DailyGoal.typed(text) {
        case .off: directory.setGoal(nil, for: metric, watch: watch.id)
        case .amount(let amount): directory.setGoal(amount, for: metric, watch: watch.id)
        case .invalid: return
        }
        typed[metric] = nil
    }
}

// MARK: - Heart rate

struct HeartCard: View {
    let data: HistorySnapshot
    @State private var touched: Date?

    var body: some View {
        let picked = touched.flatMap { data.pulse?.nearest(to: $0) }
        VStack(alignment: .leading, spacing: 8) {
            CardTitle(text: "Heart rate", image: HistoryMetric.heartRate.image, hue: .rose)
            if let last = data.latestHeartRate {
                Text(HistoryMetric.heartRate.format(last.value))
                    .font(.system(.largeTitle, design: .rounded).bold().monospacedDigit())
                Text("Last measured \(last.start.formatted(date: Calendar.current.isDateInToday(last.start) ? .omitted : .abbreviated, time: .shortened))")
                    .font(.subheadline).foregroundStyle(Color.quiet)
                if let line = data.pulse {
                    chart(line, picked: picked)
                    Text(caption(line, picked: picked))
                        .font(.footnote).foregroundStyle(Color.quiet)
                }
            } else {
                let unreadable = data.unavailable.contains(.heartRate)
                Text(unreadable ? String(localized: "Locked") : HistoryMetric.heartRate.format(0))
                    .font(.system(.largeTitle, design: .rounded).bold())
                Text(HistoryMetric.heartRate.advice(unavailable: unreadable)).font(.subheadline).foregroundStyle(Color.quiet)
            }
        }
        .homeCard()
    }

    private func caption(_ line: HeartLine, picked: HeartLine.Point?) -> String {
        let beats = HistoryMetric.heartRate
        if let picked {
            return String(localized: "Around \(picked.at.formatted(date: .omitted, time: .shortened)): \(beats.format(picked.bpm)) on average")
        }
        return String(localized: "Last 24 hours: from \(beats.format(line.low)) to \(beats.format(line.high)). Tap the line to read it.")
    }

    private func chart(_ line: HeartLine, picked: HeartLine.Point?) -> some View {
        let end = data.interval.end, color = Hue.rose.accent
        let marks = line.alone + [picked ?? line.points.last].compactMap { $0 }
        return Chart {
            ForEach(line.points) { point in
                LineMark(x: .value("Time", point.at), y: .value("Beats per minute", point.bpm), series: .value("Stretch", point.run))
                    .interpolationMethod(.monotone)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .foregroundStyle(color)
            }
            ForEach(Array(marks.enumerated()), id: \.offset) { _, point in
                PointMark(x: .value("Time", point.at), y: .value("Beats per minute", point.bpm))
                    .symbolSize(point == picked ? 90 : 45).foregroundStyle(color)
            }
        }
        .chartXScale(domain: end.addingTimeInterval(-HealthHistoryReader.heartRateLookback)...end)
        .chartYScale(domain: max(0, line.low - 10)...(line.high + 10))
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in AxisValueLabel(format: .dateTime.hour()) } }
        .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) }
        .chartXSelection(value: $touched)
        .chartGesture { chart in SpatialTapGesture().onEnded { chart.selectXValue(at: $0.location.x) } }
        .frame(height: 110)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Heart rate, last 24 hours")
        .accessibilityValue("From \(HistoryMetric.heartRate.format(line.low)) to \(HistoryMetric.heartRate.format(line.high))")
    }
}

// MARK: - Sleep

struct SleepCard: View {
    let data: HistorySnapshot
    let nonce: UInt32
    let reader: HealthHistoryReader
    /// The night being looked at. Nil is the last one.
    @State private var chosen: Date?
    @State private var pulse: SleepNight.Pulse?
    @ScaledMetric(relativeTo: .subheadline) private var column = 130.0

    init(data: HistorySnapshot, nonce: UInt32, reader: HealthHistoryReader = HealthHistoryReader()) {
        self.data = data
        self.nonce = nonce
        self.reader = reader
    }

    /// Today always, so a night that has not arrived shows too.
    private var days: [Date] { data.nights.map(\.day).filter { $0 != data.day } + [data.day] }
    private var index: Int { chosen.flatMap(days.firstIndex) ?? days.count - 1 }
    private var night: SleepNight? { data.nights.first { $0.day == days[index] } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            CardTitle(text: index == days.count - 1 ? "Last night" : "Earlier night", image: HistoryMetric.sleep.image, hue: .violet)
            if days.count > 1 { choice }
            if let night {
                Text(hours(night.asleep)).font(.system(.largeTitle, design: .rounded).bold().monospacedDigit())
                    .accessibilityLabel("Asleep for \(hours(night.asleep))")
                Text("Asleep from \(time(night.start)) to \(time(night.end))").font(.subheadline).foregroundStyle(Color.quiet)
                bar(night)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: column), alignment: .leading)], alignment: .leading, spacing: 8) {
                    ForEach(SleepStage.allCases.filter { night.time(in: $0) > 0 }, id: \.self) { stage in
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 3).fill(stage.color).frame(width: 12, height: 12)
                            Text(stage.title)
                            Text(hours(night.time(in: stage))).foregroundStyle(Color.quiet).monospacedDigit()
                        }
                        .font(.subheadline)
                        .accessibilityElement(children: .combine)
                    }
                }
                Text(night.wakes == 0 ? "No wake-ups measured" : night.wakes == 1 ? "Woke up once" : "Woke up \(night.wakes) times" as LocalizedStringKey).font(.subheadline)
                if let pulse {
                    let beats = HistoryMetric.heartRate
                    Text("Heart rate asleep: \(beats.format(pulse.average)) on average, \(beats.format(pulse.low)) at the lowest").font(.subheadline)
                }
                if night.time(in: .asleep) > 0 {
                    Text("“Asleep” has no stages: Samsung works them out on an Android phone, not on the watch.").font(.footnote).foregroundStyle(Color.quiet)
                }
                if night.other >= 60 {
                    Text("Also \(hours(night.other)) of sleep at another time.").font(.footnote).foregroundStyle(Color.quiet)
                }
            } else {
                let unreadable = data.unavailable.contains(.sleep)
                Text(unreadable ? String(localized: "Locked") : hours(0)).font(.system(.largeTitle, design: .rounded).bold())
                Text(HistoryMetric.sleep.advice(unavailable: unreadable)).font(.subheadline).foregroundStyle(Color.quiet)
            }
        }
        .homeCard()
        .sensoryFeedback(.selection, trigger: chosen)
        .task(id: night) {
            pulse = nil
            guard let night else { return }
            let read = try? await reader.pulse(of: night, nonce: nonce)
            if !Task.isCancelled { pulse = read }
        }
    }

    /// The day you woke up, with arrows to the nights around it.
    private var choice: some View {
        HStack {
            arrow("chevron.left", "Previous night", to: index - 1)
            Text(days[index].formatted(.dateTime.weekday(.wide).day().month(.wide)))
                .font(.subheadline.bold()).multilineTextAlignment(.center).frame(maxWidth: .infinity)
            arrow("chevron.right", "Next night", to: index + 1)
        }
    }

    private func arrow(_ image: String, _ name: LocalizedStringKey, to other: Int) -> some View {
        Button { chosen = days[other] } label: {
            Image(systemName: image).font(.headline).foregroundStyle(Hue.violet.accent).frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!days.indices.contains(other))
        .opacity(days.indices.contains(other) ? 1 : 0.3)
        .accessibilityLabel(name)
    }

    /// The night from left to right: the deeper the sleep, the taller the paint.
    private func bar(_ night: SleepNight) -> some View {
        VStack(spacing: 4) {
            Canvas { context, size in
                let scale = size.width / max(night.end.timeIntervalSince(night.start), 1)
                for piece in night.pieces {
                    let height = size.height * piece.stage.height
                    let width = max(piece.duration * scale - 1.5, 1)
                    let box = CGRect(x: piece.start.timeIntervalSince(night.start) * scale, y: size.height - height, width: width, height: height)
                    context.fill(Path(roundedRect: box, cornerRadius: min(4, width / 2)), with: .color(piece.stage.color))
                }
            }
            .frame(height: 72)
            HStack {
                Text(time(night.start))
                Spacer()
                Text(time(night.end))
            }
            .font(.caption).foregroundStyle(Color.quiet)
        }
        .accessibilityHidden(true)
    }

    private func hours(_ seconds: TimeInterval) -> String { HistoryMetric.sleep.format(seconds / 3600) }

    private func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
}
