import CoreLocation
import UIKit
import XCTest
@testable import AncsBridge

final class RouteLinkTests: XCTestCase {

    private func parse(_ text: String) -> RouteLink? { URL(string: text).flatMap(RouteLink.init) }

    func testPlaceLinkUsesThePlaceAndNotTheVisibleMapCentre() {
        XCTAssertEqual(parse("https://www.google.com/maps/place/Monserrate/@4.7,-74.1,17z/data=!3m1!4b1!4m6!3m5!1s0x0:0x0!8m2!3d4.6058!4d-74.0555!16s")?.place,
                       .point(latitude: 4.6058, longitude: -74.0555))
    }

    func testDirectionsUseTheLastStopAndItsMode() {
        let link = parse("https://www.google.com/maps/dir/Casa/Parque/@4.6,-74,13z/data=!4m14!4m13!1m5!1m1!1s0x1:0x2!2m2!1d-74.07!2d4.71!1m5!1m1!1s0x3:0x4!2m2!1d-74.0555!2d4.6058!3e2")
        XCTAssertEqual(link, RouteLink(URL(string: "https://maps.google.com/?q=4.6058,-74.0555&dirflg=w")!))
        XCTAssertEqual(link?.mode, .walk)
    }

    func testDocumentedAndTextLinks() {
        XCTAssertEqual(parse("https://www.google.com/maps/dir/?api=1&origin=a&destination=Parque+Sim%C3%B3n+Bol%C3%ADvar&travelmode=bicycling"),
                       parse("https://maps.google.com.co/?daddr=Parque+Sim%C3%B3n+Bol%C3%ADvar&saddr=x&dirflg=b"))
        XCTAssertEqual(parse("https://www.google.com/maps/dir/Casa/Parque+Central/")?.place, .search("Parque Central"))
        XCTAssertEqual(parse("https://www.google.com/maps/search/?api=1&query=4.5%2C-74.25")?.place, .point(latitude: 4.5, longitude: -74.25))
        XCTAssertNil(parse("https://www.google.com/maps/@4.6,-74,13z"))
        XCTAssertNil(parse("https://maps.google.com/?q=95,10"))
    }

    func testOnlyGoogleMapsLinksAreOpened() {
        XCTAssertEqual(RouteLink.link(in: "Parque\nhttps://maps.app.goo.gl/AbC123?g_st=ic")?.host(), "maps.app.goo.gl")
        for bad in ["http://maps.google.com/?q=1,1", "https://google.com.evil.example/maps", "https://evilgoogle.com/maps/place/x",
                    "https://www.google.com/search?q=x", "https://goo.gl/AbC", "Parque"] {
            XCTAssertNil(RouteLink.link(in: bad), bad)
        }
    }

    func testNavigationLinkReadsBackTheSame() {
        let url = RouteLink.navigation(mode: .walk, latitude: 4.6058, longitude: -74.0555)
        XCTAssertEqual(RouteLink(url)?.place, .point(latitude: 4.6058, longitude: -74.0555))
        XCTAssertEqual(RouteLink(url)?.mode, .walk)
    }

    func testPayloadMatchesTheWatch() throws {
        let payload = try XCTUnwrap(RouteLink.payload(mode: .walk, latitude: 4.6058, longitude: -74.0555))
        XCTAssertEqual(payload.count, 9)
        XCTAssertEqual(payload.first, 1)
        XCTAssertEqual(payload.dropFirst().prefix(4).reversed().reduce(0) { $0 << 8 | Int32($1) }, 46_058_000)
        XCTAssertNotNil(ToolFrame.decode(ToolFrame(op: 24, id: 1, payload: payload).data))
        XCTAssertNil(ToolFrame.decode(ToolFrame(op: 24, id: 1, payload: [3] + payload.dropFirst()).data))
        XCTAssertNil(RouteLink.payload(mode: .walk, latitude: 91, longitude: 0))
    }

    func testCityAtTheEndOfASearch() {
        let ways = PlaceQuery.cities(in: "Burger King en Bogotá")
        XCTAssertEqual(ways.map(\.city), ["king en bogota", "en bogota", "bogota"])
        XCTAssertEqual(ways.last?.rest, "burger king")
        XCTAssertEqual(PlaceQuery.cities(in: "parque central de las flores lima").last?.rest, "parque central de las flores")
        XCTAssertTrue(PlaceQuery.cities(in: "Bogotá").isEmpty)
    }

    func testNearbyMatchNeedsEveryWord() {
        XCTAssertTrue(PlaceQuery.matches("éxito lima", name: "Exito Centro", detail: "Lima, Perú"))
        XCTAssertFalse(PlaceQuery.matches("burger king bogota", name: "Burger King", detail: "Miraflores, Lima"))
    }

    /// 200 m north, then 200 m east.
    private func track() throws -> RouteTrack {
        let d = 200 / 111_320.0
        return try XCTUnwrap(RouteTrack(path: [.init(latitude: 0, longitude: 0), .init(latitude: d, longitude: 0), .init(latitude: d, longitude: d)],
                                        steps: [.init(text: "", metres: 0), .init(text: "Turn right", metres: 200), .init(text: "The destination is on your left", metres: 200)], duration: 400))
    }

    func testGuidesToTheTurnAndToTheEnd() throws {
        var track = try track()
        let d = 100 / 111_320.0
        let first = track.guide(at: .init(latitude: d, longitude: 0))
        XCTAssertEqual(first.turn, .right)
        XCTAssertEqual(first.text, "Turn right")
        XCTAssertEqual(first.toTurn, 100, accuracy: 1)
        XCTAssertEqual(first.left, 300, accuracy: 1)
        XCTAssertEqual(first.seconds, 300, accuracy: 1)
        XCTAssertEqual(first.heading, 0, accuracy: 1)
        XCTAssertLessThanOrEqual(first.ahead.count, Guide.maxPoints)
        XCTAssertEqual(first.ahead.last!.x, 200, accuracy: 1)
        let second = track.guide(at: .init(latitude: 2 * d, longitude: d))
        XCTAssertEqual(second.turn, .arrive)
        XCTAssertFalse(second.arrived)
        XCTAssertTrue(track.guide(at: .init(latitude: 2 * d, longitude: 1.9 * d)).arrived)
    }

    /// A made-up route, in the shape Apple gives them: each instruction is for the end of its step.
    func testEachStreetGoesWithItsOwnTurn() throws {
        let bends: [(metres: Double, side: Double, text: String)] = [(100, -90, "Turn left"), (200, -90, "Turn left"), (400, 90, "Turn right onto Carrera 10"),
                                                                     (100, -90, "Turn left onto Calle 20"), (150, 90, "Turn right onto Carrera 12"), (130, 0, "Prepare to park your car near Calle 22")]
        var at = SIMD2<Double>.zero, heading = 0.0, path = [at], steps = [RouteTrack.Step(text: "", metres: 0)]
        func place(_ v: SIMD2<Double>) -> CLLocationCoordinate2D { .init(latitude: v.y / 111_320, longitude: v.x / 111_320) }
        for bend in bends {
            at += SIMD2(sin(heading * .pi / 180), cos(heading * .pi / 180)) * bend.metres
            heading += bend.side
            path.append(at)
            steps.append(.init(text: bend.text, metres: bend.metres, end: place(at)))
        }
        var track = try XCTUnwrap(RouteTrack(path: path.map(place), steps: steps, duration: 300))
        var gone = 0.0
        for bend in bends {
            let now = track.guide(at: track.coordinate(at: gone + 10))
            XCTAssertEqual(now.text, bend.text)
            XCTAssertEqual(now.toTurn, bend.metres - 10, accuracy: 2)
            let turn: Turn = bend.side < 0 ? .left : bend.side > 0 ? .right : .arrive
            XCTAssertEqual(now.turn, turn)
            gone += bend.metres
        }
    }

    func testTheArrowNeverSaysTheOppositeOfTheWords() {
        XCTAssertEqual(Turn.right.agreeing(with: "Turn left onto Calle 6"), .left)
        XCTAssertEqual(Turn.straight.agreeing(with: "Bear right onto Carrera 30"), .slightRight)
        XCTAssertEqual(Turn.sharpLeft.agreeing(with: "Gira a la izquierda"), .sharpLeft)
        XCTAssertEqual(Turn.right.agreeing(with: "Continue onto Calle 6"), .right)
        XCTAssertEqual(Turn.slightLeft.agreeing(with: "At the roundabout, turn right"), .right)
    }

    func testFarFromThePathShows() throws {
        var track = try track()
        XCTAssertEqual(track.guide(at: .init(latitude: 100 / 111_320.0, longitude: -80 / 111_320.0)).off, 80, accuracy: 1)
    }

    func testTurnFromTheAngle() {
        let angles: [Double] = [0, -90, 90, 30, -30, 180, 340, -270]
        let turns: [Turn] = [.straight, .left, .right, .slightRight, .slightLeft, .uTurn, .slightLeft, .right]
        XCTAssertEqual(angles.map(Turn.of), turns)
    }

    /// The same bytes are read by WatchGuideTest.kt.
    func testGuideWireLayout() {
        var guide = Guide(turn: .right, text: "Calle 30", toTurn: 120, left: 1500, seconds: 600, heading: -90, ahead: [.zero, .init(-5, 300)], off: 0, arrived: false)
        guide.tile = .init(key: 0x0102_0304, offset: .init(10, -20), span: 800, heading: -90)
        guide.speed = 28
        XCTAssertEqual(guide.payload(imperial: false).map { String(format: "%02x", $0) }.joined(),
                       "000678000000dc050000580200000e01040302010a00ecff20030e011c0200000000fbff2c0143616c6c65203330")
    }

    private func moment(_ toTurn: Double, text: String = "Calle 30", left: Double = 9_000, off: Double = 0) -> Guide {
        Guide(turn: .right, text: text, toTurn: toTurn, left: left, seconds: 900, heading: 0, ahead: [], off: off, arrived: false)
    }

    func testTheWatchHearsLessWhenNobodyLooks() {
        var pace = GuidePace()
        XCTAssertTrue(pace.isDue(moment(5_000), at: 0))
        XCTAssertFalse(pace.isDue(moment(4_990), at: 0.5))
        XCTAssertTrue(pace.isDue(moment(4_970), at: 3), "each second while someone looks")
        pace.watched = false
        XCTAssertFalse(pace.isDue(moment(4_800), at: 20))
        XCTAssertTrue(pace.isDue(moment(4_700), at: 33))
    }

    func testATurnNeverWaits() {
        var pace = GuidePace()
        pace.watched = false
        XCTAssertTrue(pace.isDue(moment(210), at: 0))
        XCTAssertTrue(pace.isDue(moment(199), at: 1), "near now")
        XCTAssertFalse(pace.isDue(moment(190), at: 2))
        XCTAssertTrue(pace.isDue(moment(800, text: "Calle 31"), at: 3), "next turn")
    }

    func testBestLocationOnlyAroundTurnsAndWhenLost() {
        XCTAssertFalse(moment(5_000).needsBestLocation)
        XCTAssertTrue(moment(500).needsBestLocation)
        XCTAssertTrue(moment(5_000, off: 80).needsBestLocation)
    }

    func testMapSquaresCoverTheWayAhead() {
        let strip = MapStrip(span: 800, total: 5_000)
        for along in stride(from: 0.0, through: 5_000, by: 50) {
            let middle = strip.middle(strip.index(at: along))
            XCTAssertLessThan(middle - 400, along, "here is inside, at \(along)")
            XCTAssertGreaterThanOrEqual(middle + 400, min(5_000, along + 210), "and the way ahead, at \(along)")
        }
    }

    func testStreetsFitInTheLink() throws {
        // As an iPhone draws: three pixels a point
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        let image = UIGraphicsImageRenderer(size: .init(width: 220, height: 220), format: format).image { context in
            UIColor.systemTeal.setFill()
            context.fill(.init(x: 0, y: 0, width: 220, height: 220))
            UIColor.white.setFill()
            for line in 0..<12 { context.fill(.init(x: line * 20, y: 0, width: 6, height: 220)) }
        }
        for tones in [RouteStreets.dayTones, RouteStreets.nightTones, []] {
            let data = try XCTUnwrap(RouteStreets.fitting(image, tones: tones))
            XCTAssertEqual(UIImage(data: data)?.size, .init(width: RouteStreets.pixels, height: RouteStreets.pixels))
            XCTAssertLessThanOrEqual(data.count, RouteStreets.maxBytes)
        }
        let pieces = ContactBook.photo(key: 1, image: Data(count: RouteStreets.maxBytes), linkLimit: 509, most: RouteStreets.maxPieces)
        XCTAssertEqual(pieces.reduce(0) { $0 + $1.count - 6 }, RouteStreets.maxBytes)
    }

    /// Noise is the worst there is, worse than any satellite view.
    func testNoPictureIsTooHeavyForTheLink() throws {
        let side = 660
        var noise = SystemRandomNumberGenerator()
        let bytes = Data((0..<side * side).flatMap { _ in withUnsafeBytes(of: noise.next() as UInt32) { Array($0) } })
        let picture = try XCTUnwrap(CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: .init(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: XCTUnwrap(CGDataProvider(data: bytes as CFData)), decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        for tones in [RouteStreets.nightTones, RouteStreets.dayTones, []] {
            let data = try XCTUnwrap(RouteStreets.fitting(UIImage(cgImage: picture), tones: tones))
            XCTAssertLessThanOrEqual(data.count, RouteStreets.maxBytes)
            XCTAssertNotNil(UIImage(data: data))
        }
    }

    func testTheHourPaintsTheMap() {
        XCTAssertEqual([5, 6, 12, 17, 18, 23].map(RouteStreets.isNight), [true, false, false, false, true, true])
    }

    func testWhatTheWatchShows() throws {
        XCTAssertNil(MapView([0]))
        XCTAssertEqual(MapView([1]), MapView())
        let view = try XCTUnwrap(MapView([3, 1, 0x2C, 1, 0x9C, 0xFF]))
        XCTAssertEqual(view.level, 2)
        XCTAssertTrue(view.satellite)
        XCTAssertEqual(view.pan, .init(300, -100))
        XCTAssertNotNil(ToolFrame.decode(Data([1, 35, 1, 0, 0, 0, 3, 1, 0x2C, 1, 0x9C, 0xFF])))
        XCTAssertNil(ToolFrame.decode(Data([1, 35, 1, 0, 0, 0, 5])))
    }

    func testOnAHighwayTheTurnIsToldInTime() {
        func moment(_ toTurn: Double, _ speed: Double) -> Guide {
            Guide(turn: .left, text: "", toTurn: toTurn, left: 20_000, seconds: 1_000, heading: 0, ahead: [], off: 0, arrived: false, speed: speed)
        }
        XCTAssertTrue(moment(330, 28).near, "12 seconds before, at 100 km/h")
        XCTAssertFalse(moment(330, 10).near)
        XCTAssertTrue(moment(165, 28).close, "6 seconds before")
        XCTAssertFalse(moment(165, 10).close)
        XCTAssertEqual(moment(110, 28).payload(imperial: false)[0], 24)
        XCTAssertEqual(moment(330, 28).payload(imperial: false)[0], 8)
    }

    /// 100 km/h along 10 km: what the watch shows always covers the way ahead.
    func testSquaresKeepUpAtSpeed() {
        let strip = MapStrip(span: 600, total: 10_000)
        var last = -1, changes = 0
        for second in 0..<350 {
            let along = Double(second) * 28, index = strip.index(at: along), middle = strip.middle(index)
            XCTAssertGreaterThanOrEqual(middle + 300, min(10_000, along + 180))
            XCTAssertLessThanOrEqual(middle - 300, along - 60 < 0 ? 0 : along - 60)
            if index != last { changes += 1; last = index }
        }
        XCTAssertLessThan(changes, 70, "one each five seconds")
    }

    func testLeavingTheRouteAndGoingBack() {
        var check = LostCheck()
        XCTAssertEqual([50.0, 50, 10, 50, 50, 50].map { check.isLost(off: $0, accuracy: 10, along: 100) }, [false, false, false, false, false, true])
        check = LostCheck()
        XCTAssertEqual([500.0, 440, 425, 410, 400].map { check.isLost(off: 5, accuracy: 10, along: $0) }, [false, false, false, false, false])
        XCTAssertEqual([390.0, 380].map { check.isLost(off: 5, accuracy: 10, along: $0) }, [true, true], "the wrong way")
        check.wait()
        XCTAssertFalse(check.isLost(off: 500, accuracy: 10, along: 0))
        check = LostCheck()
        XCTAssertEqual([80.0, 5, 80, 80].map { check.isLost(off: $0, accuracy: 10, along: 100) }, [false, false, false, true], "clearly another street")
        check = LostCheck()
        XCTAssertEqual([80.0, 80, 80].map { check.isLost(off: $0, accuracy: 40, along: 100) }, [false, false, true], "a poor location waits more")
    }

    func testTheRouteStartsWhereTheIPhoneIsNow() {
        let now = Date()
        func place(_ latitude: Double, age: TimeInterval = 1, accuracy: Double = 10) -> CLLocation {
            .init(coordinate: .init(latitude: latitude, longitude: 0), altitude: 0, horizontalAccuracy: accuracy, verticalAccuracy: 1, timestamp: now - age)
        }
        XCTAssertTrue(place(1).isNow(at: now))
        XCTAssertFalse(place(1, age: 600).isNow(at: now), "the last place it knew")
        XCTAssertFalse(place(1, accuracy: -1).isNow(at: now))
        XCTAssertTrue(RouteFinder.isAnotherStart(place(1), after: nil))
        XCTAssertFalse(RouteFinder.isAnotherStart(place(1.001), after: place(1)), "110 m")
        XCTAssertTrue(RouteFinder.isAnotherStart(place(1.01), after: place(1)))
        XCTAssertTrue(RouteFinder.isAnotherStart(place(1), after: place(1, accuracy: 1_500)), "now it knows better")
    }

    func testAFingerOnTheMapAlwaysFindsStreets() {
        let order = RouteStreets.order(level: 0, first: [10, 3, 0, 25], counts: [300, 100, 30, 750])
        XCTAssertEqual(order.prefix(4).map(\.index), [10, 11, 12, 13], "first the ones here")
        XCTAssertEqual(order[4..<7].map(\.level), [1, 1, 2], "then the wide ones, before the rest of the way")
        XCTAssertEqual(order[7...].filter { $0.level == 0 }.map(\.index), Array(10..<210))
        XCTAssertFalse(order.contains { $0.level == 3 }, "the closest only when seen from there")
        XCTAssertEqual(RouteStreets.order(level: 3, first: [0, 0, 0, 1], counts: [2, 2, 2, 3]).prefix(2).map(\.index), [1, 2], "the end of the way")
        XCTAssertTrue(RouteStreets.order(level: 0, first: [5, 5, 5, 5], counts: [0, 0, 0, 0]).isEmpty)
    }

    func testANewRouteKeepsTheMapAlreadyDrawn() {
        let drawn = [(away: 55.0, heading: 10.0), (away: 20, heading: 350), (away: 5, heading: 180), (away: 300, heading: 0)]
        XCTAssertEqual(RouteStreets.serving(drawn, heading: 0, span: 600), 1, "the closest that can be read")
        XCTAssertEqual(RouteStreets.serving(drawn, heading: 200, span: 600), 2)
        XCTAssertNil(RouteStreets.serving(drawn, heading: 100, span: 600))
        XCTAssertNil(RouteStreets.serving([], heading: 0, span: 600))
    }

    func testTheLineKeepsItsCorners() {
        let bend: [SIMD2<Double>] = [.init(0, 0), .init(0, 50), .init(0.4, 100), .init(0, 150), .init(80, 150), .init(160, 150.5)]
        XCTAssertEqual(RouteTrack.simplified(bend, 1), [.init(0, 0), .init(0, 150), .init(160, 150.5)])
        XCTAssertEqual(RouteTrack.simplified(Array(bend.prefix(2)), 1).count, 2)
    }

    func testPlacesOfThePath() throws {
        let track = try track()
        let place = track.coordinate(at: 300)
        XCTAssertEqual(track.metres(from: .init(latitude: 0, longitude: 0), to: place).x, 100, accuracy: 1)
        XCTAssertEqual(track.metres(from: .init(latitude: 0, longitude: 0), to: place).y, 200, accuracy: 1)
    }

    func testTimeToTurnGoesOutAtOnce() {
        var guide = Guide(turn: .left, text: "Calle 30", toTurn: 60, left: 9_000, seconds: 900, heading: 0, ahead: [], off: 0, arrived: false)
        var pace = GuidePace()
        pace.watched = false
        XCTAssertTrue(pace.isDue(guide, at: 0))
        guide.toTurn = 52
        XCTAssertFalse(pace.isDue(guide, at: 1))
        guide.toTurn = 48
        XCTAssertTrue(pace.isDue(guide, at: 2), "with the screen of the watch off too")
    }

    func testNameThatWasAskedForGoesFirst() {
        func place(_ name: String, _ metres: Double) -> RouteFinder.Result { .init(name: name, detail: nil, coordinate: .init(), metres: metres) }
        let near = [place("Burger King Norte", 5_000), place("King Food", 3_000), place("Burger King Plaza", 1_000)]
        XCTAssertEqual(RouteFinder.sorted(near, for: "burger king").map(\.metres), [1_000, 5_000, 3_000])
        XCTAssertEqual(RouteFinder.sorted(near, for: "").map(\.metres), [1_000, 3_000, 5_000], "a kind of place: only the nearest")
        let far = [place("Best", 400_700), place("Other", 400_600)]
        XCTAssertEqual(RouteFinder.sorted(far, for: "plaza").map(\.name), ["Best", "Other"], "another city: Google's order")
    }

    func testGooglePlacesAnswer() {
        let answer = #"{"places":[{"formattedAddress":"Miraflores, Lima","location":{"latitude":-12.1,"longitude":-77.05},"displayName":{"text":"Burger King","languageCode":"es"}},{"displayName":{"text":"No place"}},{"displayName":{"text":"Broken"},"location":{"latitude":95,"longitude":0}}]}"#
        XCTAssertEqual(GooglePlaces.places(Data(answer.utf8)), [.init(name: "Burger King", detail: "Miraflores, Lima", latitude: -12.1, longitude: -77.05)])
        XCTAssertEqual(GooglePlaces.places(Data("{}".utf8)), [])
        XCTAssertNil(GooglePlaces.places(Data("not json".utf8)))
    }

    func testGoogleHintsAnswer() {
        let answer = #"{"suggestions":[{"placePrediction":{"structuredFormat":{"mainText":{"text":"Burger King"},"secondaryText":{"text":"Miraflores"}}}},{"queryPrediction":{}}]}"#
        XCTAssertEqual(GooglePlaces.hints(Data(answer.utf8)), [.init(title: "Burger King", subtitle: "Miraflores")])
    }

    func testGoogleQuestionPrefersHere() {
        XCTAssertNil(GooglePlaces.body(["input": "a"], near: nil)["locationBias"])
        XCTAssertNotNil(GooglePlaces.body(["input": "a"], near: .init(latitude: 10, longitude: -75))["locationBias"])
    }
}
