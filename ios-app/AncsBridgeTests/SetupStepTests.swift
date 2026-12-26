import XCTest
@testable import AncsBridge

final class SetupStepTests: XCTestCase {
    func testNothingMissingWhenEverythingIsOn() {
        XCTAssertEqual(SetupStep.missing(.init(watchSelected: true, watchTrusted: true, healthAllowed: true, notificationsAllowed: true,
                                               cameraAllowed: true, toolsAllowed: true, contactsShared: true)), [])
    }

    func testWatchStepsComeInOrderAndNeverBeforeTheirTurn() {
        XCTAssertEqual(SetupStep.missing(.init()), [.pair, .health, .notifications, .camera])
        XCTAssertEqual(SetupStep.missing(.init(watchSelected: true, healthAllowed: true, notificationsAllowed: true, cameraAllowed: true)), [.confirm])
        XCTAssertEqual(SetupStep.missing(.init(watchSelected: true, watchTrusted: true, healthAllowed: true, notificationsAllowed: true, cameraAllowed: true)),
                       [.tools, .contacts])
    }
}

final class HomeFunctionTests: XCTestCase {
    func testEveryScreenAndToolHasATile() {
        let places = HomeFunction.allCases.map(\.place)
        for screen in AppScreen.allCases { XCTAssertTrue(places.contains(.screen(screen)), screen.rawValue) }
        for tool in BridgeDestination.allCases where ![.home, .watches].contains(tool) {
            XCTAssertTrue(places.contains(.tools(tool)), tool.rawValue)
        }
        XCTAssertTrue(places.contains(.health))
    }

    func testEveryFunctionIsShownOnce() {
        let shown = HomeFunction.daily + HomeFunction.setup
        XCTAssertEqual(shown.count, HomeFunction.allCases.count)
        XCTAssertEqual(Set(shown), Set(HomeFunction.allCases))
        XCTAssertEqual(Set(shown.map(\.title)).count, shown.count)
    }

    func testNeighboursHaveDifferentColors() {
        for group in [HomeFunction.daily, HomeFunction.setup] {
            for (index, function) in group.enumerated() {
                if index % 2 == 1 { XCTAssertNotEqual(function.hue, group[index - 1].hue) }
                if index >= 2 { XCTAssertNotEqual(function.hue, group[index - 2].hue) }
            }
        }
    }

    func testTemperatureIsWhole() {
        let shown = HomeFunction.degrees(20.6, locale: Locale(identifier: "es_CO"))
        XCTAssertTrue(shown.hasPrefix("21"), shown)
        XCTAssertFalse(shown.contains("6"), shown)
    }

    func testOnlyAWorkingBridgeHasNoAdvice() {
        for state in [BridgeState.offline, .waiting, .stale, .off, .denied, .unavailable] { XCTAssertNotNil(state.advice) }
        XCTAssertNil(BridgeState.connected.advice)
    }

    func testRouteSaysWhyItCannotBeSent() {
        XCTAssertNil(RouteBlocker.current(trusted: true, canSend: true))
        XCTAssertEqual(RouteBlocker.current(trusted: true, canSend: false), .disconnected)
        XCTAssertEqual(RouteBlocker.current(trusted: false, canSend: false), .noWatch)
    }
}
