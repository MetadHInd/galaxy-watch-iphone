import Foundation

/// One reading of the watch's barometer. Pure.
struct WatchPressure: Equatable {
    /// hPa where the watch is, not at sea level.
    let hectopascals: Double
    /// In three hours. Nil until the watch has measured long enough.
    let change: Double?
    let at: Date

    /// PRESSURE payload: u16 and i16 tenths of hPa. Nil when it makes no sense.
    init?(_ payload: [UInt8], at: Date) {
        guard payload.count == 4 else { return nil }
        let value = Double(UInt16(payload[0]) | UInt16(payload[1]) << 8) / 10
        let change = Int16(bitPattern: UInt16(payload[2]) | UInt16(payload[3]) << 8)
        guard (300...1100).contains(value), change == .min || abs(Int(change)) <= 300 else { return nil }
        hectopascals = value
        self.change = change == .min ? nil : Double(change) / 10
        self.at = at
    }
}

/// How far the forecast's ground pressure is from what the watch and the iPhone's GPS say together.
/// It takes in the error of the forecast and of the sensor.
struct AltitudeFix: Equatable {
    /// One height from the iPhone's GPS.
    struct Height: Equatable {
        let metres: Double
        /// Metres up or down. Not valid when zero or less.
        let accuracy: Double
        /// m/s, negative when unknown.
        let speed: Double
        let at: Date
    }

    static let accuracy = 10.0
    static let lasts: TimeInterval = 6 * 3600

    let ratio: Double
    let at: Date
    let place: WeatherPlace

    /// Nil when the height is not precise, the two are not from the same moment, or they disagree too much to be true.
    init?(_ height: Height, _ pressure: WatchPressure, _ weather: Weather, place: WeatherPlace) {
        // Moving, a few seconds are another height
        let apart = height.speed >= 0 && height.speed < 1.5 ? 90.0 : 4.0
        guard height.accuracy > 0, height.accuracy <= Self.accuracy, abs(height.at.timeIntervalSince(pressure.at)) <= apart else { return nil }
        let base = 1 + (height.metres - weather.elevation) * 0.0065 / (weather.temperature + 273.15)
        guard base > 0 else { return nil }
        let ratio = pressure.hectopascals * pow(base, 1 / 0.190263) / weather.groundPressure
        guard (0.985...1.015).contains(ratio) else { return nil }
        self.ratio = ratio
        at = pressure.at
        self.place = place
    }
}

extension Weather {
    /// Metres above the sea for the pressure the watch feels. The watch does the same sum.
    func altitude(_ pressure: Double) -> Double? {
        guard (300...1100).contains(pressure) else { return nil }
        let metres = elevation + (pow(groundPressure / pressure, 0.190263) - 1) * (temperature + 273.15) / 0.0065
        return (-500...9000).contains(metres) ? metres : nil
    }

    func corrected(by fix: AltitudeFix?, place: WeatherPlace?, now: Date = Date()) -> Weather {
        guard let fix, fix.place == place, now.timeIntervalSince(fix.at) < AltitudeFix.lasts else { return self }
        var copy = self
        copy.groundPressure *= fix.ratio
        return copy
    }
}
