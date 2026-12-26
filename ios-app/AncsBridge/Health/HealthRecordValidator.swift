import Foundation

/// Why a record cannot be saved. Raw values go into error messages, so they
/// never carry a health value.
enum HealthRecordIssue: String {
    case date = "invalid date"
    case duration = "too long"
    case value = "implausible value"
}

/// Plausibility rules applied to decoded records before HealthKit. Pure domain
/// logic: duration limits per HealthKit type are supplied by the caller.
///
/// Limits are deliberately loose. A rejected record is never ACKed, so the watch
/// keeps resending it until it expires; only corrupt data should end up there.
enum HealthRecordValidator {

    static let heartRateRange: ClosedRange<UInt16> = 20...300
    /// The watch and iPhone clocks may disagree by this much.
    static let clockTolerance: TimeInterval = 10 * 60

    /// Per-second ceilings well above human performance.
    private static let maxStepsPerSecond = 10.0
    private static let maxFlightsPerSecond = 1.0
    private static let maxMetersPerSecond = 50.0
    /// Shorter intervals share one allowance: the watch groups readings in
    /// five-minute buckets and sensors may deliver a batch with a short interval.
    private static let minimumRateWindow: TimeInterval = 5 * 60

    /// `maximumDuration` is nil when the destination type has no limit.
    static func issue(in payload: HealthRecordPayload, now: Date, maximumDuration: TimeInterval?) -> HealthRecordIssue? {
        switch payload {
        case .heartRate(let bpm, let startMs):
            return intervalIssue(startMs, startMs, now: now, maximumDuration: maximumDuration)
                ?? (heartRateRange.contains(bpm) ? nil : .value)
        case .steps(let count, let startMs, let endMs):
            return intervalIssue(startMs, endMs, now: now, maximumDuration: maximumDuration)
                ?? rateIssue(Double(count), perSecond: maxStepsPerSecond, startMs, endMs)
        case .floors(let count, let startMs, let endMs):
            return intervalIssue(startMs, endMs, now: now, maximumDuration: maximumDuration)
                ?? rateIssue(Double(count), perSecond: maxFlightsPerSecond, startMs, endMs)
        case .distanceCm(let count, let startMs, let endMs):
            return intervalIssue(startMs, endMs, now: now, maximumDuration: maximumDuration)
                ?? rateIssue(Double(count) / 100, perSecond: maxMetersPerSecond, startMs, endMs)
        case .sleep(_, let startMs, let endMs):
            return intervalIssue(startMs, endMs, now: now, maximumDuration: maximumDuration)
        case .workoutHeader(let header):
            // avgHeartRate and maxHeartRate are not saved, so they cannot cost the workout.
            return intervalIssue(header.startMs, header.endMs, now: now, maximumDuration: maximumDuration)
                ?? rateIssue(Double(header.distanceMeters), perSecond: maxMetersPerSecond, header.startMs, header.endMs)
        case .sleepSummary, .workoutHrStream, .workoutGps, .battery:
            return nil // never saved on their own
        }
    }

    /// Samples of a workout worth saving. A single bad reading is dropped instead
    /// of rejecting the workout: that would never be ACKed and the whole session
    /// would be lost. Depends only on the workout, so a retry keeps the same samples.
    static func usableHeartRates(_ samples: [(timestampMs: Int64, bpm: UInt16)],
                                 in header: WorkoutHeader) -> [(timestampMs: Int64, bpm: UInt16)] {
        samples.filter { heartRateRange.contains($0.bpm) && contains($0.timestampMs, header) }
    }

    /// Route points worth saving. Same rule as heart rates.
    static func usableRoute(_ points: [GpsPoint], in header: WorkoutHeader) -> [GpsPoint] {
        points.filter {
            (-900_000_000...900_000_000).contains($0.latitudeE7)
                && (-1_800_000_000...1_800_000_000).contains($0.longitudeE7)
                && $0.altitudeMeters.isFinite && contains($0.timestampMs, header)
        }
    }

    private static func contains(_ ms: Int64, _ header: WorkoutHeader) -> Bool {
        ms >= header.startMs && ms <= header.endMs
    }

    private static func intervalIssue(_ startMs: Int64, _ endMs: Int64, now: Date,
                                      maximumDuration: TimeInterval?) -> HealthRecordIssue? {
        guard startMs > 0, endMs >= startMs,
              Double(endMs) <= (now.timeIntervalSince1970 + clockTolerance) * 1000 else { return .date }
        if let maximumDuration, seconds(startMs, endMs) > maximumDuration { return .duration }
        return nil
    }

    private static func rateIssue(_ amount: Double, perSecond limit: Double,
                                  _ startMs: Int64, _ endMs: Int64) -> HealthRecordIssue? {
        amount <= limit * max(seconds(startMs, endMs), minimumRateWindow) ? nil : .value
    }

    /// Both ends are positive and ordered here, so the subtraction cannot overflow.
    private static func seconds(_ startMs: Int64, _ endMs: Int64) -> TimeInterval {
        Double(endMs - startMs) / 1000
    }
}
