import Foundation
import HealthKit

/// Today's steps as the Health app joins them, and what each device counted on its own.
/// Each counts only while it is carried, so they never match.
struct DaySteps: Equatable {
    struct Source: Equatable {
        let bundle: String
        let isOurs: Bool
        let steps: Double
    }

    /// Joined by Apple Health: what two devices counted at the same time counts once.
    let total: Int
    let watch: Int
    let phone: Int
    let others: Int

    init(total: Double, sources: [Source]) {
        func sum(_ match: (Source) -> Bool) -> Int { Int(sources.filter(match).reduce(0) { $0 + max(0, $1.steps) }.rounded()) }
        // Apple's own devices sign as com.apple.health and an identifier
        func isApple(_ source: Source) -> Bool { !source.isOurs && source.bundle.hasPrefix("com.apple.health") }
        self.total = Int(max(0, total).rounded())
        watch = sum(\.isOurs)
        phone = sum(isApple)
        others = sum { !$0.isOurs && !isApple($0) }
    }
}

/// The only thing WearBridge reads that it did not write, and only after asking.
enum DayStepsReader {
    private static let type = HKQuantityType(.stepCount)

    /// True while iOS has never asked for it.
    static func needsAsking(_ store: HKHealthStore) async -> Bool {
        guard HKHealthStore.isHealthDataAvailable() else { return false }
        return (try? await store.statusForAuthorizationRequest(toShare: [], read: [type])) == .shouldRequest
    }

    static func ask(_ store: HKHealthStore) async { try? await store.requestAuthorization(toShare: [], read: [type]) }

    static func today(_ store: HKHealthStore, now: Date = Date(), calendar: Calendar = .current) async -> DaySteps? {
        let day = HKQuery.predicateForSamples(withStart: calendar.startOfDay(for: now), end: now, options: .strictStartDate)
        let query = HKStatisticsQueryDescriptor(predicate: .quantitySample(type: type, predicate: day), options: [.cumulativeSum, .separateBySource])
        let found: HKStatistics?
        do { found = try await query.result(for: store) } catch HKError.errorNoData { found = nil } catch { return nil }
        guard let found else { return DaySteps(total: 0, sources: []) }
        let sources = (found.sources ?? []).map {
            DaySteps.Source(bundle: $0.bundleIdentifier, isOurs: $0 == .default(), steps: found.sumQuantity(for: $0)?.doubleValue(for: .count()) ?? 0)
        }
        return DaySteps(total: found.sumQuantity()?.doubleValue(for: .count()) ?? 0, sources: sources)
    }
}
