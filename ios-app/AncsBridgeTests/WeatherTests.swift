import XCTest
@testable import AncsBridge

final class WeatherTests: XCTestCase {
    private let answer = Data("""
    {"latitude":4.7,"longitude":-74.1,"utc_offset_seconds":-18000,"elevation":2558.0,
     "current":{"time":1798256700,"interval":900,"temperature_2m":13.0,"weather_code":45,"is_day":0,"surface_pressure":757.1},
     "hourly":{"time":[1798254000,1798257600],"temperature_2m":[13.6,null],"weather_code":[1,45],"precipitation_probability":[null,1]},
     "daily":{"time":[1798174800,1798261200],"weather_code":[55,53],"temperature_2m_max":[23.4,22.2],"temperature_2m_min":[8.4,-1.7],
              "precipitation_probability_max":[82,88]}}
    """.utf8)

    func testReadsLocalHoursAndWeekdays() throws {
        let weather = try OpenMeteo.parse(answer, place: "Bogotá")
        XCTAssertEqual(weather.hours, [.init(id: 1798254000, hour: 22, temperature: 13.6, code: 1, rain: 0)])
        // 25 December 2026 is a Friday
        XCTAssertEqual(weather.days.map(\.weekday), [5, 6])
        XCTAssertEqual(weather.elevation, 2558)
        XCTAssertFalse(weather.isDay)
        XCTAssertEqual(weather.now.symbol, "cloud.fog.fill")
    }

    func testRejectsNonsense() {
        XCTAssertThrowsError(try OpenMeteo.parse(Data("{}".utf8), place: ""))
        let wrong = String(decoding: answer, as: UTF8.self).replacingOccurrences(of: "757.1", with: "0")
        XCTAssertThrowsError(try OpenMeteo.parse(Data(wrong.utf8), place: ""))
    }

    /// The same bytes are read by WeatherTest.kt on the watch.
    func testWireLayout() throws {
        let bytes = try OpenMeteo.parse(answer, place: "Bogotá").payload(fahrenheit: false)
        XCTAssertEqual(bytes.map { String(format: "%02x", $0) }.joined(),
                       "00003c382f6b82002dfe09931d01160e01000205170837520616fe3558426f676f74c3a1")
    }

    func testPlaceIsRoundedAndNamesAreCutOnWholeCharacters() {
        let place = WeatherPlace(name: "x", latitude: 4.71099, longitude: -74.07209, followsPhone: false)
        XCTAssertEqual(place.latitude, 4.71)
        XCTAssertEqual(place.longitude, -74.07)
        XCTAssertFalse(OpenMeteo.url(place).absoluteString.contains("4.7109"))
        XCTAssertEqual("aé".utf8Prefix(2), Array("a".utf8))
    }

    // MARK: Everything else

    /// Berlin, with invented figures: now is the third hour of the list.
    private let full = Data("""
    {"utc_offset_seconds":3600,"elevation":38.0,
     "current":{"time":1798428600,"temperature_2m":5.0,"weather_code":61,"is_day":0,"surface_pressure":1003.2,"apparent_temperature":1.0,
                "relative_humidity_2m":83,"dew_point_2m":2.3,"wind_speed_10m":15.6,"wind_direction_10m":214,"wind_gusts_10m":36.4,
                "pressure_msl":1007.9,"uv_index":0.4,"visibility":4240.0},
     "hourly":{"time":[1798340400,1798416000,1798426800,1798430400],"temperature_2m":[1,2,3,4],"weather_code":[1,1,61,61],
               "precipitation_probability":[0,0,90,95],"precipitation":[9.0,0.5,1.2,2.0],"is_day":[1,1,0,0],"pressure_msl":[1000,1009.4,1008,1007.5]},
     "daily":{"time":[1798412400],"weather_code":[80],"temperature_2m_max":[9.3],"temperature_2m_min":[4.3],"precipitation_probability_max":[100],
              "sunrise":[1798442223],"sunset":[1798469919],"uv_index_max":[1.05]}}
    """.utf8)

    func testReadsEveryFigure() throws {
        let weather = try OpenMeteo.parse(full, place: "Berlin"), more = weather.details
        XCTAssertEqual(weather.hours.map(\.id), [1798426800, 1798430400], "past hours are not shown")
        XCTAssertEqual(weather.hours.map(\.isLight), [false, false])
        XCTAssertEqual([more.feels, more.dew, more.wind, more.gusts, more.uv, more.uvMax, more.visibility, more.seaLevel], [1, 2.3, 15.6, 36.4, 0.4, 1.05, 4240, 1007.9])
        XCTAssertEqual([more.humidity, more.windFrom, more.sunrise, more.sunset], [83, 214, 1798442223, 1798469919])
        XCTAssertEqual(try XCTUnwrap(more.seaLevelChange), -1.5, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(more.rainPast), 1.7, accuracy: 0.001, "the oldest is over a day ago")
        XCTAssertEqual(more.rainNext, 2)
        XCTAssertEqual(weather.sky, .rain)
    }

    func testAForecastWithoutTheNewFiguresIsStillAForecast() throws {
        XCTAssertEqual(try OpenMeteo.parse(answer, place: "").details, WeatherDetails(utcOffset: -18000))
        XCTAssertNil(OpenMeteo.parseAir(Data("{}".utf8)))
        let air = OpenMeteo.parseAir(Data(#"{"current":{"us_aqi":34,"pm2_5":2.8}}"#.utf8))
        XCTAssertEqual(air?.0, 34)
        XCTAssertEqual(air?.1, 2.8)
    }

    /// The same bytes are read by WatchWeatherTest.kt on the watch.
    func testDetailsWireLayout() throws {
        var weather = try OpenMeteo.parse(full, place: "")
        weather.details.air = 34
        let hex = { (bytes: [UInt8]) in bytes.map { String(format: "%02x", $0) }.joined() }
        let bytes = weather.detailsPayload(miles: false)
        XCTAssertEqual(bytes.count, Weather.detailsBytes)
        XCTAssertEqual(hex(bytes), "b8d7316b000a005317009c006c01d600040ba8015f2711001400f101be03a82200")
        weather.details = WeatherDetails()
        XCTAssertEqual(hex(Array(weather.detailsPayload(miles: true).dropLast(3).dropFirst(4))), "010080ff0080ffffffffffffffffffffffffffffffffffffffff")
    }

    func testTheMoon() {
        func moon(_ iso: String) -> Moon { Moon(ISO8601DateFormatter().date(from: iso)!) }
        // Meeus, example 48.a
        XCTAssertEqual(moon("1992-04-12T00:00:00Z").light, 0.6786, accuracy: 0.005)
        XCTAssertEqual(moon("2026-12-24T01:28:00Z").title, "Full moon")
        XCTAssertEqual(moon("2026-12-24T01:28:00Z").phase, 0.5, accuracy: 0.005)
        XCTAssertEqual(moon("2027-01-07T20:24:00Z").title, "New moon")
        XCTAssertEqual(moon("2026-12-28T00:00:00Z").title, "Waning gibbous")
    }

    func testWordsForTheFigures() {
        XCTAssertEqual([0, 45, 90, 214, 337, 338, 359].map(WeatherLevel.wind), ["N", "NE", "E", "SW", "NW", "N", "N"])
        XCTAssertEqual([2.4, 2.5, 7, 10, 11].map(WeatherLevel.uv), ["Low", "Moderate", "High", "Very high", "Extreme"])
        XCTAssertEqual(WeatherLevel.air(151), "Unhealthy")
        XCTAssertEqual([-1.2, 0.9, 1].map { PressureTrend(change: $0) }, [.falling, .steady, .rising])
    }

    func testWhiteTextReadsOnEverySky() {
        for sky in WeatherSky.allCases {
            for tone in sky.tones {
                let channels = [16, 8, 0].map { Double(tone >> $0 & 0xFF) / 255 }
                XCTAssertGreaterThanOrEqual(Wash.contrast(channels, [1, 1, 1]), 4.5, "\(sky) \(String(tone, radix: 16))")
            }
        }
        XCTAssertEqual(WeatherSky(code: 1, isDay: true, at: 1000, sunrise: 0, sunset: 90_000), .twilight)
        XCTAssertEqual(WeatherSky(code: 1, isDay: true, at: 9000, sunrise: 0, sunset: 90_000), .day)
    }

    // MARK: The watch's barometer

    private let here = WeatherPlace(name: "A", latitude: 1, longitude: 2, followsPhone: true)

    func testReadsThePressureOfTheWatch() throws {
        let reading = try XCTUnwrap(WatchPressure([0x93, 0x1d, 0xf4, 0xff], at: .now))
        XCTAssertEqual(reading.hectopascals, 757.1)
        XCTAssertEqual(reading.change, -1.2)
        XCTAssertNil(try XCTUnwrap(WatchPressure([0x93, 0x1d, 0x00, 0x80], at: .now)).change)
        for wrong: [UInt8] in [[], [0x93, 0x1d], [0, 0, 0, 0], [0xff, 0xff, 0, 0], [0x93, 0x1d, 0xff, 0x7f]] { XCTAssertNil(WatchPressure(wrong, at: .now)) }
    }

    func testAPreciseHeightCorrectsTheAltitude() throws {
        let weather = try OpenMeteo.parse(answer, place: "A"), now = Date()
        let reading = try XCTUnwrap(WatchPressure([0x93, 0x1d, 0, 0x80], at: now))
        XCTAssertEqual(try XCTUnwrap(weather.altitude(reading.hectopascals)), 2558, accuracy: 0.5)
        func height(_ accuracy: Double, speed: Double = 0, late: Double = 0, metres: Double = 2600) -> AltitudeFix.Height {
            .init(metres: metres, accuracy: accuracy, speed: speed, at: now.addingTimeInterval(late))
        }
        let fix = try XCTUnwrap(AltitudeFix(height(5), reading, weather, place: here))
        let better = weather.corrected(by: fix, place: here, now: now)
        XCTAssertEqual(try XCTUnwrap(better.altitude(reading.hectopascals)), 2600, accuracy: 0.5)
        // It goes on correcting when the weather brings another pressure
        XCTAssertEqual(try XCTUnwrap(better.altitude(reading.hectopascals - 1)), 2612, accuracy: 2)
        XCTAssertNil(AltitudeFix(height(25), reading, weather, place: here), "not precise")
        XCTAssertNil(AltitudeFix(height(-1), reading, weather, place: here), "not valid")
        XCTAssertNil(AltitudeFix(height(5, speed: 15, late: 20), reading, weather, place: here), "in a car, twenty seconds later")
        XCTAssertNotNil(AltitudeFix(height(5, late: 20), reading, weather, place: here))
        XCTAssertNil(AltitudeFix(height(5, metres: 100), reading, weather, place: here), "too far to be true")
        XCTAssertEqual(weather.corrected(by: fix, place: nil, now: now), weather, "another place")
        XCTAssertEqual(weather.corrected(by: fix, place: here, now: now.addingTimeInterval(7 * 3600)), weather, "too old")
    }

    @MainActor func testOtherCitiesDoNotChangeTheWatch() async throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let weather = try OpenMeteo.parse(answer, place: "B")
        let center = WeatherCenter(defaults: defaults) { _ in weather }
        center.choose(here)
        let other = WeatherPlace(name: "B", latitude: 5, longitude: 6, followsPhone: false)
        center.add(other)
        center.add(other)
        for _ in 0..<100 where center.elsewhere[other] == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(center.elsewhere[other], weather)
        XCTAssertEqual(center.place, here)
        XCTAssertEqual(WeatherCenter(defaults: defaults).cities, [other])
        center.remove(other)
        XCTAssertTrue(center.elsewhere.isEmpty)
        XCTAssertEqual(WeatherCenter(defaults: defaults).cities, [])
    }

    func testAgendaKeepsOrderAndFitsTheLink() {
        let items = (0..<30).map { AgendaItem(kind: .event, title: "Meeting \($0)", start: Date(timeIntervalSince1970: 2_000_000_000 - Double($0))) }
        let bytes = Agenda.payload(items, limit: 60)
        XCTAssertLessThanOrEqual(bytes.count, 60)
        XCTAssertEqual(bytes[1], 3)
        XCTAssertEqual(String(decoding: bytes[8..<18], as: UTF8.self), "Meeting 29")
        XCTAssertEqual(Agenda.payload([], limit: 60), [0, 0])
    }

    func testAsksOnceAndReusesAFreshForecast() async throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        var loads = 0
        let weather = try OpenMeteo.parse(answer, place: "A")
        let center = WeatherCenter(defaults: defaults) { _ in loads += 1; return weather }
        let none = await withCheckedContinuation { done in center.refresh { done.resume(returning: $0) } }
        XCTAssertNil(none)
        await MainActor.run { center.choose(WeatherPlace(name: "A", latitude: 1, longitude: 2, followsPhone: false)) }
        for _ in 0..<2 {
            let found = await withCheckedContinuation { done in DispatchQueue.main.async { center.refresh { done.resume(returning: $0) } } }
            XCTAssertEqual(found, weather)
        }
        XCTAssertEqual(loads, 1)
        XCTAssertEqual(WeatherCenter(defaults: defaults).place?.name, "A")
    }
}
