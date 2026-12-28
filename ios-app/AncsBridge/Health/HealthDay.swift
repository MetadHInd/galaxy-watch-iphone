import Foundation

/// The figures behind the Health screen. Pure: nothing here is estimated or filled in.

// MARK: - Sleep

/// A stage as the watch measured it, from the deepest up.
enum SleepStage: Int, CaseIterable {
    case deep, core, rem
    /// Asleep, but the watch did not say which stage.
    case asleep
    case awake

    /// When two records overlap, a measured stage wins, then plain sleep, then awake.
    fileprivate var rank: Int {
        switch self {
        case .deep, .core, .rem: return 0
        case .asleep: return 1
        case .awake: return 2
        }
    }
}

struct SleepSpan: Equatable {
    let syncID: String
    let stage: SleepStage
    let start: Date
    let end: Date
}

/// The longest sleep that ended on a day, in pieces that never overlap.
struct SleepNight: Equatable {
    struct Piece: Equatable, Identifiable {
        let stage: SleepStage
        let start: Date
        let end: Date
        var id: Date { start }
        var duration: TimeInterval { end.timeIntervalSince(start) }
    }

    /// A longer pause than this starts another sleep.
    static let pause: TimeInterval = 2 * 3600

    /// The start of the day it ended.
    let day: Date
    let pieces: [Piece]
    /// Other sleep that ended the same day.
    let other: TimeInterval

    var start: Date { pieces[0].start }
    var end: Date { pieces[pieces.count - 1].end }
    var asleep: TimeInterval { Self.asleep(pieces) }

    /// Times awake in the middle, measured or as a pause between two sleeps. Under a minute it is only the edge of two records.
    var wakes: Int {
        var count = 0, isAwake = false
        for (index, piece) in pieces.enumerated() {
            let gap = index > 0 ? piece.start.timeIntervalSince(pieces[index - 1].end) : 0
            let awake = piece.stage == .awake && piece.duration >= 60
            if gap >= 60 || awake { if !isAwake { count += 1 } }
            isAwake = piece.stage == .awake && (isAwake || awake)
        }
        return count
    }

    /// Heart rate while asleep, from the watch's own measures.
    struct Pulse: Equatable {
        let low: Double
        let average: Double
    }

    /// Nil with fewer than three measures: they would say little about a night.
    func pulse(_ samples: [HistorySample], nonce: UInt32) -> Pulse? {
        var seen = Set<String>()
        let beats = samples.filter { sample in
            sample.metric == .heartRate && sample.value.isFinite && sample.value > 0
                && pieces.contains { $0.stage != .awake && $0.start <= sample.start && sample.start < $0.end }
                && HistorySummary.matches(sample.syncID, nonce: nonce, metric: .heartRate) && seen.insert(sample.syncID).inserted
        }.map(\.value)
        guard beats.count >= 3, let low = beats.min() else { return nil }
        return Pulse(low: low, average: beats.reduce(0, +) / Double(beats.count))
    }

    func time(in stage: SleepStage) -> TimeInterval {
        pieces.filter { $0.stage == stage }.reduce(0) { $0 + $1.duration }
    }

    /// Nil when no sleep ended today.
    init?(_ spans: [SleepSpan], nonce: UInt32, now: Date, calendar: Calendar) {
        let today = calendar.startOfDay(for: now)
        guard let night = Self.nights(spans, nonce: nonce, now: now, calendar: calendar).last(where: { $0.day == today }) else { return nil }
        self = night
    }

    /// The night of each day that has one, from the oldest. A sleep belongs to the day it ends.
    static func nights(_ spans: [SleepSpan], nonce: UInt32, now: Date, calendar: Calendar) -> [SleepNight] {
        var seen = Set<String>()
        let own = spans.filter {
            $0.start < $0.end && $0.start < now
                && HistorySummary.matches($0.syncID, nonce: nonce, metric: .sleep) && seen.insert($0.syncID).inserted
        }.sorted { $0.start < $1.start }

        var groups: [[SleepSpan]] = [], until = Date.distantPast
        for span in own {
            if groups.isEmpty || span.start.timeIntervalSince(until) >= pause { groups.append([span]) } else { groups[groups.count - 1].append(span) }
            until = max(until, span.end)
        }

        var days: [Date: [[Piece]]] = [:]
        for sleep in groups.map({ flat($0, until: now) }) {
            // Lying awake before and after is not part of the sleep
            guard let first = sleep.firstIndex(where: { $0.stage != .awake }),
                  let last = sleep.lastIndex(where: { $0.stage != .awake }) else { continue }
            // One that ends right at midnight is of the day before
            days[calendar.startOfDay(for: sleep[last].end.addingTimeInterval(-1)), default: []].append(Array(sleep[first...last]))
        }
        return days.compactMap { day, sleeps in
            guard let longest = sleeps.max(by: { asleep($0) < asleep($1) }) else { return nil }
            return SleepNight(day: day, pieces: longest, other: sleeps.reduce(0) { $0 + asleep($1) } - asleep(longest))
        }.sorted { $0.day < $1.day }
    }

    private init(day: Date, pieces: [Piece], other: TimeInterval) {
        self.day = day
        self.pieces = pieces
        self.other = other
    }

    /// The spans without overlaps: a measured stage first, then plain sleep, then awake.
    private static func flat(_ spans: [SleepSpan], until now: Date) -> [Piece] {
        var flat: [Piece] = []
        for span in spans.sorted(by: { ($0.stage.rank, $0.start) < ($1.stage.rank, $1.start) }) {
            let end = min(span.end, now)
            var cursor = span.start, free: [Piece] = []
            for taken in flat where taken.end > cursor && taken.start < end {
                if taken.start > cursor { free.append(Piece(stage: span.stage, start: cursor, end: taken.start)) }
                cursor = max(cursor, taken.end)
            }
            if cursor < end { free.append(Piece(stage: span.stage, start: cursor, end: end)) }
            flat = (flat + free).sorted { $0.start < $1.start }
        }
        return flat
    }

    private static func asleep(_ pieces: [Piece]) -> TimeInterval {
        pieces.filter { $0.stage != .awake }.reduce(0) { $0 + $1.duration }
    }
}

// MARK: - Heart rate

/// The heartbeats of an interval as a line of ten-minute averages, broken where nothing was measured.
struct HeartLine: Equatable {
    struct Point: Equatable, Identifiable {
        let at: Date
        let bpm: Double
        /// Points with the same number are joined.
        let run: Int
        var id: Date { at }
    }

    static let slot: TimeInterval = 600
    static let pause: TimeInterval = 3600

    let points: [Point]
    /// Lowest and highest single measures, not averages.
    let low: Double
    let high: Double

    init?(_ samples: [HistorySample], nonce: UInt32, interval: DateInterval) {
        var seen = Set<String>()
        let own = samples.filter {
            $0.metric == .heartRate && $0.value.isFinite && $0.value > 0 && $0.start >= interval.start && $0.start <= interval.end
                && HistorySummary.matches($0.syncID, nonce: nonce, metric: .heartRate) && seen.insert($0.syncID).inserted
        }.sorted { $0.start < $1.start }
        guard let low = own.map(\.value).min(), let high = own.map(\.value).max() else { return nil }
        self.low = low
        self.high = high

        var points: [Point] = [], run = 0
        let slots = Dictionary(grouping: own) { Int($0.start.timeIntervalSince(interval.start) / Self.slot) }
        for key in slots.keys.sorted() {
            guard let slot = slots[key] else { continue }
            let count = Double(slot.count)
            let at = interval.start.addingTimeInterval(slot.reduce(0) { $0 + $1.start.timeIntervalSince(interval.start) } / count)
            if let last = points.last, at.timeIntervalSince(last.at) > Self.pause { run += 1 }
            points.append(Point(at: at, bpm: slot.reduce(0) { $0 + $1.value } / count, run: run))
        }
        self.points = points
    }

    /// Runs of a single point: a line cannot show them.
    var alone: [Point] {
        let counts = Dictionary(grouping: points, by: \.run)
        return points.filter { counts[$0.run]?.count == 1 }
    }

    func nearest(to date: Date) -> Point? {
        points.min { abs($0.at.timeIntervalSince(date)) < abs($1.at.timeIntervalSince(date)) }
    }
}

// MARK: - Week

/// What a row of bars adds up to.
struct TrendSummary: Equatable {
    let total: Double
    /// Days or months with data, out of all of them.
    let measured: Int
    let periods: Int
    /// Without the current one, which is not over. Nil until another has data.
    let average: Double?
    let reached: Int

    init(_ buckets: [HistoryBucket], goal: Int?) {
        let values = buckets.compactMap(\.value), over = buckets.dropLast().compactMap(\.value)
        total = values.reduce(0, +)
        measured = values.count
        periods = buckets.count
        average = over.isEmpty ? nil : over.reduce(0, +) / Double(over.count)
        reached = goal.map { goal in values.filter { $0 >= Double(goal) }.count } ?? 0
    }
}

// MARK: - Goals

/// A daily goal, changed with a tap or typed.
enum DailyGoal {
    enum Typed: Equatable { case off, amount(Int), invalid }

    static let metrics: [HistoryMetric] = [.steps, .meters, .flights]
    static let allowed = 1...100_000

    static func step(_ metric: HistoryMetric) -> Int { metric == .flights ? 1 : 500 }

    /// Where the first tap on plus starts.
    static func first(_ metric: HistoryMetric) -> Int {
        switch metric {
        case .flights: return 10
        case .meters: return 4000
        default: return 6000
        }
    }

    /// The next round amount up or down. It never turns the goal off.
    static func changed(_ current: Int?, _ metric: HistoryMetric, up: Bool) -> Int? {
        guard let current else { return up ? first(metric) : nil }
        let size = step(metric)
        let next = up ? (current / size + 1) * size : ((current + size - 1) / size - 1) * size
        return next < allowed.lowerBound ? current : min(next, allowed.upperBound)
    }

    static func typed(_ text: String) -> Typed {
        let text = text.trimmingCharacters(in: .whitespaces)
        if text.isEmpty { return .off }
        guard let amount = Int(text), allowed.contains(amount) else { return .invalid }
        return .amount(amount)
    }

    /// Part of the ring to paint. Nil without a goal.
    static func progress(_ value: Double?, goal: Int?) -> Double? {
        guard let goal, goal > 0 else { return nil }
        return min(max((value ?? 0) / Double(goal), 0), 1)
    }
}

// MARK: - Nothing measured

extension HistoryMetric {
    /// One line under a zero: why it is zero and what to do.
    func advice(unavailable: Bool) -> String {
        if unavailable { return String(localized: "Apple Health could not be read. Unlock the iPhone and tap Refresh.") }
        switch self {
        case .steps: return String(localized: "No steps yet today. Wear the watch and keep it near the iPhone.")
        case .flights: return String(localized: "No floors yet today. Climb some stairs with the watch on.")
        case .meters: return String(localized: "No distance yet today. Walk a little with the watch on.")
        case .sleep: return String(localized: "No sleep measured last night. Wear the watch to bed.")
        case .heartRate: return String(localized: "Nothing measured in the last 24 hours. Wear the watch snug on your wrist.")
        case .workouts: return String(localized: "No workouts here yet. Start one on the watch and it will appear after it syncs.")
        }
    }
}
