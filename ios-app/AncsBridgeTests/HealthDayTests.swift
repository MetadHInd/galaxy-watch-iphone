import HealthKit
import XCTest
@testable import AncsBridge

final class HealthDayTests: XCTestCase {
    private let nonce: UInt32 = 7
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    /// Hours from the midnight that starts 10 May 2026. Negative is the evening before.
    private func hour(_ hours: Double) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 5, day: 10))!.addingTimeInterval(hours * 3600)
    }

    private func span(_ id: Int, _ stage: SleepStage, _ start: Double, _ end: Double, nonce: UInt32 = 7) -> SleepSpan {
        SleepSpan(syncID: "watch-bridge-\(nonce)-\(id)", stage: stage, start: hour(start), end: hour(end))
    }

    private func sleep(_ spans: [SleepSpan], now: Double = 9) -> SleepNight? {
        SleepNight(spans, nonce: nonce, now: hour(now), calendar: calendar)
    }

    private func beat(_ id: Int, _ at: Double, _ bpm: Double, nonce: UInt32 = 7) -> HistorySample {
        HistorySample(syncID: "watch-bridge-\(nonce)-9-hr\(id)", metric: .heartRate, start: hour(at), end: hour(at), value: bpm)
    }

    // MARK: Sleep

    func testANightCrossesMidnightAndKeepsItsStages() throws {
        let night = try XCTUnwrap(sleep([span(1, .core, -1, 2), span(2, .deep, 2, 3), span(3, .awake, 3, 3.5), span(4, .rem, 3.5, 6)]))
        XCTAssertEqual(night.start, hour(-1))
        XCTAssertEqual(night.end, hour(6))
        XCTAssertEqual(night.asleep, 6.5 * 3600, accuracy: 0.001)
        XCTAssertEqual(night.time(in: .awake), 1800, accuracy: 0.001)
        XCTAssertEqual(night.pieces.map(\.stage), [.core, .deep, .awake, .rem])
        XCTAssertEqual(night.other, 0)
    }

    func testMeasuredStagesWinOverPlainSleepAndNothingCountsTwice() throws {
        let night = try XCTUnwrap(sleep([span(1, .asleep, 0, 6), span(2, .deep, 1, 2), span(3, .core, 1.5, 3), span(4, .awake, 0, 6)]))
        XCTAssertEqual(night.asleep, 6 * 3600, accuracy: 0.001)
        XCTAssertEqual(night.time(in: .deep), 3600, accuracy: 0.001)
        XCTAssertEqual(night.time(in: .core), 3600, accuracy: 0.001)
        XCTAssertEqual(night.time(in: .asleep), 4 * 3600, accuracy: 0.001)
        XCTAssertEqual(night.time(in: .awake), 0)
        for (first, second) in zip(night.pieces, night.pieces.dropFirst()) { XCTAssertLessThanOrEqual(first.end, second.start) }
    }

    func testTheLongestSleepIsTheNightAndANapIsToldApart() throws {
        let night = try XCTUnwrap(sleep([span(1, .core, 0, 6), span(2, .core, 14, 14.5)], now: 20))
        XCTAssertEqual(night.end, hour(6))
        XCTAssertEqual(night.other, 1800, accuracy: 0.001)
    }

    func testLyingAwakeAroundTheNightIsLeftOut() throws {
        let night = try XCTUnwrap(sleep([span(1, .awake, -1, 0), span(2, .core, 0, 5), span(3, .awake, 5, 6)]))
        XCTAssertEqual(night.start, hour(0))
        XCTAssertEqual(night.end, hour(5))
    }

    func testNoNightWithoutSleepThatEndedToday() {
        XCTAssertNil(sleep([]))
        XCTAssertNil(sleep([span(1, .awake, 1, 2)]))
        XCTAssertNil(sleep([span(1, .core, -5, -4)]), "A nap of the evening before")
        XCTAssertNil(sleep([span(1, .core, 0, 6, nonce: 8)]), "Another watch")
        XCTAssertNil(sleep([span(1, .core, -30, -20)]))
    }

    func testEachNightBelongsToTheDayItEnds() throws {
        let nights = SleepNight.nights([
            span(1, .asleep, -49, -42), span(2, .asleep, -25, -21), span(3, .asleep, -20.5, -17), span(4, .asleep, -8, -7.5),
            span(5, .asleep, -1, 6), span(5, .asleep, -1, 6), span(6, .asleep, 23, 30), span(7, .asleep, -30, -28, nonce: 8),
        ], nonce: nonce, now: hour(33), calendar: calendar)
        XCTAssertEqual(nights.map(\.day), [hour(-48), hour(-24), hour(0), hour(24)])
        XCTAssertEqual(nights.map(\.start), [hour(-49), hour(-25), hour(-1), hour(23)])
        XCTAssertEqual(nights.map(\.end), [hour(-42), hour(-17), hour(6), hour(30)])
        XCTAssertEqual(nights.map(\.wakes), [0, 1, 0, 0])
        XCTAssertEqual(nights[1].other, 1800, accuracy: 0.001, "the nap of that evening")
        XCTAssertEqual(nights[2].other, 0, "the next night started before midnight, but it is not of this day")
        XCTAssertTrue(SleepNight.nights([], nonce: nonce, now: hour(9), calendar: calendar).isEmpty)
    }

    func testASleepThatEndsAtMidnightIsOfTheDayBefore() {
        let nights = SleepNight.nights([span(1, .asleep, -3, 0)], nonce: nonce, now: hour(9), calendar: calendar)
        XCTAssertEqual(nights.map(\.day), [hour(-24)])
        XCTAssertNil(sleep([span(1, .asleep, -3, 0)]))
    }

    func testThePulseOfAnEarlierNightIsReadOnItsOwn() async throws {
        let install = nonce, at = hour(-20)
        let night = try XCTUnwrap(SleepNight.nights([span(1, .asleep, -25, -17)], nonce: nonce, now: hour(9), calendar: calendar).first)
        let reader = HealthHistoryReader(available: true) { type, interval, _ in
            XCTAssertEqual(type, HKQuantityType(.heartRate))
            XCTAssertEqual(interval, DateInterval(start: night.start, end: night.end))
            return .init(samples: [52.0, 50, 57].enumerated().map { index, bpm in
                HKQuantitySample(type: HKQuantityType(.heartRate), quantity: HKQuantity(unit: .count().unitDivided(by: .minute()), doubleValue: bpm),
                                 start: at.addingTimeInterval(Double(index) * 300), end: at.addingTimeInterval(Double(index) * 300),
                                 metadata: HealthKitWriter.metadata(for: Int64(index + 1), nonce: install, suffix: ""))
            })
        }
        let pulse = try await reader.pulse(of: night, nonce: nonce)
        XCTAssertEqual(pulse, .init(low: 50, average: 53))
    }

    func testWakesAreCountedOnceEach() throws {
        XCTAssertEqual(try XCTUnwrap(sleep([span(1, .asleep, 0, 6)])).wakes, 0)
        XCTAssertEqual(try XCTUnwrap(sleep([span(1, .core, 0, 2), span(2, .awake, 2, 2.2), span(3, .deep, 2.2, 6)])).wakes, 1)
        XCTAssertEqual(try XCTUnwrap(sleep([span(1, .asleep, 0, 2), span(2, .asleep, 2.5, 4), span(3, .asleep, 4.5, 6)])).wakes, 2, "a pause between two sleeps")
        XCTAssertEqual(try XCTUnwrap(sleep([span(1, .core, 0, 2), span(2, .awake, 2.1, 2.3), span(3, .core, 2.5, 6)])).wakes, 1, "a pause next to it is the same one")
        XCTAssertEqual(try XCTUnwrap(sleep([span(1, .core, 0, 2), span(2, .core, 2.005, 6)])).wakes, 0, "eighteen seconds")
    }

    func testThePulseOfTheNightIsOnlyWhileAsleep() throws {
        let night = try XCTUnwrap(sleep([span(1, .asleep, 0, 3), span(2, .awake, 3, 4), span(3, .asleep, 4, 6)]))
        let beats = [beat(1, 1, 60), beat(2, 2, 50), beat(3, 3.5, 90), beat(4, 5, 55), beat(5, 7, 100), beat(6, 5.5, 30, nonce: 8), beat(4, 5, 55)]
        XCTAssertEqual(night.pulse(beats, nonce: nonce), .init(low: 50, average: 55))
        XCTAssertNil(night.pulse(Array(beats.prefix(2)), nonce: nonce))
    }

    func testStepsAreToldApartByDevice() {
        let steps = DaySteps(total: 5_400.4, sources: [
            .init(bundle: "com.puentewatch.wearbridge", isOurs: true, steps: 2_477), .init(bundle: "com.apple.health.5F1E", isOurs: false, steps: 4_100),
            .init(bundle: "com.other.app", isOurs: false, steps: 12)
        ])
        XCTAssertEqual([steps.total, steps.watch, steps.phone, steps.others], [5_400, 2_477, 4_100, 12])
        XCTAssertEqual(DaySteps(total: 0, sources: []).phone, 0)
    }

    func testStagesAreReadFromAppleHealth() {
        XCTAssertEqual(HealthHistoryReader.stage(HKCategoryValueSleepAnalysis.asleepDeep.rawValue), .deep)
        XCTAssertEqual(HealthHistoryReader.stage(HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue), .asleep)
        XCTAssertEqual(HealthHistoryReader.stage(HKCategoryValueSleepAnalysis.awake.rawValue), .awake)
        XCTAssertNil(HealthHistoryReader.stage(HKCategoryValueSleepAnalysis.inBed.rawValue))
        XCTAssertNil(HealthHistoryReader.stage(255))
    }

    func testAwakeIsReadButNeverCountedAsSleep() async throws {
        let install = nonce, start = hour(0)
        let reader = HealthHistoryReader(available: true) { type, _, _ in
            guard type == HKCategoryType(.sleepAnalysis) else { return .init(samples: []) }
            func sample(_ id: Int64, _ value: HKCategoryValueSleepAnalysis, _ from: Double, _ to: Double) -> HKCategorySample {
                HKCategorySample(type: HKCategoryType(.sleepAnalysis), value: value.rawValue,
                                 start: start.addingTimeInterval(from * 3600), end: start.addingTimeInterval(to * 3600),
                                 metadata: HealthKitWriter.metadata(for: id, nonce: install, suffix: ""))
            }
            return .init(samples: [sample(1, .asleepCore, 0, 2), sample(2, .awake, 2, 3), sample(3, .inBed, 0, 3)])
        }
        let result = try await reader.load(nonce: nonce, interval: DateInterval(start: hour(-6), end: hour(9)))
        XCTAssertEqual(Set(result.stages.map(\.stage)), [.core, .awake])
        XCTAssertEqual(result.samples.map(\.end), [hour(2)])
    }

    // MARK: Heart rate

    func testHeartLineAveragesTenMinutesAndBreaksWhereNothingWasMeasured() throws {
        let day = DateInterval(start: hour(0), end: hour(24))
        let line = try XCTUnwrap(HeartLine([
            beat(1, 1, 60), beat(2, 1.05, 80), beat(3, 1.5, 90), beat(4, 5, 55),
            beat(4, 5, 55), beat(5, 6, 200, nonce: 8), beat(6, -1, 190), beat(7, 7, 0),
        ], nonce: nonce, interval: day))
        XCTAssertEqual(line.points.map(\.bpm), [70, 90, 55])
        XCTAssertEqual(line.points.map(\.run), [0, 0, 1])
        XCTAssertEqual(line.alone.map(\.bpm), [55])
        XCTAssertEqual(line.low, 55)
        XCTAssertEqual(line.high, 90)
        XCTAssertEqual(line.nearest(to: hour(1.4))?.bpm, 90)
        XCTAssertNil(HeartLine([], nonce: nonce, interval: day))
    }

    // MARK: Week

    func testSummaryLeavesTheCurrentDayOutOfTheAverage() {
        let values: [Double?] = [4000, nil, 8000, 1000]
        let buckets = values.enumerated().map { HistoryBucket(date: hour(Double($0.offset) * 24), value: $0.element) }
        let summary = TrendSummary(buckets, goal: 4000)
        XCTAssertEqual(summary.total, 13_000)
        XCTAssertEqual(summary.average, 6000)
        XCTAssertEqual(summary.measured, 3)
        XCTAssertEqual(summary.periods, 4)
        XCTAssertEqual(summary.reached, 2)
        XCTAssertNil(TrendSummary(Array(buckets.suffix(1)), goal: nil).average)
        XCTAssertEqual(TrendSummary([], goal: 1).measured, 0)
    }

    // MARK: Goals

    func testGoalsMoveInRoundStepsAndNeverTurnOffByThemselves() {
        XCTAssertEqual(DailyGoal.changed(nil, .steps, up: true), 6000)
        XCTAssertNil(DailyGoal.changed(nil, .steps, up: false))
        XCTAssertEqual(DailyGoal.changed(6000, .steps, up: true), 6500)
        XCTAssertEqual(DailyGoal.changed(6200, .steps, up: true), 6500)
        XCTAssertEqual(DailyGoal.changed(6200, .steps, up: false), 6000)
        XCTAssertEqual(DailyGoal.changed(500, .steps, up: false), 500)
        XCTAssertEqual(DailyGoal.changed(1, .flights, up: false), 1)
        XCTAssertEqual(DailyGoal.changed(10, .flights, up: true), 11)
        XCTAssertEqual(DailyGoal.changed(100_000, .meters, up: true), 100_000)
    }

    func testTypedGoals() {
        XCTAssertEqual(DailyGoal.typed(" "), .off)
        XCTAssertEqual(DailyGoal.typed("7250"), .amount(7250))
        for text in ["0", "100001", "-5", "1.5", "many"] { XCTAssertEqual(DailyGoal.typed(text), .invalid, text) }
    }

    func testProgressStopsAtTheGoal() {
        XCTAssertNil(DailyGoal.progress(500, goal: nil))
        XCTAssertEqual(DailyGoal.progress(nil, goal: 1000), 0)
        XCTAssertEqual(DailyGoal.progress(500, goal: 1000), 0.5)
        XCTAssertEqual(DailyGoal.progress(5000, goal: 1000), 1)
    }

    func testEveryZeroSaysWhatToDo() {
        for metric in HistoryMetric.allCases {
            XCTAssertFalse(metric.advice(unavailable: false).isEmpty)
            XCTAssertTrue(metric.advice(unavailable: true).contains("Unlock"))
        }
    }
}
