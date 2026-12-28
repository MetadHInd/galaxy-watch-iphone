import XCTest
@testable import AncsBridge

final class WatchChargedAlertTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_000_000)

    /// One letter per message: i off the charger, c charging with 1 minute left, C with an hour left, u unknown time, f full.
    private func alerts(_ messages: String) -> Int {
        var policy = WatchChargedAlertPolicy()
        return messages.filter { message in
            let charge: WatchCharge = switch message {
            case "i": .init(state: .idle)
            case "c": .init(state: .charging, fullAt: now.addingTimeInterval(60))
            case "C": .init(state: .charging, fullAt: now.addingTimeInterval(3600))
            case "u": .init(state: .charging)
            default: .init(state: .full)
            }
            return policy.accept(charge, now: now)
        }.count
    }

    func testTellsOncePerCharge() {
        XCTAssertEqual(alerts("iCcf"), 1)
        XCTAssertEqual(alerts("iCcff"), 1, "said again after a reconnection")
        XCTAssertEqual(alerts("iCcfcfuf"), 1, "topping up on the charger")
        XCTAssertEqual(alerts("iCcfiCcf"), 2, "another charge")
        XCTAssertEqual(alerts("CcfCcf"), 2, "it came off the charger out of reach")
    }

    func testSaysNothingWithoutAChargeSeen() {
        XCTAssertEqual(alerts("f"), 0)
        XCTAssertEqual(alerts("iff"), 0)
        XCTAssertEqual(alerts("iCci"), 0, "taken off before the end")
    }
}
