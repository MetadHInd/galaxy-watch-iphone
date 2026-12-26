import SwiftUI

// MARK: - Figures

/// What is known now. Nil means not known, never zero.
struct WatchReadings: Equatable {
    struct Reading: Equatable {
        var value: Double
        var at: Date?
    }
    enum Health: Equatable { case loading, ready, failed }

    var hasWatch = false
    var health = Health.loading
    var unreadable: Set<HistoryMetric> = []
    var steps: Reading?
    var heartRate: Reading?
    /// Hours since midnight.
    var sleep: Reading?
    var meters: Reading?
    var battery: Reading?
    var charge: WatchCharge?
    /// Celsius, from the watch's battery sensor.
    var temperature: Reading?

    /// Today's figures out of what this app saved in Apple Health. Pure.
    mutating func fill(from result: HistoryResult, nonce: UInt32, now: Date, calendar: Calendar) {
        let day = DateInterval(start: calendar.startOfDay(for: now), end: now)
        func today(_ metric: HistoryMetric) -> Reading? {
            guard let value = HistorySummary.buckets(result.samples, nonce: nonce, metric: metric, interval: day,
                                                     calendar: calendar).first?.value else { return nil }
            let last = result.samples.filter {
                $0.metric == metric && $0.end >= day.start && HistorySummary.matches($0.syncID, nonce: nonce, metric: metric)
            }.map(\.end).max()
            return Reading(value: value, at: last)
        }
        steps = today(.steps)
        meters = today(.meters)
        sleep = today(.sleep)
        heartRate = result.samples.filter {
            $0.metric == .heartRate && HistorySummary.matches($0.syncID, nonce: nonce, metric: .heartRate)
        }.max { $0.start < $1.start }.map { Reading(value: $0.value, at: $0.start) }
        unreadable = result.unavailable
        health = .ready
    }

    /// Since midnight for the totals, and a whole day back for the last heartbeat.
    static func interval(now: Date, calendar: Calendar) -> DateInterval {
        DateInterval(start: min(calendar.startOfDay(for: now), now.addingTimeInterval(-HealthHistoryReader.heartRateLookback)), end: now)
    }
}

/// What the watch says about its charger. Pure.
struct WatchCharge: Equatable {
    enum State: UInt8 { case idle, charging, full }
    let state: State
    /// When it reaches 100%. Nil while the watch does not know.
    let fullAt: Date?

    init(state: State, fullAt: Date? = nil) {
        self.state = state
        self.fullAt = fullAt
    }

    /// CHARGE payload: state u8, minutes u16 (0xFFFF unknown).
    init?(_ payload: [UInt8], at now: Date) {
        guard payload.count == 3, let state = State(rawValue: payload[0]) else { return nil }
        let minutes = Int(payload[1]) | Int(payload[2]) << 8
        self.init(state: state, fullAt: state == .charging && minutes <= 24 * 60 ? now.addingTimeInterval(Double(minutes) * 60) : nil)
    }

    /// "Full in 1 h 12 min".
    func text(now: Date) -> String? {
        switch state {
        case .idle: return nil
        case .full: return "Fully charged"
        case .charging:
            guard let fullAt else { return "Charging" }
            let minutes = max(1, Int((fullAt.timeIntervalSince(now) / 60).rounded(.up)))
            return "Full in " + (minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min")
        }
    }
}

/// One figure around the watch, ready to show. Pure.
struct WatchFigure: Identifiable, Equatable {
    /// In the order of the stage: top, middle and bottom, left and right.
    enum Kind: Int, CaseIterable {
        case steps, heartRate, sleep, distance, battery, temperature
    }

    /// No watch, or Apple Health could not be read.
    static let missing = "–"
    /// Still on its way.
    static let waiting = "…"
    static let oldBattery: TimeInterval = 1800

    let kind: Kind
    let value: String
    let detail: String
    /// False when nothing was measured, even if a zero is shown.
    let known: Bool
    /// Under the value: what it is, or how long the charger still needs.
    let title: String
    var id: Int { kind.rawValue }

    static func all(_ readings: WatchReadings, now: Date, locale: Locale = .current, calendar: Calendar = .current) -> [WatchFigure] {
        Kind.allCases.map { WatchFigure($0, readings, now: now, locale: locale, calendar: calendar) }
    }

    init(_ kind: Kind, _ readings: WatchReadings, now: Date, locale: Locale, calendar: Calendar) {
        self.kind = kind
        let charge = kind == .battery ? readings.charge?.text(now: now) : nil
        title = charge ?? kind.title
        let reading = switch kind {
        case .steps: readings.steps
        case .heartRate: readings.heartRate
        case .sleep: readings.sleep
        case .distance: readings.meters
        case .battery: readings.battery
        case .temperature: readings.temperature
        }
        guard let reading, reading.value.isFinite else {
            value = Self.blank(kind, readings, locale)
            detail = Self.reason(kind, readings)
            known = false
            return
        }
        known = true
        value = Self.text(kind, reading.value, locale)
        let when = reading.at.map { Self.time($0, now: now, locale: locale, calendar: calendar) }
        detail = switch kind {
        case .steps: "Steps today. " + (when.map { "Last record \($0)." } ?? "")
        case .distance: "Walked today, without workouts. " + (when.map { "Last record \($0)." } ?? "")
        case .sleep: "Asleep since midnight. " + (when.map { "Until \($0)." } ?? "")
        case .heartRate: "Last measure" + (when.map { " \($0)." } ?? ".")
        case .battery:
            (charge.map { "\($0). " } ?? "") + "Battery of the watch" + (when.map { ", read \($0)." } ?? ".")
                + (reading.at.map { now.timeIntervalSince($0) > Self.oldBattery } == true ? " It may have changed." : "")
        case .temperature:
            "Warmth of the watch now, from its battery sensor. It is not your body temperature: this watch has no sensor for that."
        }
    }

    static func text(_ kind: Kind, _ value: Double, _ locale: Locale) -> String {
        func number(_ value: Double, _ digits: Int) -> String {
            value.formatted(.number.precision(.fractionLength(digits)).locale(locale))
        }
        switch kind {
        case .steps: return number(value.rounded(), 0)
        case .heartRate: return number(value.rounded(), 0) + " bpm"
        case .sleep:
            let minutes = Int((value * 60).rounded())
            return minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min"
        case .distance: return number(value / 1000, 2) + " km"
        case .battery: return number(value.rounded(), 0) + "%"
        case .temperature: return number(value, 1) + " °C"
        }
    }

    private static func time(_ date: Date, now: Date, locale: Locale, calendar: Calendar) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        if calendar.isDate(date, inSameDayAs: now) { return "at " + date.formatted(style) }
        style = style.month(.abbreviated).day()
        return "on " + date.formatted(style)
    }

    /// For VoiceOver: a figure without data also says why.
    var spoken: String {
        if known { return value }
        return ([Self.missing, Self.waiting].contains(value) ? "" : value + ". ") + detail
    }

    /// Shown without a measure. A zero only when Apple Health was read and has nothing.
    private static func blank(_ kind: Kind, _ readings: WatchReadings, _ locale: Locale) -> String {
        guard readings.hasWatch else { return missing }
        guard let metric = kind.metric else { return waiting }
        switch readings.health {
        case .loading: return waiting
        case .failed: return missing
        case .ready: return readings.unreadable.contains(metric) ? missing : text(kind, 0, locale)
        }
    }

    private static func reason(_ kind: Kind, _ readings: WatchReadings) -> String {
        guard readings.hasWatch else { return "Pair your watch to see this." }
        guard let metric = kind.metric else {
            return "On its way. The watch sends it each time it connects. Keep it near the iPhone."
        }
        switch readings.health {
        case .loading: return "Reading Apple Health…"
        case .failed: return "Apple Health could not be read. Unlock the iPhone and open this again."
        case .ready where readings.unreadable.contains(metric): return "Apple Health could not be read. Check its permission."
        case .ready: break
        }
        switch kind {
        case .heartRate: return "Nothing measured in the last day. Wear the watch snug on your wrist and keep it near the iPhone."
        case .sleep: return "No sleep measured since midnight. Wear the watch to bed."
        default: return "Nothing measured today yet. Wear the watch, walk a little and keep it near the iPhone."
        }
    }
}

extension WatchFigure.Kind {
    var title: String {
        switch self {
        case .steps: "Steps"
        case .heartRate: "Heart rate"
        case .sleep: "Sleep"
        case .distance: "Distance"
        case .battery: "Battery"
        case .temperature: "Watch temp"
        }
    }

    var image: String {
        switch self {
        case .steps: "figure.walk"
        case .heartRate: "heart.fill"
        case .sleep: "moon.zzz.fill"
        case .distance: "point.topleft.down.to.point.bottomright.curvepath"
        case .battery: "battery.75percent"
        case .temperature: "thermometer.medium"
        }
    }

    var hue: Hue {
        switch self {
        case .steps: .green
        case .heartRate: .rose
        case .sleep: .violet
        case .distance: .blue
        case .battery: .teal
        case .temperature: .coral
        }
    }

    var pigment: UInt32 { hue.pigment }

    /// Where the figure comes from in Apple Health. Nil when the watch sends it directly.
    var metric: HistoryMetric? {
        switch self {
        case .steps: .steps
        case .heartRate: .heartRate
        case .sleep: .sleep
        case .distance: .meters
        case .battery, .temperature: nil
        }
    }

    /// The screen behind the figure.
    var function: HomeFunction {
        switch self {
        case .steps, .heartRate, .sleep, .distance: .health
        case .battery: .alerts
        case .temperature: .watches
        }
    }
}

// MARK: - Watercolor

/// Repeatable random numbers: the same stain every time.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// A stain of paint in a square of side 1. Pure.
struct Blot: Equatable {
    struct Drop: Equatable {
        var center: CGPoint
        var radius: Double
    }

    private struct Wave {
        let count, start, height: Double
    }

    static let washes = 5
    /// Blur of the wet edge, as a part of the side.
    static let bleed = 0.02
    /// The text goes inside this circle, which every wash covers.
    static let core = 0.33

    let layers: [[CGPoint]]
    let drops: [Drop]

    init(seed: UInt64, points: Int = 56) {
        var random = SeededGenerator(seed: seed)
        // The same slow waves for every layer, plus a little of its own: washes that almost match
        func waves(_ counts: ClosedRange<Int>, _ height: ClosedRange<Double>) -> [Wave] {
            var all: [Wave] = []
            for count in counts {
                let start = Double.random(in: 0...(2 * Double.pi), using: &random)
                all.append(Wave(count: Double(count), start: start, height: Double.random(in: height, using: &random)))
            }
            return all
        }
        let shared = waves(2...5, 0.006...0.02)
        layers = (0..<Self.washes).map { _ in
            let layer = shared + waves(3...8, 0.001...0.007)
            let base = Double.random(in: 0.405...0.42, using: &random)
            return (0..<points).map { index in
                let angle = Double(index) / Double(points) * 2 * .pi
                var wave = 0.0
                for one in layer { wave += one.height * sin(one.count * angle + one.start) }
                let radius = min(max(base + wave, Self.core + 0.01), 0.5 - 2 * Self.bleed)
                return CGPoint(x: 0.5 + radius * cos(angle), y: 0.5 + radius * sin(angle))
            }
        }
        drops = (0..<4).map { _ in
            let angle = Double.random(in: 0...(2 * .pi), using: &random), radius = Double.random(in: 0.006...0.016, using: &random)
            return Drop(center: CGPoint(x: 0.5 + 0.475 * cos(angle), y: 0.5 + 0.475 * sin(angle)), radius: radius)
        }
    }

    static func path(_ points: [CGPoint], side: Double) -> Path {
        func at(_ index: Int) -> CGPoint {
            let point = points[index % points.count]
            return CGPoint(x: point.x * side, y: point.y * side)
        }
        func middle(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
        var path = Path()
        path.move(to: middle(at(0), at(1)))
        for index in 1...points.count { path.addQuadCurve(to: middle(at(index), at(index + 1)), control: at(index)) }
        path.closeSubpath()
        return path
    }
}

/// How strong the paint is, kept low enough for the text on it. Pure.
enum Wash {
    static func strength(dark: Bool) -> Double { dark ? 0.11 : 0.17 }

    /// Where all the washes meet over the page, one channel at a time: multiply on white, screen on dark.
    static func deepest(_ rgb: UInt32, dark: Bool) -> [Double] {
        return [16, 8, 0].map { shift in
            let paper = Double(Palette.page.hex(dark: dark) >> UInt32(shift) & 0xFF) / 255
            let pigment = Double(rgb >> UInt32(shift) & 0xFF) / 255
            return (0..<(Blot.washes + 1)).reduce(paper) { color, _ in
                let mixed = dark ? color + pigment - color * pigment : color * pigment
                return color + (mixed - color) * strength(dark: dark)
            }
        }
    }

    static func contrast(_ a: [Double], _ b: [Double]) -> Double {
        func light(_ color: [Double]) -> Double {
            let linear = color.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
        }
        let (first, second) = (light(a), light(b))
        return (max(first, second) + 0.05) / (min(first, second) + 0.05)
    }
}

struct BlotView: View {
    let blot: Blot
    let color: Color
    @Environment(\.colorScheme) private var scheme

    init(seed: UInt64, color: Color) {
        blot = Blot(seed: seed)
        self.color = color
    }

    var body: some View {
        let dark = scheme == .dark
        Canvas { context, size in
            let side = min(size.width, size.height), strength = Wash.strength(dark: dark)
            context.blendMode = dark ? .screen : .multiply
            // Wet paint running into the paper
            context.drawLayer { wet in
                wet.addFilter(.blur(radius: side * Blot.bleed))
                wet.fill(Blot.path(blot.layers[0], side: side), with: .color(color.opacity(strength)))
            }
            for (index, layer) in blot.layers.enumerated() {
                let path = Blot.path(layer, side: side)
                context.fill(path, with: .color(color.opacity(strength)))
                // Pigment gathers where the water dries, more on some washes than others
                context.stroke(path, with: .color(color.opacity(index.isMultiple(of: 2) ? 0.35 : 0.16)),
                               lineWidth: side * (index.isMultiple(of: 2) ? 0.008 : 0.016))
            }
            for drop in blot.drops {
                let radius = drop.radius * side
                context.fill(Path(ellipseIn: CGRect(x: drop.center.x * side - radius, y: drop.center.y * side - radius,
                                                    width: radius * 2, height: radius * 2)), with: .color(color.opacity(0.4)))
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

// MARK: - Layout

/// Six stains around the watch. Everything is a part of the width, so it fits any iPhone. Pure.
struct HeroLayout {
    static let widest = 460.0
    let width: Double

    init(width: Double) { self.width = min(max(width, 1), Self.widest) }

    var blot: Double { width * 0.3 }
    var height: Double { width * 0.92 }
    var middle: CGPoint { CGPoint(x: width / 2, y: height / 2) }
    /// The case with its buttons. The band goes on above and below, behind the stains.
    var watchRadius: Double { width * 0.2 }
    /// The 3D view is 3.1 case radii tall, and the case with its buttons is 1.06.
    var watchView: Double { watchRadius / 1.06 * 3.1 }

    /// Same order as `WatchFigure.Kind`.
    var centers: [CGPoint] {
        let side = width * 0.35, near = width * 0.245, up = width * 0.29
        return [(-near, -up), (near, -up), (-side, 0), (side, 0), (-near, up), (near, up)].map { x, y in
            CGPoint(x: middle.x + x, y: middle.y + y)
        }
    }
}

// MARK: - View

/// The user's watch with today's figures around it, and the connection.
struct WatchHeroView: View {
    @ObservedObject var manager: PeripheralManager
    @ObservedObject var health: HealthSyncManager
    @ObservedObject var directory: WatchDirectory
    @ObservedObject var tools: CompanionTools
    let state: BridgeState
    let now: Date
    /// False while another tab is in front.
    let selected: Bool
    let pair: () -> Void
    let open: (HomeFunction) -> Void

    @AppStorage("home.watch.color") private var color = WatchColor.black
    @State private var saved = WatchReadings()
    @State private var savedFor: UInt32?
    @State private var chosen: WatchFigure.Kind?
    @State private var arrived = false
    @State private var width = 343.0
    @State private var phoneLevel: Double?
    @State private var phoneCharging = false
    @State private var enabledMonitoring = false
    @State private var newDay = 0
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.scenePhase) private var phase

    private struct Request: Equatable {
        let nonce: UInt32?
        let saved: Date?
        let day: Int
        let active: Bool
    }

    var body: some View {
        let figures = WatchFigure.all(readings, now: now)
        VStack(spacing: 14) {
            connection
            if type.isAccessibilitySize {
                watch.frame(height: 260)
                VStack(spacing: 10) { ForEach(figures) { row($0) } }
            } else {
                stage(figures)
            }
            if let figure = figures.first(where: { $0.kind == chosen }) { detail(figure) }
            colors
        }
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: Double.self) { Double($0.size.width) } action: { width = $0 }
        .sensoryFeedback(.selection, trigger: state == .connected)
        .sensoryFeedback(.selection, trigger: chosen)
        .onAppear {
            if !UIDevice.current.isBatteryMonitoringEnabled {
                UIDevice.current.isBatteryMonitoringEnabled = true
                enabledMonitoring = true
            }
            readPhoneBattery()
            arrived = true
        }
        .onDisappear {
            if enabledMonitoring { UIDevice.current.isBatteryMonitoringEnabled = false; enabledMonitoring = false }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryLevelDidChangeNotification)) { _ in readPhoneBattery() }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryStateDidChangeNotification)) { _ in readPhoneBattery() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in newDay += 1 }
        .task(id: Request(nonce: directory.selected?.nonce, saved: health.lastSync, day: newDay, active: selected && phase == .active)) {
            await load()
        }
    }

    // MARK: Data

    /// Apple Health figures plus what the watch says about itself.
    private var readings: WatchReadings {
        let nonce = directory.selected?.nonce
        var all = nonce != nil && nonce == savedFor ? saved : WatchReadings()
        all.hasWatch = directory.selected != nil
        // A watch that never connected has nothing to read
        if all.hasWatch, nonce == nil { all.health = .ready }
        all.battery = health.lastBatteryPercent.map { .init(value: Double($0), at: health.lastBatteryDate) }
        all.charge = tools.watchCharge
        all.temperature = tools.watchTemperature.map { .init(value: $0, at: nil) }
        return all
    }

    private func load() async {
        guard selected, phase == .active, let nonce = directory.selected?.nonce else { return }
        do {
            // Records arrive in bursts: one reading for all of them
            if savedFor == nonce { try await Task.sleep(for: .seconds(1)) }
            let now = Date(), calendar = Calendar.current
            let result = try await HealthHistoryReader().load(nonce: nonce, interval: WatchReadings.interval(now: now, calendar: calendar))
            try Task.checkCancellation()
            guard directory.selected?.nonce == nonce else { return }
            var next = WatchReadings()
            next.fill(from: result, nonce: nonce, now: now, calendar: calendar)
            withAnimation(still ? nil : .smooth) { saved = next }
            savedFor = nonce
        } catch {
            guard !Task.isCancelled, savedFor != nonce else { return }
            saved = WatchReadings(health: .failed)
            savedFor = nonce
        }
    }

    private func readPhoneBattery() {
        let phone = UIDevice.current
        phoneLevel = phone.batteryLevel >= 0 ? Double(phone.batteryLevel) : nil
        phoneCharging = phone.batteryState == .charging
    }

    // MARK: Connection

    private var connection: some View {
        VStack(spacing: 8) {
            Text(directory.selected?.title ?? "No watch yet").font(.title2.bold())
            Label(state.headline, systemImage: state.symbol)
                .font(.headline)
                .foregroundStyle(state == .connected ? Hue.green.accent : Color.primary)
            Label(phoneText, systemImage: "iphone")
                .font(.subheadline).foregroundStyle(Color.quiet)
            if let advice = state.advice { Text(advice).font(.subheadline).foregroundStyle(Color.quiet) }
            if let signal = manager.lastBridgeSignal, state != .connected {
                Text("Last signal \(signal, style: .relative) ago").font(.caption).foregroundStyle(Color.quiet)
            }
            if state == .denied {
                Link("Open app settings", destination: URL(string: UIApplication.openSettingsURLString)!)
                    .buttonStyle(.bordered).controlSize(.large)
            } else if [BridgeState.offline, .waiting, .stale].contains(state), directory.selected != nil {
                Button("Pair again", action: pair).buttonStyle(.bordered).controlSize(.large)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }

    private var phoneText: String {
        guard let phoneLevel else { return "iPhone battery unknown" }
        return "iPhone \(Int((phoneLevel * 100).rounded()))%" + (phoneCharging ? ", charging" : "")
    }

    // MARK: Watch and stains

    private var watch: some View {
        let all = readings
        // The watch shows a zero too before the first step
        let steps = all.steps?.value ?? (all.hasWatch && all.health == .ready ? 0 : nil)
        return WatchModelView(screen: WatchScreen(time: now, steps: steps.map { Int($0.rounded()) }, celsius: tools.weather?.temperature), color: color)
    }

    private func stage(_ figures: [WatchFigure]) -> some View {
        let layout = HeroLayout(width: width)
        return ZStack {
            watch.frame(width: layout.watchView, height: layout.watchView).position(layout.middle)
            ForEach(Array(zip(figures, layout.centers).enumerated()), id: \.element.0.id) { index, item in
                let (figure, center) = item
                stain(figure, side: layout.blot)
                    .scaleEffect(chosen == figure.kind ? 1.14 : 1)
                    .scaleEffect(arrived || still ? 1 : 0.4)
                    .opacity(arrived ? 1 : 0)
                    .animation(still ? .easeOut(duration: 0.3) : .spring(duration: 0.9, bounce: 0.25).delay(0.15 + 0.09 * Double(index)), value: arrived)
                    .position(center)
                    .zIndex(chosen == figure.kind ? 2 : 1)
            }
        }
        .frame(width: layout.width, height: layout.height)
    }

    private func stain(_ figure: WatchFigure, side: Double) -> some View {
        Button { choose(figure.kind) } label: {
            ZStack {
                BlotView(seed: UInt64(figure.id) + 11, color: Color(hex: figure.kind.pigment))
                VStack(spacing: 1) {
                    Image(systemName: figure.kind.image).font(.subheadline)
                    Text(figure.value).font(.headline.monospacedDigit()).contentTransition(.numericText())
                    Text(figure.title).font(.caption).lineLimit(2).multilineTextAlignment(.center)
                }
                .foregroundStyle(Color.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(width: side * 0.64, height: side * 0.62)
            }
            .frame(width: side, height: side)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .modifier(FigureVoice(figure: figure, chosen: chosen == figure.kind))
    }

    /// Plain lines for very large text, where a circle would cut it.
    private func row(_ figure: WatchFigure) -> some View {
        Button { choose(figure.kind) } label: {
            VStack(alignment: .leading, spacing: 4) {
                Label(figure.title, systemImage: figure.kind.image)
                Text(figure.value).font(.title2.bold())
            }
            .foregroundStyle(Color.primary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .background(Color(hex: figure.kind.pigment).opacity(0.14), in: RoundedRectangle(cornerRadius: 20))
        }
        .buttonStyle(.plain)
        .modifier(FigureVoice(figure: figure, chosen: chosen == figure.kind))
    }

    private func choose(_ kind: WatchFigure.Kind) {
        withAnimation(still ? nil : .spring(duration: 0.45, bounce: 0.3)) { chosen = chosen == kind ? nil : kind }
    }

    private func detail(_ figure: WatchFigure) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Label(figure.kind.title, systemImage: figure.kind.image).font(.headline)
                Spacer(minLength: 8)
                Text(figure.value).font(.title3.bold())
            }
            Text(figure.detail).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            Button { open(figure.kind.function) } label: {
                Text("Open \(figure.kind.function.title)").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered).controlSize(.large).tint(.primary)
        }
        .foregroundStyle(Color.primary)
        .padding()
        .background(Color(hex: figure.kind.pigment).opacity(0.14), in: RoundedRectangle(cornerRadius: 20))
        .transition(still ? AnyTransition.opacity : AnyTransition.scale(scale: 0.9, anchor: .top).combined(with: .opacity))
    }

    // MARK: Case color

    private var colors: some View {
        HStack(spacing: 4) {
            ForEach(WatchColor.allCases) { option in
                Button { color = option } label: {
                    Circle().fill(Color(option.metal)).frame(width: 24, height: 24)
                        .overlay(Circle().stroke(Color.primary.opacity(0.35), lineWidth: 1))
                        .padding(4)
                        .overlay(Circle().stroke(Color.primary, lineWidth: color == option ? 2 : 0))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(option.title) watch")
                .accessibilityAddTraits(color == option ? .isSelected : [])
            }
        }
    }
}

/// Name, value and what a tap does, read as one element.
private struct FigureVoice: ViewModifier {
    let figure: WatchFigure
    let chosen: Bool

    func body(content: Content) -> some View {
        content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(figure.title)
            .accessibilityValue(figure.spoken)
            .accessibilityHint(chosen ? "Hides the detail below" : "Shows a detail below")
            .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
    }
}
