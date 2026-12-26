import XCTest
@testable import AncsBridge

/// Plausibility rules applied before HealthKit. All values are synthetic.
final class HealthRecordValidatorTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var nowMs: Int64 { 1_800_000_000_000 }
    private let fourDays: TimeInterval = 345_600

    private func issue(_ payload: HealthRecordPayload, maximumDuration: TimeInterval? = 345_600) -> HealthRecordIssue? {
        HealthRecordValidator.issue(in: payload, now: now, maximumDuration: maximumDuration)
    }

    private func header(start: Int64, end: Int64, meters: UInt32 = 0) -> WorkoutHeader {
        WorkoutHeader(activityType: 0, startMs: start, endMs: end, activeMinutes: 0, caloriesTenths: 0,
                      distanceMeters: meters, avgHeartRate: 0, maxHeartRate: 0, hrSampleCount: 0, gpsPointCount: 0)
    }

    private func point(_ lat: Int32, _ lng: Int32, alt: Float32 = 10, at ms: Int64) -> GpsPoint {
        GpsPoint(latitudeE7: lat, longitudeE7: lng, altitudeMeters: alt, timestampMs: ms)
    }

    func testHeartRateBounds() {
        for bpm: UInt16 in [20, 72, 300] { XCTAssertNil(issue(.heartRate(bpm: bpm, startMs: 1))) }
        for bpm: UInt16 in [0, 19, 301, .max] {
            XCTAssertEqual(issue(.heartRate(bpm: bpm, startMs: 1)), .value)
        }
    }

    func testDatesMustBePositiveAndOrdered() {
        for start: Int64 in [0, -1, .min] {
            XCTAssertEqual(issue(.heartRate(bpm: 72, startMs: start)), .date)
            XCTAssertEqual(issue(.sleep(stage: 1, startMs: start, endMs: 10)), .date)
        }
        XCTAssertEqual(issue(.steps(count: 1, startMs: 11, endMs: 10)), .date)
        XCTAssertNil(issue(.steps(count: 1, startMs: 10, endMs: 10)))
        XCTAssertEqual(issue(.steps(count: 1, startMs: 1, endMs: .max)), .date)
    }

    func testFutureAllowsTenMinutesOfClockSkew() {
        XCTAssertNil(issue(.heartRate(bpm: 72, startMs: nowMs + 600_000)))
        XCTAssertEqual(issue(.heartRate(bpm: 72, startMs: nowMs + 600_001)), .date)
        XCTAssertNil(issue(.sleep(stage: 1, startMs: nowMs, endMs: nowMs + 600_000)))
        XCTAssertEqual(issue(.sleep(stage: 1, startMs: nowMs, endMs: nowMs + 600_001)), .date)
    }

    func testDurationLimitComesFromTheCaller() {
        let limit = Int64(fourDays) * 1000
        XCTAssertNil(issue(.sleep(stage: 1, startMs: 1, endMs: 1 + limit)))
        XCTAssertEqual(issue(.sleep(stage: 1, startMs: 1, endMs: 2 + limit)), .duration)
        XCTAssertNil(issue(.sleep(stage: 1, startMs: 1, endMs: 2 + limit), maximumDuration: nil))
    }

    func testCountLimitsGrowWithDuration() {
        // Up to five minutes share the same allowance: the watch reports in batches.
        XCTAssertNil(issue(.steps(count: 3_000, startMs: 1, endMs: 1)))
        XCTAssertEqual(issue(.steps(count: 3_001, startMs: 1, endMs: 300_001)), .value)
        XCTAssertNil(issue(.steps(count: 36_000, startMs: 1, endMs: 3_600_001)))
        XCTAssertEqual(issue(.steps(count: 36_001, startMs: 1, endMs: 3_600_001)), .value)
        XCTAssertNil(issue(.floors(count: 300, startMs: 1, endMs: 1)))
        XCTAssertEqual(issue(.floors(count: 301, startMs: 1, endMs: 1)), .value)
        XCTAssertNil(issue(.distanceCm(count: 1_500_000, startMs: 1, endMs: 1)))
        XCTAssertEqual(issue(.distanceCm(count: 1_500_001, startMs: 1, endMs: 1)), .value)
    }

    func testWorkoutHeader() {
        func issue(_ header: WorkoutHeader) -> HealthRecordIssue? {
            HealthRecordValidator.issue(in: .workoutHeader(header), now: now, maximumDuration: fourDays)
        }
        XCTAssertNil(issue(header(start: nowMs - 3_600_000, end: nowMs, meters: 10_000)))
        XCTAssertEqual(issue(header(start: 0, end: nowMs)), .date)
        XCTAssertEqual(issue(header(start: nowMs, end: nowMs - 1)), .date)
        XCTAssertEqual(issue(header(start: nowMs, end: nowMs + 600_001)), .date)
        XCTAssertEqual(issue(header(start: nowMs - 345_600_001, end: nowMs)), .duration)
        XCTAssertEqual(issue(header(start: nowMs - 3_600_000, end: nowMs, meters: .max)), .value)
    }

    func testWorkoutKeepsOnlyPlausibleHeartRatesInsideIt() {
        let kept = HealthRecordValidator.usableHeartRates(
            [(99, 80), (100, 80), (150, 19), (160, 20), (170, 301), (200, 300), (201, 80)],
            in: header(start: 100, end: 200))
        XCTAssertEqual(kept.map(\.timestampMs), [100, 160, 200])
    }

    func testWorkoutKeepsOnlyValidRoutePointsInsideIt() {
        let points = [
            point(900_000_000, 1_800_000_000, at: 100),
            point(-900_000_000, -1_800_000_000, at: 200),
            point(900_000_001, 0, at: 150),
            point(.min, 0, at: 150),
            point(0, 1_800_000_001, at: 150),
            point(0, .min, at: 150),
            point(1, 1, alt: .nan, at: 150),
            point(1, 1, alt: .infinity, at: 150),
            point(1, 1, at: 99),
            point(1, 1, at: 201),
        ]
        let kept = HealthRecordValidator.usableRoute(points, in: header(start: 100, end: 200))
        XCTAssertEqual(kept.map(\.timestampMs), [100, 200])
    }

    /// HKQuantitySample raises an exception past these limits, so they are read
    /// from the SDK at run time instead of being written down here.
    func testHealthKitDurationLimitsReachTheValidator() {
        let writer = MockHealthKitWriter()
        for metric in HealthMetric.allCases {
            let type = metric.sampleType
            XCTAssertEqual(writer.maximumDuration(for: metric),
                           type.isMaximumDurationRestricted ? type.maximumAllowedDuration : nil)
        }
        XCTAssertEqual(writer.maximumWorkoutDuration(for: header(start: 1, end: 2, meters: 5)),
                       HealthMetric.workout.sampleType.maximumAllowedDuration)
    }
}
