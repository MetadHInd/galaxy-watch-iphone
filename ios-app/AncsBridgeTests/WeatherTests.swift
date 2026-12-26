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
