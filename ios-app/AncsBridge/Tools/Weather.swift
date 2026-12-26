import Foundation

/// Where the forecast is for. Kept to about a kilometre: a forecast needs no more.
struct WeatherPlace: Codable, Equatable {
    var name: String
    let latitude: Double
    let longitude: Double
    /// Follows the iPhone instead of staying in one place.
    var followsPhone: Bool

    init(name: String, latitude: Double, longitude: Double, followsPhone: Bool) {
        self.name = name
        self.latitude = (latitude * 100).rounded() / 100
        self.longitude = (longitude * 100).rounded() / 100
        self.followsPhone = followsPhone
    }
}

/// What the home tile shows.
struct WeatherNow: Equatable {
    /// Celsius.
    let temperature: Double
    let symbol: String
}

/// A forecast, in Celsius and local hours. Pure.
struct Weather: Equatable {
    struct Hour: Equatable, Identifiable {
        let id: Int
        /// 0 to 23, at the place.
        let hour: Int
        let temperature: Double
        let code: Int
        let rain: Int
    }
    struct Day: Equatable, Identifiable {
        let id: Int
        /// 1 is Monday, 7 is Sunday.
        let weekday: Int
        let high: Double
        let low: Double
        let code: Int
        let rain: Int
    }

    let at: Date
    let place: String
    let temperature: Double
    let code: Int
    let isDay: Bool
    /// Height of the ground, in metres.
    let elevation: Double
    /// hPa at that height. Turns the pressure the watch measures into its altitude.
    let groundPressure: Double
    let hours: [Hour]
    let days: [Day]

    var now: WeatherNow { WeatherNow(temperature: temperature, symbol: Self.symbol(code, isDay: isDay)) }

    /// WMO weather codes.
    static func symbol(_ code: Int, isDay: Bool = true) -> String {
        switch code {
        case 0, 1: isDay ? "sun.max.fill" : "moon.stars.fill"
        case 2: isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        case 45, 48: "cloud.fog.fill"
        case 51...57: "cloud.drizzle.fill"
        case 61...67, 80...82: "cloud.rain.fill"
        case 71...77, 85, 86: "cloud.snow.fill"
        case 95...99: "cloud.bolt.rain.fill"
        default: "cloud.fill"
        }
    }

    static func title(_ code: Int) -> String {
        switch code {
        case 0: "Clear"
        case 1: "Mostly clear"
        case 2: "Partly cloudy"
        case 45, 48: "Fog"
        case 51...57: "Drizzle"
        case 61...67: "Rain"
        case 80...82: "Showers"
        case 71...77, 85, 86: "Snow"
        case 95...99: "Storm"
        default: "Cloudy"
        }
    }
}

// MARK: - To the watch

/// First byte of an answer to the watch's INFO_ASK.
enum InfoStatus: UInt8 {
    case ready = 0, notSet = 1, notAllowed = 2, failed = 3
}

extension Weather {
    static let maxPlaceBytes = 40

    /// WEATHER payload, little-endian. See docs/companion-protocol.md.
    func payload(fahrenheit: Bool) -> [UInt8] {
        var bytes: [UInt8] = [InfoStatus.ready.rawValue, (isDay ? 1 : 0) | (fahrenheit ? 2 : 0)]
        bytes.appendLittle(UInt32(clamping: Int64(at.timeIntervalSince1970)))
        bytes.appendLittle(Int16(clamping: Int((temperature * 10).rounded())))
        bytes.append(UInt8(clamping: code))
        bytes.appendLittle(Int16(clamping: Int(elevation.rounded())))
        bytes.appendLittle(UInt16(clamping: Int((groundPressure * 10).rounded())))
        let hours = hours.prefix(12), days = days.prefix(7)
        bytes.append(UInt8(hours.count))
        for hour in hours {
            bytes += [UInt8(clamping: hour.hour), Self.degree(hour.temperature), UInt8(clamping: hour.code), UInt8(clamping: hour.rain)]
        }
        bytes.append(UInt8(days.count))
        for day in days {
            bytes += [UInt8(clamping: day.weekday), Self.degree(day.high), Self.degree(day.low), UInt8(clamping: day.code), UInt8(clamping: day.rain)]
        }
        return bytes + place.utf8Prefix(Self.maxPlaceBytes)
    }

    private static func degree(_ value: Double) -> UInt8 { UInt8(bitPattern: Int8(clamping: Int(value.rounded()))) }
}

extension [UInt8] {
    mutating func appendLittle<Number: FixedWidthInteger>(_ value: Number) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}

extension String {
    /// As many whole characters as fit in `limit` bytes.
    func utf8Prefix(_ limit: Int) -> [UInt8] {
        var bytes: [UInt8] = []
        for character in self {
            let next = Array(String(character).utf8)
            guard bytes.count + next.count <= limit else { break }
            bytes += next
        }
        return bytes
    }
}

// MARK: - Open-Meteo

/// Free forecast without account or key. It receives the rounded place and nothing else.
enum OpenMeteo {
    struct Unexpected: Error {}

    static func url(_ place: WeatherPlace) -> URL {
        var parts = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        parts.queryItems = [
            .init(name: "latitude", value: String(place.latitude)),
            .init(name: "longitude", value: String(place.longitude)),
            .init(name: "current", value: "temperature_2m,weather_code,is_day,surface_pressure"),
            .init(name: "hourly", value: "temperature_2m,weather_code,precipitation_probability"),
            .init(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max"),
            .init(name: "forecast_hours", value: "12"),
            .init(name: "forecast_days", value: "6"),
            .init(name: "timezone", value: "auto"),
            .init(name: "timeformat", value: "unixtime")
        ]
        return parts.url!
    }

    static func load(_ place: WeatherPlace) async throws -> Weather {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.timeoutIntervalForRequest = 12
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(from: url(place))
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count < 200_000 else { throw Unexpected() }
        return try parse(data, place: place.name)
    }

    private struct Answer: Decodable {
        struct Current: Decodable {
            let time: Int
            let temperature_2m: Double
            let weather_code: Int
            let is_day: Int
            let surface_pressure: Double
        }
        struct Hourly: Decodable {
            let time: [Int]
            let temperature_2m: [Double?]
            let weather_code: [Int?]
            let precipitation_probability: [Int?]
        }
        struct Daily: Decodable {
            let time: [Int]
            let weather_code: [Int?]
            let temperature_2m_max: [Double?]
            let temperature_2m_min: [Double?]
            let precipitation_probability_max: [Int?]
        }
        let utc_offset_seconds: Int
        let elevation: Double
        let current: Current
        let hourly: Hourly
        let daily: Daily
    }

    static func parse(_ data: Data, place: String) throws -> Weather {
        let answer = try JSONDecoder().decode(Answer.self, from: data)
        func local(_ time: Int) -> Int { time + answer.utc_offset_seconds }
        func value<T>(_ list: [T?], _ index: Int) -> T? { list.indices.contains(index) ? list[index] : nil }
        let hourly = answer.hourly, daily = answer.daily
        let hours = hourly.time.indices.compactMap { index -> Weather.Hour? in
            guard let temperature = value(hourly.temperature_2m, index), let code = value(hourly.weather_code, index) else { return nil }
            return .init(id: hourly.time[index], hour: (local(hourly.time[index]) / 3600) % 24, temperature: temperature, code: code,
                         rain: value(hourly.precipitation_probability, index) ?? 0)
        }
        let days = daily.time.indices.compactMap { index -> Weather.Day? in
            guard let high = value(daily.temperature_2m_max, index), let low = value(daily.temperature_2m_min, index),
                  let code = value(daily.weather_code, index) else { return nil }
            // 1 January 1970 was a Thursday
            return .init(id: daily.time[index], weekday: (local(daily.time[index]) / 86_400 + 3) % 7 + 1, high: high, low: low, code: code,
                         rain: value(daily.precipitation_probability_max, index) ?? 0)
        }
        let now = answer.current
        guard (-90...70).contains(now.temperature_2m), (400...1100).contains(now.surface_pressure) else { throw Unexpected() }
        return Weather(at: Date(timeIntervalSince1970: TimeInterval(now.time)), place: place, temperature: now.temperature_2m,
                       code: now.weather_code, isDay: now.is_day == 1, elevation: answer.elevation,
                       groundPressure: now.surface_pressure, hours: hours, days: days)
    }
}
