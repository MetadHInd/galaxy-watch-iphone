import Foundation

/// Where the forecast is for. Kept to about a kilometre: a forecast needs no more.
struct WeatherPlace: Codable, Hashable {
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
        var isDay: Bool?
        /// What the forecast says, or six to six.
        var isLight: Bool { isDay ?? (6..<18).contains(hour) }
    }
    struct Day: Equatable, Identifiable {
        let id: Int
        /// 1 is Monday, 7 is Sunday.
        let weekday: Int
        let high: Double
        let low: Double
        let code: Int
        let rain: Int
        var sunrise: Int?
        var sunset: Int?
    }

    let at: Date
    let place: String
    let temperature: Double
    let code: Int
    let isDay: Bool
    /// Height of the ground, in metres.
    let elevation: Double
    /// hPa at that height. Turns the pressure the watch measures into its altitude.
    var groundPressure: Double
    let hours: [Hour]
    let days: [Day]
    var details = WeatherDetails()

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
        case 0: String(localized: "Clear")
        case 1: String(localized: "Mostly clear")
        case 2: String(localized: "Partly cloudy")
        case 45, 48: String(localized: "Fog")
        case 51...57: String(localized: "Drizzle")
        case 61...67: String(localized: "Rain")
        case 80...82: String(localized: "Showers")
        case 71...77, 85, 86: String(localized: "Snow")
        case 95...99: String(localized: "Storm")
        default: String(localized: "Cloudy")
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
            .init(name: "current", value: "temperature_2m,weather_code,is_day,surface_pressure,apparent_temperature,relative_humidity_2m,dew_point_2m,wind_speed_10m,wind_direction_10m,wind_gusts_10m,pressure_msl,uv_index,visibility"),
            .init(name: "hourly", value: "temperature_2m,weather_code,precipitation_probability,precipitation,is_day,pressure_msl"),
            .init(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,sunrise,sunset,uv_index_max"),
            .init(name: "past_hours", value: "24"),
            .init(name: "forecast_hours", value: "25"),
            .init(name: "forecast_days", value: "10"),
            .init(name: "timezone", value: "auto"),
            .init(name: "timeformat", value: "unixtime")
        ]
        return parts.url!
    }

    static func airURL(_ place: WeatherPlace) -> URL {
        var parts = URLComponents(string: "https://air-quality-api.open-meteo.com/v1/air-quality")!
        parts.queryItems = [
            .init(name: "latitude", value: String(place.latitude)),
            .init(name: "longitude", value: String(place.longitude)),
            .init(name: "current", value: "us_aqi,pm2_5")
        ]
        return parts.url!
    }

    static func load(_ place: WeatherPlace) async throws -> Weather {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.timeoutIntervalForRequest = 12
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        @Sendable func read(_ url: URL) async throws -> Data {
            let (data, response) = try await session.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200, data.count < 200_000 else { throw Unexpected() }
            return data
        }
        // The air is one more figure: without it there is still a forecast
        async let air = try? read(airURL(place))
        var weather = try parse(await read(url(place)), place: place.name)
        if let found = await air.flatMap(parseAir) { (weather.details.air, weather.details.particles) = found }
        return weather
    }

    static func parseAir(_ data: Data) -> (Int?, Double?)? {
        struct Answer: Decodable {
            struct Current: Decodable { let us_aqi: Double?; let pm2_5: Double? }
            let current: Current
        }
        guard let now = try? JSONDecoder().decode(Answer.self, from: data).current else { return nil }
        return (now.us_aqi.flatMap { (0...1000).contains($0) ? Int($0.rounded()) : nil }, now.pm2_5.flatMap { (0...5000).contains($0) ? $0 : nil })
    }

    private struct Answer: Decodable {
        struct Current: Decodable {
            let time: Int
            let temperature_2m: Double
            let weather_code: Int
            let is_day: Int
            let surface_pressure: Double
            let apparent_temperature: Double?
            let relative_humidity_2m: Double?
            let dew_point_2m: Double?
            let wind_speed_10m: Double?
            let wind_direction_10m: Double?
            let wind_gusts_10m: Double?
            let pressure_msl: Double?
            let uv_index: Double?
            let visibility: Double?
        }
        struct Hourly: Decodable {
            let time: [Int]
            let temperature_2m: [Double?]
            let weather_code: [Int?]
            let precipitation_probability: [Int?]
            let precipitation: [Double?]?
            let is_day: [Int?]?
            let pressure_msl: [Double?]?
        }
        struct Daily: Decodable {
            let time: [Int]
            let weather_code: [Int?]
            let temperature_2m_max: [Double?]
            let temperature_2m_min: [Double?]
            let precipitation_probability_max: [Int?]
            let sunrise: [Int?]?
            let sunset: [Int?]?
            let uv_index_max: [Double?]?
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
        func value<T>(_ list: [T?]?, _ index: Int) -> T? { list.flatMap { $0.indices.contains(index) ? $0[index] : nil } }
        let hourly = answer.hourly, daily = answer.daily
        let hours = hourly.time.indices.compactMap { index -> Weather.Hour? in
            // The past ones are only for the rain and the pressure
            guard hourly.time[index] + 3600 > answer.current.time,
                  let temperature = value(hourly.temperature_2m, index), let code = value(hourly.weather_code, index) else { return nil }
            let time: Int = hourly.time[index], hour: Int = (local(time) / 3600) % 24
            let rain: Int = value(hourly.precipitation_probability, index) ?? 0
            let light: Int? = value(hourly.is_day, index)
            let isDay: Bool? = light.map { (flag: Int) -> Bool in flag == 1 }
            return Weather.Hour(id: time, hour: hour, temperature: temperature, code: code, rain: rain, isDay: isDay)
        }
        let days = daily.time.indices.compactMap { index -> Weather.Day? in
            guard let high = value(daily.temperature_2m_max, index), let low = value(daily.temperature_2m_min, index),
                  let code = value(daily.weather_code, index) else { return nil }
            // 1 January 1970 was a Thursday
            let time: Int = daily.time[index], weekday: Int = (local(time) / 86_400 + 3) % 7 + 1
            let rain: Int = value(daily.precipitation_probability_max, index) ?? 0
            let sunrise: Int? = value(daily.sunrise, index), sunset: Int? = value(daily.sunset, index)
            return Weather.Day(id: time, weekday: weekday, high: high, low: low, code: code, rain: rain, sunrise: sunrise, sunset: sunset)
        }
        let now = answer.current
        guard (-90...70).contains(now.temperature_2m), (400...1100).contains(now.surface_pressure) else { throw Unexpected() }
        func sane(_ value: Double?, _ range: ClosedRange<Double>) -> Double? { value.flatMap { range.contains($0) ? $0 : nil } }
        /// Each figure is the rain of the hour that ends there.
        func rain(from: Int, to: Int) -> Double? {
            let all = hourly.time.indices.compactMap { from < hourly.time[$0] && hourly.time[$0] <= to ? sane(value(hourly.precipitation, $0), 0...1000) : nil }
            return all.isEmpty ? nil : all.reduce(0, +)
        }
        let day = 86_400, seaLevel = sane(now.pressure_msl, 850...1100)
        let before = hourly.time.indices.min { abs(hourly.time[$0] - now.time + 3 * 3600) < abs(hourly.time[$1] - now.time + 3 * 3600) }
            .flatMap { abs(hourly.time[$0] - now.time + 3 * 3600) <= 1800 ? sane(value(hourly.pressure_msl, $0), 850...1100) : nil }
        let details = WeatherDetails(
            feels: sane(now.apparent_temperature, -100...80), dew: sane(now.dew_point_2m, -100...60),
            humidity: sane(now.relative_humidity_2m, 0...100).map { Int($0.rounded()) },
            wind: sane(now.wind_speed_10m, 0...500), gusts: sane(now.wind_gusts_10m, 0...500),
            windFrom: sane(now.wind_direction_10m, 0...360).map { Int($0.rounded()) % 360 },
            uv: sane(now.uv_index, 0...25), uvMax: sane(value(daily.uv_index_max, 0), 0...25), visibility: sane(now.visibility, 0...500_000),
            seaLevel: seaLevel, seaLevelChange: seaLevel.flatMap { seaLevel in before.map { seaLevel - $0 } },
            rainPast: rain(from: now.time - day, to: now.time), rainNext: rain(from: now.time, to: now.time + day),
            sunrise: value(daily.sunrise, 0), sunset: value(daily.sunset, 0), utcOffset: answer.utc_offset_seconds)
        return Weather(at: Date(timeIntervalSince1970: TimeInterval(now.time)), place: place, temperature: now.temperature_2m,
                       code: now.weather_code, isDay: now.is_day == 1, elevation: answer.elevation,
                       groundPressure: now.surface_pressure, hours: hours, days: days, details: details)
    }
}
