import Foundation

/// Everything about the weather beyond the temperature. Nil is what the forecast did not say. Pure.
struct WeatherDetails: Equatable {
    /// Celsius.
    var feels: Double?
    var dew: Double?
    /// Percent.
    var humidity: Int?
    /// km/h, and the degrees the wind comes from.
    var wind: Double?
    var gusts: Double?
    var windFrom: Int?
    var uv: Double?
    var uvMax: Double?
    /// Metres.
    var visibility: Double?
    /// hPa at sea level, and how much it moved in the last three hours.
    var seaLevel: Double?
    var seaLevelChange: Double?
    /// Millimetres in the last and in the next 24 hours.
    var rainPast: Double?
    var rainNext: Double?
    /// Seconds since 1970.
    var sunrise: Int?
    var sunset: Int?
    var utcOffset = 0
    /// US index, and fine particles in µg/m³.
    var air: Int?
    var particles: Double?
}

/// How the pressure moves in three hours.
enum PressureTrend: String {
    case rising = "Rising", falling = "Falling", steady = "Steady"

    init(change: Double) { self = change >= 1 ? .rising : change <= -1 ? .falling : .steady }

    var image: String { self == .rising ? "arrow.up" : self == .falling ? "arrow.down" : "equal" }
}

/// Words for a number, with the limits their own scales use.
enum WeatherLevel {
    static func uv(_ index: Double) -> String {
        switch index.rounded() {
        case ..<3: "Low"
        case ..<6: "Moderate"
        case ..<8: "High"
        case ..<11: "Very high"
        default: "Extreme"
        }
    }

    static func air(_ index: Int) -> String {
        switch index {
        case ...50: "Good"
        case ...100: "Moderate"
        case ...150: "Bad for sensitive people"
        case ...200: "Unhealthy"
        case ...300: "Very unhealthy"
        default: "Hazardous"
        }
    }

    static func feels(_ feels: Double, real: Double) -> String {
        if feels - real >= 1.5 { return "Humidity makes it feel warmer." }
        if real - feels >= 1.5 { return "Wind makes it feel cooler." }
        return "Close to the real temperature."
    }

    static func wind(_ from: Int) -> String { ["N", "NE", "E", "SE", "S", "SW", "W", "NW"][((from % 360 + 360) % 360 * 2 + 45) / 90 % 8] }

    /// The same in the language of the iPhone: Spanish says SO and O for SW and W.
    static func windShown(_ from: Int) -> String { Bundle.main.localizedString(forKey: wind(from), value: nil, table: nil) }
}

/// The moon worked out from the date, with Meeus' short formula: well under a day off.
struct Moon: Equatable {
    /// 0 new, 0.5 full, towards 1 new again.
    let phase: Double
    /// Lit part, 0 to 1.
    let light: Double

    init(_ date: Date) {
        let t = (date.timeIntervalSince1970 / 86_400 + 2_440_587.5 - 2_451_545) / 36_525
        func rad(_ degrees: Double) -> Double { degrees * .pi / 180 }
        let d = rad(297.8501921 + 445_267.1114034 * t), sun = rad(357.5291092 + 35_999.0502909 * t), moon = rad(134.9633964 + 477_198.8675055 * t)
        let far = 6.289 * sin(moon) - 2.100 * sin(sun) + 1.274 * sin(2 * d - moon) + 0.658 * sin(2 * d) + 0.214 * sin(2 * moon) + 0.110 * sin(d)
        let turn = (d + rad(far)) / (2 * .pi)
        phase = turn - turn.rounded(.down)
        light = (1 - cos(2 * .pi * phase)) / 2
    }

    private var step: Int { Int((phase * 8).rounded()) % 8 }
    var title: String {
        ["New moon", "Waxing crescent", "First quarter", "Waxing gibbous", "Full moon", "Waning gibbous", "Last quarter", "Waning crescent"][step]
    }
    var image: String {
        "moonphase." + ["new.moon", "waxing.crescent", "first.quarter", "waxing.gibbous", "full.moon", "waning.gibbous", "last.quarter", "waning.crescent"][step]
    }
}

/// What the background shows.
enum WeatherSky: CaseIterable {
    case day, twilight, night, clouds, cloudsNight, rain, storm, snow, fog

    init(code: Int, isDay: Bool, at: Int, sunrise: Int?, sunset: Int?) {
        let isTwilight = [sunrise, sunset].compactMap { $0 }.contains { abs($0 - at) < 40 * 60 }
        switch code {
        case 0, 1, 2: self = isTwilight ? .twilight : isDay ? .day : .night
        case 45, 48: self = .fog
        case 51...67, 80...82: self = .rain
        case 71...77, 85, 86: self = .snow
        case 95...99: self = .storm
        default: self = isDay ? .clouds : .cloudsNight
        }
    }

    /// From top to bottom. White text is read on every one.
    var tones: [UInt32] {
        switch self {
        case .day: [0x1D5CA6, 0x3A74AC]
        case .twilight: [0x33346B, 0xA0523F]
        case .night: [0x0B1030, 0x2A3160]
        case .clouds: [0x4A5B70, 0x66758A]
        case .cloudsNight: [0x1A2130, 0x38435A]
        case .rain: [0x2C3B4F, 0x4C6178]
        case .storm: [0x1F2233, 0x474668]
        case .snow: [0x4C6585, 0x5C7491]
        case .fog: [0x50585F, 0x6A737A]
        }
    }
}

extension Weather {
    static let detailsBytes = 33

    var sky: WeatherSky {
        WeatherSky(code: code, isDay: isDay, at: Int(at.timeIntervalSince1970), sunrise: details.sunrise, sunset: details.sunset)
    }

    /// WEATHER_MORE payload, little-endian, all ones or the lowest number for unknown. See docs/companion-protocol.md.
    func detailsPayload(miles: Bool) -> [UInt8] {
        let more = details
        func u16(_ value: Double?, _ scale: Double = 1) -> UInt16 { value.map { UInt16(clamping: min(Int(($0 * scale).rounded()), 0xFFFE)) } ?? .max }
        func i16(_ value: Double?) -> Int16 { value.map { max(Int16(clamping: Int(($0 * 10).rounded())), .min + 1) } ?? .min }
        func u8(_ value: Double?, _ scale: Double = 1) -> UInt8 { value.map { UInt8(clamping: min(Int(($0 * scale).rounded()), 0xFE)) } ?? .max }
        /// Minutes of the day at the place.
        func clock(_ time: Int?) -> UInt16 { time.map { UInt16((($0 + more.utcOffset) % 86_400 + 86_400) % 86_400 / 60) } ?? .max }
        var bytes: [UInt8] = []
        bytes.appendLittle(UInt32(clamping: Int64(at.timeIntervalSince1970)))
        bytes.append(miles ? 1 : 0)
        bytes.appendLittle(i16(more.feels))
        bytes.append(u8(more.humidity.map(Double.init)))
        bytes.appendLittle(i16(more.dew))
        bytes.appendLittle(u16(more.wind, 10))
        bytes.appendLittle(u16(more.gusts, 10))
        bytes.appendLittle(u16(more.windFrom.map(Double.init)))
        bytes.append(u8(more.uv, 10))
        bytes.append(u8(more.uvMax, 10))
        bytes.appendLittle(u16(more.visibility, 0.1))
        bytes.appendLittle(u16(more.seaLevel, 10))
        bytes.appendLittle(u16(more.rainPast, 10))
        bytes.appendLittle(u16(more.rainNext, 10))
        bytes.appendLittle(clock(more.sunrise))
        bytes.appendLittle(clock(more.sunset))
        bytes.append(UInt8(Int(Moon(at).phase * 256) % 256))
        bytes.appendLittle(u16(more.air.map(Double.init)))
        return bytes
    }
}
