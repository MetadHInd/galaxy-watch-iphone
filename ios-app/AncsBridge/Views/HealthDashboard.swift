import Charts
import Combine
import SwiftUI

struct HealthDashboard: View {
    @ObservedObject var directory: WatchDirectory
    let health: HealthSyncManager
    let selected: Bool
    @State private var historyRefresh = UUID()
    @Environment(\.scenePhase) private var scene

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    HealthAccessCard(health: health)
                    if let watch = directory.selected, let nonce = watch.nonce {
                        InstallationHistory(directory: directory, watch: watch, nonce: nonce, health: health,
                                            selected: selected, refresh: $historyRefresh)
                    } else {
                        PageEmblem(title: "Waiting for a watch", detail: "Choose your watch on Home and connect it once. Its steps, heart rate and sleep will appear here.", image: "applewatch", hue: .rose)
                            .padding(.vertical, 24)
                    }
                    HealthSyncCard(health: health)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("About these figures").font(.subheadline.bold()).accessibilityAddTraits(.isHeader)
                        Text("Except “All your steps”, they are the records WearBridge saved in Apple Health for this watch installation. Gaps can happen after a restart or while records wait.")
                        Text("Distance does not include workouts. The sleep bars count each day from midnight to midnight, so they can differ from last night.")
                        Text("You can change what WearBridge may save in the Health app: your picture, Apps, WearBridge.")
                    }
                    .font(.footnote).foregroundStyle(Color.quiet)
                }.padding()
            }
            .background(Color.page)
            .navigationTitle("Health")
            .refreshable { health.refreshAuthorization(); historyRefresh = UUID() }
            .privacySensitive()
        }
        // A change of watch or reinstall must also dismiss any open detail page.
        .id(directory.selected?.nonce)
        .overlay {
            if scene != .active {
                Color.page.ignoresSafeArea()
                    .overlay { Label("Health", systemImage: "heart.fill").foregroundStyle(Color.quiet) }
            }
        }
    }
}

private struct InstallationHistory: View {
    @ObservedObject var directory: WatchDirectory
    let watch: WatchDirectory.Watch
    let nonce: UInt32
    let health: HealthSyncManager
    let selected: Bool
    @Environment(\.scenePhase) private var scene
    @State private var range = HistoryRange.week
    @State private var metric = HistoryMetric.steps
    @State private var snapshot: HistorySnapshot?
    @Binding var refresh: UUID
    @State private var loading = false
    @State private var failed = false
    @State private var loadedSave: Date?
    @State private var needsRefresh = false
    @State private var selectedDate: Date?
    private struct Request: Equatable {
        let range: HistoryRange
        let refresh: UUID
        let active: Bool
    }

    var body: some View {
        let request = Request(range: range, refresh: refresh, active: selected && scene == .active)
        VStack(alignment: .leading, spacing: 16) {
            header
            if let data = snapshot {
                TodayCard(directory: directory, watch: watch, data: data)
                StepSourcesCard(updated: data.interval.end)
                HeartCard(data: data)
                SleepCard(data: data, nonce: nonce)
            } else if failed {
                VStack(alignment: .leading, spacing: 12) {
                    Label("Couldn’t load your history", systemImage: "lock.fill").font(.headline)
                    Text("Unlock your iPhone and try again.").font(.subheadline).foregroundStyle(Color.quiet)
                    Button { refresh = UUID() } label: { Text("Try again").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent).tint(Color.action).controlSize(.large)
                }
                .homeCard()
            } else {
                ProgressView("Reading Apple Health…").frame(maxWidth: .infinity, minHeight: 240)
            }
            if !failed {
                VStack(alignment: .leading, spacing: 14) {
                    Text(range.title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    Picker("Date range", selection: $range) {
                        ForEach(HistoryRange.allCases, id: \.self) { Text($0.name).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    if let data = snapshot, data.range == range {
                        TrendCard(data: data, goals: watch.goals ?? [:], metric: $metric, selectedDate: $selectedDate)
                    } else {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 240)
                            .accessibilityLabel("Reading \(range.name)")
                    }
                }
                if let data = snapshot, data.range == range {
                    WorkoutsSection(data: data, watch: watch, nonce: nonce, directory: directory)
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            snapshot = nil
            refresh = UUID()
        }
        .onChange(of: metric) { _, _ in selectedDate = nil }
        .onChange(of: range) { _, _ in selectedDate = nil }
        // Schedule at most one follow-up per burst. A continuous stream of
        // successful saves cannot cancel a running query or postpone it forever.
        .onReceive(health.$lastSync.removeDuplicates()) { saved in
            if request.active && !needsRefresh && saved != loadedSave { needsRefresh = true }
        }
        .task(id: request.active && !loading && needsRefresh) {
            guard request.active, !loading, needsRefresh else { return }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            guard !Task.isCancelled else { return }
            refresh = UUID()
        }
        .task(id: request) {
            guard request.active else { loading = false; return }
            loading = true
            failed = false
            loadedSave = health.lastSync
            needsRefresh = false
            do {
                let next = try await HistorySnapshot.load(nonce: nonce, range: request.range)
                try Task.checkCancellation()
                guard directory.selected?.nonce == nonce else { return }
                snapshot = next
            } catch is CancellationError { return }
            catch {
                guard !Task.isCancelled else { return }
                snapshot = nil
                failed = true
            }
            loading = false
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                SectionTitle("Today")
                Text(snapshot.map { String(localized: "\(watch.title), updated \($0.interval.end.formatted(date: .omitted, time: .shortened))") } ?? watch.title)
                    .font(.footnote).foregroundStyle(Color.quiet)
            }
            Spacer()
            if loading {
                ProgressView().frame(width: 44, height: 44).accessibilityLabel("Updating history")
            } else {
                Button { refresh = UUID() } label: {
                    Image(systemName: "arrow.clockwise").font(.headline).foregroundStyle(Color.onTint)
                        .frame(width: 44, height: 44).background(Hue.teal.fill, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Refresh")
            }
        }
    }
}

private extension HistoryRange {
    var title: String {
        switch self {
        case .week: String(localized: "Your week")
        case .month: String(localized: "Your month")
        case .year: String(localized: "Your year")
        }
    }
}

// MARK: - Bars

/// One figure over time: soft bars, the goal as a line, today in full color.
struct TrendCard: View {
    let data: HistorySnapshot
    let goals: [String: Int]
    @Binding var metric: HistoryMetric
    @Binding var selectedDate: Date?

    private var monthly: Bool { data.range == .year }
    private var unit: Calendar.Component { monthly ? .month : .day }
    private var buckets: [HistoryBucket] { data.trends[metric] ?? [] }
    /// Daily goals say nothing about a whole month.
    private var goal: Int? { monthly ? nil : goals[metric.rawValue] }
    /// The bar that was tapped, or the current one.
    private var index: Int? {
        selectedDate.flatMap { date in
            buckets.firstIndex { Calendar.current.isDate($0.date, equalTo: date, toGranularity: unit) }
        } ?? buckets.indices.last
    }

    var body: some View {
        let summary = TrendSummary(buckets, goal: goal)
        VStack(alignment: .leading, spacing: 14) {
            choices
            if summary.measured == 0 {
                let unreadable = data.unavailable.contains(metric)
                Text(unreadable ? String(localized: "Locked") : metric.format(0)).font(.system(.largeTitle, design: .rounded).bold())
                Text(unreadable ? metric.advice(unavailable: true)
                     : String(localized: "Nothing measured in these \(data.range.name). Wear the watch and keep it near the iPhone."))
                    .font(.subheadline).foregroundStyle(Color.quiet)
            } else {
                if let index { reading(index) }
                chart
                facts(summary)
                DisclosureGroup(monthly ? "Show every month" : "Show every day") {
                    ForEach(buckets.reversed()) { bucket in
                        LabeledContent(period(bucket.date), value: metric.format(bucket.value ?? 0)
                            + (bucket.value == nil ? String(localized: ", not measured") : ""))
                            .font(.subheadline).padding(.vertical, 2)
                    }
                }
                .font(.subheadline.bold()).tint(metric.hue.accent)
            }
        }
        .homeCard()
        .sensoryFeedback(.selection, trigger: selectedDate)
    }

    private var choices: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(HistorySnapshot.chartMetrics, id: \.self) { item in
                    Button { metric = item } label: {
                        Label(item.short, systemImage: item.image)
                            .font(.subheadline.bold())
                            .padding(.horizontal, 12).frame(minHeight: 44)
                            .foregroundStyle(item == metric ? Color.onTint : Color.quiet)
                            .background(item == metric ? item.hue.fill : Color.page, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(item == metric ? .isSelected : [])
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    /// The exact figure of one bar, with arrows for who cannot hit a thin one.
    private func reading(_ index: Int) -> some View {
        let bucket = buckets[index]
        return HStack {
            arrow("chevron.left", monthly ? "Previous month" : "Previous day", to: index - 1)
            VStack(spacing: 2) {
                Text(metric.written(bucket.value ?? 0))
                    .font(.system(.title, design: .rounded).bold().monospacedDigit())
                    .minimumScaleFactor(0.6)
                Text(period(bucket.date) + (bucket.value == nil ? String(localized: ", nothing measured") : ""))
                    .font(.subheadline).foregroundStyle(Color.quiet)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            arrow("chevron.right", monthly ? "Next month" : "Next day", to: index + 1)
        }
    }

    private func arrow(_ image: String, _ name: LocalizedStringKey, to index: Int) -> some View {
        Button { selectedDate = buckets[index].date } label: {
            Image(systemName: image).font(.headline).foregroundStyle(metric.hue.accent).frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!buckets.indices.contains(index))
        .opacity(buckets.indices.contains(index) ? 1 : 0.3)
        .accessibilityLabel(name)
    }

    private var chart: some View {
        let end = Calendar.current.dateInterval(of: unit, for: data.interval.end)?.end ?? data.interval.end
        // Kilometers and hours read better than meters on an axis
        let scale = metric == .meters ? 0.001 : 1
        let chosen = index.map { buckets[$0].id }, now = buckets.last?.id
        let pigment = Color(hex: metric.hue.pigment)
        return Chart {
            ForEach(buckets) { bucket in
                if let value = bucket.value {
                    BarMark(x: .value("Period", bucket.date, unit: unit), y: .value(metric.short, value * scale), width: .ratio(0.72))
                        .cornerRadius(5)
                        .foregroundStyle(bucket.id == chosen ? metric.hue.accent : pigment.opacity(bucket.id == now ? 1 : 0.5))
                        .accessibilityLabel(period(bucket.date))
                        .accessibilityValue(metric.written(value))
                }
            }
            if let goal {
                RuleMark(y: .value("Goal", Double(goal) * scale))
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    .foregroundStyle(Color.quiet)
                    .annotation(position: .top, alignment: .leading, spacing: 2) {
                        Text("Goal \(metric.format(Double(goal)))").font(.caption).foregroundStyle(Color.quiet)
                    }
            }
        }
        .chartXSelection(value: $selectedDate)
        // A tap stays chosen, and scrolling the page over the bars still works
        .chartGesture { chart in SpatialTapGesture().onEnded { chart.selectXValue(at: $0.location.x) } }
        .chartXScale(domain: data.interval.start...end)
        .chartXAxis {
            switch data.range {
            case .week: AxisMarks(values: .stride(by: .day)) { _ in AxisValueLabel(format: .dateTime.weekday(.abbreviated), centered: true) }
            case .month: AxisMarks(values: .stride(by: .day, count: 7)) { _ in AxisValueLabel(format: .dateTime.month(.abbreviated).day()) }
            case .year: AxisMarks(values: .stride(by: .month)) { _ in AxisValueLabel(format: .dateTime.month(.narrow), centered: true) }
            }
        }
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                AxisGridLine().foregroundStyle(Color.quiet.opacity(0.2))
                AxisValueLabel()
            }
        }
        .frame(height: 180)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(monthly ? "\(metric.short) by month" : "\(metric.short) by day" as LocalizedStringKey)
    }

    private func facts(_ summary: TrendSummary) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let average = summary.average {
                let figure = metric.written(average.rounded(for: metric))
                Text(monthly ? "\(figure) on an average month" : "\(figure) on an average day" as LocalizedStringKey).font(.subheadline.bold())
            }
            if goal != nil {
                Label("Goal reached on \(summary.reached) of \(summary.periods) days", systemImage: "target").font(.subheadline)
            }
            Text(monthly
                 ? "\(metric.written(summary.total)) in total. Measured on \(summary.measured) of \(summary.periods) months, and this month is not over. The average leaves out this month and those without data."
                 : "\(metric.written(summary.total)) in total. Measured on \(summary.measured) of \(summary.periods) days, and this day is not over. The average leaves out this day and those without data." as LocalizedStringKey)
                .font(.footnote).foregroundStyle(Color.quiet)
        }
    }

    private func period(_ date: Date) -> String {
        if monthly { return date.formatted(.dateTime.month(.wide).year()) }
        if Calendar.current.isDateInToday(date) { return String(localized: "Today") }
        return date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }
}

private extension Double {
    /// An average of steps or floors is written without decimals.
    func rounded(for metric: HistoryMetric) -> Double { [.steps, .flights].contains(metric) ? rounded() : self }
}

// MARK: - Workouts

struct WorkoutsSection: View {
    let data: HistorySnapshot
    let watch: WatchDirectory.Watch
    let nonce: UInt32
    @ObservedObject var directory: WatchDirectory
    private static let shown = 5

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                SectionTitle("Workouts", hue: .teal)
                Text("\(data.workouts.count) in \(data.range.name)").font(.footnote).foregroundStyle(Color.quiet)
            }
            if data.workouts.isEmpty {
                Label {
                    Text(HistoryMetric.workouts.advice(unavailable: data.unavailable.contains(.workouts)))
                        .font(.subheadline).foregroundStyle(Color.quiet)
                } icon: { Image(systemName: "figure.run").foregroundStyle(Hue.teal.accent) }
                .padding(.trailing, 84)
                .frame(minHeight: 76)
                .homeCard()
                .overlay(alignment: .trailing) {
                    // A hill to climb, for when there is nothing yet
                    SceneView(motif: .trail, hue: .teal).frame(width: 120, height: 112)
                        .clipShape(UnevenRoundedRectangle(bottomTrailingRadius: CardShape.radius, topTrailingRadius: CardShape.radius, style: .continuous))
                }
            }
            ForEach(data.workouts.prefix(Self.shown)) { card($0) }
            if data.workouts.count > Self.shown {
                NavigationLink {
                    ScrollView {
                        LazyVStack(spacing: 12) { ForEach(data.workouts) { card($0) } }.padding()
                    }
                    .background(Color.page)
                    .navigationTitle("Workouts")
                } label: { Text("All \(data.workouts.count) workouts").frame(maxWidth: .infinity) }
                .buttonStyle(.bordered).controlSize(.large).tint(Hue.teal.accent)
            }
        }
    }

    private func card(_ workout: HistoryWorkout) -> some View {
        WorkoutCard(workout: workout, watch: watch, nonce: nonce, directory: directory)
    }
}

private extension HistoryWorkout {
    var image: String {
        switch title {
        case "Running": "figure.run"
        case "Walking": "figure.walk"
        case "Cycling": "figure.outdoor.cycle"
        case "Swimming": "figure.pool.swim"
        case "Hiking": "figure.hiking"
        case "Yoga": "figure.yoga"
        case "Strength training": "figure.strengthtraining.traditional"
        case "Rowing": "figure.rower"
        case "Elliptical": "figure.elliptical"
        case "Dance": "figure.dance"
        default: "figure.mixed.cardio"
        }
    }

    var length: String { Duration.seconds(duration).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2)) }
    var distance: String? { meters.map(HistoryMetric.meters.format) }
    var energy: String? { activeKcal.map { "\($0.formatted(.number.precision(.fractionLength(0)))) kcal" } }
}

/// The route on top when there is one, then what it was and how it went.
private struct WorkoutCard: View {
    let workout: HistoryWorkout
    let watch: WatchDirectory.Watch
    let nonce: UInt32
    @ObservedObject var directory: WatchDirectory

    var body: some View {
        NavigationLink {
            WorkoutDetail(workout: workout, watch: watch, nonce: nonce, directory: directory)
        } label: {
            VStack(spacing: 0) {
                RoutePreview(workout: workout, nonce: nonce, height: 140)
                HStack(spacing: 12) {
                    Image(systemName: workout.image).font(.title3).foregroundStyle(Color.onTint)
                        .frame(width: 44, height: 44).background(Hue.teal.fill, in: Circle())
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(LocalizedStringKey(workout.title)).font(.headline)
                        Text([workout.length, workout.distance, workout.energy].compactMap { $0 }.joined(separator: " · "))
                            .font(.subheadline.monospacedDigit())
                        Text(workout.start.formatted(date: .abbreviated, time: .shortened)).font(.footnote).foregroundStyle(Color.quiet)
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").foregroundStyle(Color.quiet).accessibilityHidden(true)
                }
                .padding()
            }
            .clipShape(RoundedRectangle(cornerRadius: CardShape.radius, style: .continuous))
            .cardSurface()
            .contentShape(RoundedRectangle(cornerRadius: CardShape.radius, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

private struct WorkoutDetail: View {
    let workout: HistoryWorkout
    let watch: WatchDirectory.Watch
    let nonce: UInt32
    @ObservedObject var directory: WatchDirectory
    @ScaledMetric(relativeTo: .title2) private var column = 140.0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                RoutePreview(workout: workout, nonce: nonce, height: 220)
                    .clipShape(RoundedRectangle(cornerRadius: CardShape.radius, style: .continuous))
                NavigationLink {
                    WorkoutRouteView(workout: workout, nonce: nonce, directory: directory)
                } label: { Label("View saved route", systemImage: "map").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent).tint(Color.action).controlSize(.large)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: column), spacing: 12)], spacing: 12) {
                    tile("Duration", Duration.seconds(workout.duration).formatted(.time(pattern: .hourMinuteSecond)), "stopwatch", .teal)
                    tile("Distance", workout.distance, zero: HistoryMetric.meters.format(0), HistoryMetric.meters.image, .blue)
                    tile("Active energy", workout.energy, zero: "0 kcal", "flame.fill", .coral)
                }
                VStack(spacing: 10) {
                    LabeledContent("Started", value: workout.start.formatted(date: .abbreviated, time: .shortened))
                    LabeledContent("Ended", value: workout.end.formatted(date: .abbreviated, time: .shortened))
                    LabeledContent("Watch", value: watch.title)
                }
                .homeCard()
                Text("Only what the watch saved. Walking, running and hiking distance may also count in your distance of the day. The route is drawn on this iPhone, without a street map and without your live location.")
                    .font(.footnote).foregroundStyle(Color.quiet)
            }
            .padding()
        }
        .background(Color.page)
        .navigationTitle(LocalizedStringKey(workout.title))
    }

    private func tile(_ name: LocalizedStringKey, _ value: String?, zero: String = "0", _ image: String, _ hue: Hue) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(name, systemImage: image).font(.subheadline)
            Text(value ?? zero).font(.system(.title2, design: .rounded).bold().monospacedDigit())
            if value == nil { Text("Not recorded").font(.footnote) }
        }
        .foregroundStyle(Color.onTint)
        .frame(maxWidth: .infinity, minHeight: 72, alignment: .topLeading)
        .padding()
        .background(hue.fill, in: RoundedRectangle(cornerRadius: CardShape.radius, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
