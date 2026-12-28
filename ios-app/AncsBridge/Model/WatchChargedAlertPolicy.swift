import Foundation

/// Says once per charge that the watch is full. Pure.
/// Only a charge seen here counts: a watch found already full on its charger may have been so for hours.
struct WatchChargedAlertPolicy {
    /// Near 100 % a watch on its charger tops itself up. With this much left it is another charge.
    static let another: TimeInterval = 15 * 60

    private var charging = false
    private var told = false

    /// Returns true when the caller should raise the alert. A lost connection says nothing: skip it.
    mutating func accept(_ charge: WatchCharge, now: Date) -> Bool {
        switch charge.state {
        case .idle:
            charging = false
            told = false
            return false
        case .charging:
            charging = true
            if let fullAt = charge.fullAt, fullAt.timeIntervalSince(now) > Self.another { told = false }
            return false
        case .full:
            defer { charging = false }
            guard charging, !told else { return false }
            told = true
            return true
        }
    }
}
