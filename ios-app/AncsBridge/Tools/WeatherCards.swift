import SwiftUI

/// What the watch adds to the forecast of the place where it is.
struct WatchAir: Equatable {
    let pressure: WatchPressure?
    let altitude: Double?
}

/// One forecast from top to bottom over its own sky.
struct ForecastPage<Top: View, Bottom: View>: View {
    let weather: Weather
    var watch: WatchAir?
    @ViewBuilder var top: () -> Top
    @ViewBuilder var bottom: () -> Bottom
    @ScaledMetric(relativeTo: .subheadline) private var column = 150.0

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                header
                top()
                hours
                days
                LazyVGrid(columns: [GridItem(.adaptive(minimum: column), spacing: 12, alignment: .top)], spacing: 12) { cards }
                bottom()
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .foregroundStyle(.white)
        .background(SkyBackground(sky: weather.sky))
        .toolbarColorScheme(.dark, for: .navigationBar)
        .environment(\.colorScheme, .dark)
    }

    private var header: some View {
        VStack(spacing: 2) {
            // A long name takes two lines instead of running over the painted sun
            Text(weather.place).font(.title).padding(.horizontal, 64)
            Text(WeatherText.degrees(weather.temperature)).font(.system(size: 92, weight: .thin)).minimumScaleFactor(0.6).lineLimit(1)
            Text(Weather.title(weather.code)).font(.title3.weight(.medium))
            if let today = weather.days.first {
                Text("H: \(WeatherText.degrees(today.high))  L: \(WeatherText.degrees(today.low))").font(.title3.weight(.medium))
                    .accessibilityLabel("High \(WeatherText.degrees(today.high)), low \(WeatherText.degrees(today.low))")
            }
            if let feels = weather.details.feels {
                Text(String(localized: "Feels like \(WeatherText.degrees(feels))") + (weather.details.humidity.map { String(localized: " · Humidity \($0)%") } ?? "")).font(.subheadline)
            }
        }
        .multilineTextAlignment(.center)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    // MARK: Hours

    /// An hour, or the sun coming up or down between two.
    private struct Step: Identifiable {
        let id: Int
        let title: String
        let image: String
        let value: String
        let rain: Int
    }

    private var steps: [Step] {
        let hours = weather.hours.prefix(25)
        guard let first = hours.first, let last = hours.last else { return [] }
        let sun = weather.days.prefix(2).flatMap { day in
            [day.sunrise.map { Step(id: $0, title: clock($0), image: "sunrise.fill", value: String(localized: "Sunrise"), rain: 0) },
             day.sunset.map { Step(id: $0, title: clock($0), image: "sunset.fill", value: String(localized: "Sunset"), rain: 0) }].compactMap { $0 }
        }.filter { $0.id > max(first.id, Int(weather.at.timeIntervalSince1970)) && $0.id < last.id }
        let all = hours.map { hour in
            Step(id: hour.id, title: hour.id == first.id ? String(localized: "Now") : clock(hour.id, minutes: false), image: Weather.symbol(hour.code, isDay: hour.isLight),
                 value: WeatherText.degrees(hour.id == first.id ? weather.temperature : hour.temperature), rain: hour.rain)
        }
        return (all + sun).sorted { $0.id < $1.id }
    }

    private var hours: some View {
        WeatherCard(title: "Next 24 hours", image: "clock") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 22) {
                    ForEach(steps) { step in
                        VStack(spacing: 6) {
                            Text(step.title).font(.footnote.weight(.semibold))
                            Image(systemName: step.image).symbolRenderingMode(.multicolor).font(.title3).frame(height: 26)
                            Text(step.rain >= 10 ? "\(step.rain)%" : " ").font(.caption.weight(.semibold)).foregroundStyle(WeatherText.water)
                            Text(step.value).font(.body.weight(.semibold))
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    // MARK: Days

    private var days: some View {
        let low = weather.days.map(\.low).min() ?? 0, high = weather.days.map(\.high).max() ?? 1
        return WeatherCard(title: String(localized: "Next \(weather.days.count) days"), image: "calendar") {
            VStack(spacing: 10) {
                ForEach(weather.days) { day in
                    if day.id != weather.days.first?.id { Divider().overlay(.white.opacity(0.3)) }
                    HStack(spacing: 10) {
                        Text(day.id == weather.days.first?.id ? String(localized: "Today") : Calendar.current.shortWeekdaySymbols[day.weekday % 7].capitalized)
                            .font(.body.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7).frame(width: 54, alignment: .leading)
                        VStack(spacing: 0) {
                            Image(systemName: Weather.symbol(day.code)).symbolRenderingMode(.multicolor)
                            if day.rain >= 10 { Text("\(day.rain)%").font(.caption2.weight(.semibold)).foregroundStyle(WeatherText.water) }
                        }
                        .frame(width: 40)
                        Text(WeatherText.degrees(day.low)).foregroundStyle(.white.opacity(0.85)).frame(width: 42, alignment: .trailing)
                        RangeBar(low: day.low, high: day.high, from: low, to: high, now: day.id == weather.days.first?.id ? weather.temperature : nil)
                        Text(WeatherText.degrees(day.high)).fontWeight(.semibold).frame(width: 42, alignment: .leading)
                    }
                    .monospacedDigit()
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(Calendar.current.weekdaySymbols[day.weekday % 7]): \(Weather.title(day.code)), low \(WeatherText.degrees(day.low)), high \(WeatherText.degrees(day.high)), rain \(day.rain)%")
                }
            }
        }
    }

    // MARK: Figures

    @ViewBuilder private var cards: some View {
        let more = weather.details
        if let air = more.air {
            FigureCard(title: "Air quality", image: "aqi.medium", value: "\(air)", note: WeatherLevel.air(air), foot: more.particles.map { "PM2.5: \($0.formatted(.number.precision(.fractionLength(0)))) µg/m³" }) {
                ScaleBar(part: Double(air) / 300, colors: [.green, .yellow, .orange, .red, .purple])
            }
        }
        if let feels = more.feels {
            FigureCard(title: "Feels like", image: "thermometer.medium", value: WeatherText.degrees(feels), foot: WeatherLevel.feels(feels, real: weather.temperature))
        }
        if let humidity = more.humidity {
            FigureCard(title: "Humidity", image: "humidity.fill", value: "\(humidity)%", foot: more.dew.map { String(localized: "The dew point is \(WeatherText.degrees($0)) now.") })
        }
        if let uv = more.uv {
            FigureCard(title: "UV index", image: "sun.max.fill", value: "\(Int(uv.rounded()))", note: WeatherLevel.uv(uv), foot: more.uvMax.map { String(localized: "Up to \(Int($0.rounded())) today.") }) {
                ScaleBar(part: uv / 11, colors: [.green, .yellow, .orange, .red, .purple])
            }
        }
        if let wind = more.wind {
            WeatherCard(title: "Wind", image: "wind") {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(WeatherText.speed(wind)).font(.title2.weight(.semibold))
                        if let from = more.windFrom { Text("From the \(WeatherLevel.windShown(from))").font(.subheadline) }
                        if let gusts = more.gusts { Text("Gusts \(WeatherText.speed(gusts))").font(.footnote) }
                    }
                    Spacer(minLength: 4)
                    if let from = more.windFrom { Compass(from: from) }
                }
            }
        }
        if let past = more.rainPast {
            FigureCard(title: "Rain", image: "drop.fill", value: WeatherText.rain(past), note: "in the last 24 hours",
                       foot: more.rainNext.map { $0 < 0.1 ? String(localized: "None expected in the next 24.") : String(localized: "\(WeatherText.rain($0)) in the next 24.") })
        }
        if let sunrise = more.sunrise, let sunset = more.sunset {
            let isUp = (sunrise..<sunset).contains(Int(weather.at.timeIntervalSince1970))
            FigureCard(title: isUp ? "Sunset" : "Sunrise", image: isUp ? "sunset.fill" : "sunrise.fill", value: clock(isUp ? sunset : nextSunrise ?? sunrise),
                       foot: isUp ? String(localized: "Sunrise: \(clock(sunrise))") : String(localized: "Sunset: \(clock(sunset))"))
        }
        if let visibility = more.visibility {
            FigureCard(title: "Visibility", image: "eye.fill", value: WeatherText.distance(visibility), foot: visibility >= 10_000 ? "The view is clear." : visibility >= 4_000 ? "A little haze." : "Hard to see far.")
        }
        pressure
        let moon = Moon(weather.at)
        FigureCard(title: "Moon", image: "moon.fill", value: moon.title, foot: String(localized: "\(Int((moon.light * 100).rounded()))% lit")) {
            Image(systemName: moon.image).symbolRenderingMode(.hierarchical).font(.title)
        }
        if let altitude = watch?.altitude {
            FigureCard(title: "Altitude", image: "mountain.2.fill", value: WeatherText.height(altitude), foot: String(localized: "Your watch now. The ground is at \(WeatherText.height(weather.elevation))."))
        } else {
            FigureCard(title: "Altitude", image: "mountain.2.fill", value: WeatherText.height(weather.elevation), foot: "Of the ground.")
        }
    }

    @ViewBuilder private var pressure: some View {
        let sea = weather.details.seaLevel
        if let mine = watch?.pressure {
            // The watch says where it goes once it has measured long enough
            let trend = (mine.change ?? weather.details.seaLevelChange).map { PressureTrend(change: $0) }
            FigureCard(title: "Pressure", image: "gauge.medium", value: WeatherText.pressure(mine.hectopascals), note: trend?.rawValue, noteImage: trend?.image,
                       foot: String(localized: "By your watch at \(mine.at.formatted(date: .omitted, time: .shortened)).") + (sea.map { String(localized: " Sea level: \(WeatherText.pressure($0)).") } ?? ""))
        } else if let sea {
            let trend = weather.details.seaLevelChange.map { PressureTrend(change: $0) }
            FigureCard(title: "Pressure", image: "gauge.medium", value: WeatherText.pressure(sea), note: trend?.rawValue, noteImage: trend?.image, foot: "At sea level.")
        }
    }

    private var nextSunrise: Int? {
        let now = Int(weather.at.timeIntervalSince1970)
        return weather.days.compactMap(\.sunrise).first { $0 > now }
    }

    private func clock(_ time: Int, minutes: Bool = true) -> String {
        WeatherText.clock(time, offset: weather.details.utcOffset, minutes: minutes)
    }
}

// MARK: - Pieces

struct SkyBackground: View {
    let sky: WeatherSky

    var body: some View {
        LinearGradient(colors: sky.tones.map { Color(uiColor: UIColor(red: CGFloat($0 >> 16 & 0xFF) / 255, green: CGFloat($0 >> 8 & 0xFF) / 255, blue: CGFloat($0 & 0xFF) / 255, alpha: 1)) },
                       startPoint: .top, endPoint: .bottom)
            .overlay { SkyPainting(sky: sky) }
            .ignoresSafeArea()
    }
}

/// What the weather looks like, in washes. Large shapes only darken, so white text reads on them; light ones are thin or to one side.
private struct SkyPainting: View {
    let sky: WeatherSky

    var body: some View {
        Canvas { context, size in
            var random = SeededGenerator(seed: 41)
            let (width, height) = (size.width, size.height)
            func any(_ low: Double, _ high: Double) -> Double { Double.random(in: low...high, using: &random) }
            func stain(_ seed: UInt64, _ side: Double, _ x: Double, _ y: Double, _ color: Color, _ part: Double) {
                let corner = CGPoint(x: x - side / 2, y: y - side / 2), blot = Blot(seed: seed)
                for layer in blot.layers { context.fill(Blot.path(layer, side: side, at: corner), with: .color(color.opacity(part))) }
                context.stroke(Blot.path(blot.layers[0], side: side, at: corner), with: .color(color.opacity(part * 1.6)), lineWidth: 1.5)
                context.fill(Blot.dots(blot.grain, side: side, at: corner), with: .color(color.opacity(part * 1.5)))
            }
            // The light: in the corner, away from the figures
            let light = CGPoint(x: width * 0.93, y: height * 0.15)
            switch sky {
            case .day, .twilight:
                let color = Color(hex: sky == .day ? Motif.sunlight : 0xFF9E7A)
                stain(9, 104, light.x, light.y, color, 0.24)
                for ray in 0..<18 {
                    let turn = Double(ray) / 18 * 2 * .pi, far = ray.isMultiple(of: 2) ? 86.0 : 70
                    var line = Path()
                    line.move(to: CGPoint(x: light.x + 54 * cos(turn), y: light.y + 54 * sin(turn)))
                    line.addLine(to: CGPoint(x: light.x + far * cos(turn + 0.06), y: light.y + far * sin(turn + 0.06)))
                    context.stroke(line, with: .color(color.opacity(0.5)), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                }
            case .night, .cloudsNight:
                for _ in 0..<(sky == .night ? 90 : 24) {
                    let radius = any(0.4, 1.7), x = any(0, width), y = any(0, height * 0.75)
                    context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: radius * 2, height: radius * 2)), with: .color(.white.opacity(any(0.25, 0.7))))
                }
            case .rain, .storm:
                for _ in 0..<130 {
                    let x = any(0, width), y = any(0, height), long = any(12, 34)
                    var drop = Path()
                    drop.move(to: CGPoint(x: x, y: y))
                    drop.addLine(to: CGPoint(x: x - long * 0.2, y: y + long))
                    context.stroke(drop, with: .color(.white.opacity(any(0.06, 0.2))), style: StrokeStyle(lineWidth: any(0.7, 1.6), lineCap: .round))
                }
                if sky == .storm {
                    var bolt = Path()
                    bolt.move(to: CGPoint(x: width * 0.92, y: height * 0.08))
                    for (x, y) in [(0.86, 0.15), (0.9, 0.155), (0.83, 0.235)] { bolt.addLine(to: CGPoint(x: width * x, y: height * y)) }
                    context.stroke(bolt, with: .color(Color(hex: Motif.sunlight).opacity(0.8)), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                }
            case .snow:
                for _ in 0..<110 {
                    let radius = any(0.8, 3), x = any(0, width), y = any(0, height)
                    context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: radius * 2, height: radius * 2)), with: .color(.white.opacity(any(0.12, 0.4))))
                }
            case .clouds, .fog: break
            }
            // Clouds and far hills, each darker than the sky behind
            if ![.day, .night].contains(sky) {
                let spots: [(Double, Double, Double)] = [(0.05, 0.1, 190), (0.34, 0.05, 150), (0.95, 0.2, 230), (0.02, 0.33, 170)]
                for (index, spot) in spots.enumerated() {
                    stain(UInt64(index) + 60, spot.2, width * spot.0, height * spot.1, .black, 0.022)
                }
            }
            let lines: [(Double, Double, Double)] = [(0.74, 0.05, 0.6), (0.83, 0.05, 2.9), (0.92, 0.04, 4.4)]
            for (index, line) in lines.enumerated() {
                var hill = Path()
                hill.move(to: CGPoint(x: 0, y: height))
                for step in 0...48 {
                    let part: Double = Double(step) / 48
                    let wide: Double = sin(part * 5.2 + line.2) * 0.55
                    let middle: Double = sin(part * 11 + line.2 * 2.3) * 0.3
                    let small: Double = sin(part * 23 + line.2 * 4) * 0.1
                    let rise: Double = wide + middle + small
                    hill.addLine(to: CGPoint(x: width * part, y: height * (line.0 - line.1 * rise)))
                }
                hill.addLine(to: CGPoint(x: width, y: height))
                hill.closeSubpath()
                context.fill(hill, with: .color(.black.opacity(0.1 + 0.03 * Double(index))))
            }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

/// A darker pane over the sky, so white text reads even better on it.
struct WeatherCard<Content: View>: View {
    let title: String
    let image: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(LocalizedStringKey(title), systemImage: image).font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.85)).accessibilityAddTraits(.isHeader)
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.black.opacity(0.2), in: RoundedRectangle(cornerRadius: 18))
    }
}

struct FigureCard<Extra: View>: View {
    let title: String
    let image: String
    let value: String
    var note: String?
    var noteImage: String?
    var foot: String?
    @ViewBuilder var extra: () -> Extra

    var body: some View {
        WeatherCard(title: title, image: image) {
            Text(LocalizedStringKey(value)).font(.title2.weight(.semibold)).minimumScaleFactor(0.7)
            if let note {
                HStack(spacing: 4) {
                    if let noteImage { Image(systemName: noteImage).accessibilityHidden(true) }
                    Text(LocalizedStringKey(note))
                }
                .font(.subheadline.weight(.medium))
            }
            extra()
            if let foot { Text(LocalizedStringKey(foot)).font(.footnote) }
        }
        .accessibilityElement(children: .combine)
    }
}

extension FigureCard where Extra == EmptyView {
    init(title: String, image: String, value: String, note: String? = nil, noteImage: String? = nil, foot: String? = nil) {
        self.init(title: title, image: image, value: value, note: note, noteImage: noteImage, foot: foot) { EmptyView() }
    }
}

/// Where a day falls between the coldest and the hottest of all of them.
private struct RangeBar: View {
    let low: Double, high: Double, from: Double, to: Double
    let now: Double?

    var body: some View {
        GeometryReader { space in
            let width = space.size.width, span = max(to - from, 1)
            let start = (low - from) / span * width
            ZStack(alignment: .leading) {
                Capsule().fill(.black.opacity(0.25))
                Capsule().fill(LinearGradient(colors: [WeatherText.heat(low), WeatherText.heat(high)], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max((high - low) / span * width, 5)).offset(x: start)
                if let now {
                    Circle().fill(.white).frame(width: 7, height: 7).overlay(Circle().stroke(.black.opacity(0.4)))
                        .offset(x: min(max((now - from) / span, 0), 1) * (width - 7))
                }
            }
        }
        .frame(height: 6)
    }
}

private struct ScaleBar: View {
    let part: Double
    let colors: [Color]

    var body: some View {
        GeometryReader { space in
            Capsule().fill(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
                .overlay(alignment: .leading) {
                    Circle().fill(.white).overlay(Circle().stroke(.black.opacity(0.5))).frame(width: 9, height: 9)
                        .offset(x: min(max(part, 0), 1) * (space.size.width - 9))
                }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

/// The arrow points where the wind goes, as on a weather map.
private struct Compass: View {
    let from: Int

    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.4), lineWidth: 1.5)
            Text("N").font(.system(size: 10, weight: .bold)).offset(y: -20)
            Image(systemName: "arrow.up").font(.title3.weight(.bold)).rotationEffect(.degrees(Double(from) + 180))
        }
        .frame(width: 58, height: 58)
        .accessibilityHidden(true)
    }
}

/// Figures as text, in the units of the region.
enum WeatherText {
    static let water = Color(red: 0.62, green: 0.86, blue: 1)
    private static var isUS: Bool { Locale.current.measurementSystem == .us }

    /// Without C or F, like Apple's own.
    static func degrees(_ celsius: Double) -> String {
        Measurement(value: celsius, unit: UnitTemperature.celsius)
            .formatted(.measurement(width: .narrow, usage: .weather, hidesScaleName: true, numberFormatStyle: .number.precision(.fractionLength(0))))
    }

    static func height(_ metres: Double) -> String {
        Measurement(value: metres, unit: UnitLength.meters)
            .formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(0))))
    }

    static func speed(_ kmh: Double) -> String { whole(Measurement(value: kmh, unit: UnitSpeed.kilometersPerHour).converted(to: isUS ? .milesPerHour : .kilometersPerHour)) }
    static func pressure(_ hectopascals: Double) -> String { whole(Measurement(value: hectopascals, unit: UnitPressure.hectopascals)) }

    static func distance(_ metres: Double) -> String {
        let value = Measurement(value: metres, unit: UnitLength.meters).converted(to: isUS ? .miles : .kilometers)
        return value.value < 10 ? text(value, 1) : whole(value)
    }

    static func rain(_ millimetres: Double) -> String {
        let value = Measurement(value: millimetres, unit: UnitLength.millimeters).converted(to: isUS ? .inches : .millimeters)
        return text(value, isUS ? 2 : value.value < 10 && value.value > 0 ? 1 : 0)
    }

    static func clock(_ time: Int, offset: Int, minutes: Bool = true) -> String {
        var style = minutes ? Date.FormatStyle.dateTime.hour().minute() : Date.FormatStyle.dateTime.hour()
        style.timeZone = TimeZone(secondsFromGMT: offset) ?? .current
        return Date(timeIntervalSince1970: TimeInterval(time)).formatted(style)
    }

    static func heat(_ celsius: Double) -> Color {
        switch celsius {
        case ..<5: Color(red: 0.42, green: 0.68, blue: 1)
        case ..<14: Color(red: 0.45, green: 0.85, blue: 0.86)
        case ..<21: Color(red: 0.72, green: 0.86, blue: 0.4)
        case ..<28: Color(red: 1, green: 0.8, blue: 0.3)
        default: Color(red: 1, green: 0.52, blue: 0.27)
        }
    }

    private static func whole<Kind: Dimension>(_ value: Measurement<Kind>) -> String { text(value, 0) }
    private static func text<Kind: Dimension>(_ value: Measurement<Kind>, _ digits: Int) -> String {
        value.formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(digits))))
    }
}

// MARK: - Cities

/// The place of the watch first, then the others. Looking at one does not change the watch.
struct CitiesView: View {
    @ObservedObject var center: WeatherCenter
    @StateObject private var finder = RouteFinder()
    @State private var text = ""

    var body: some View {
        PageList {
            BannerSection(function: .weather)
            if let place = center.place {
                Section("On your watch") { row(place, center.weather) }
            }
            if !center.cities.isEmpty {
                Section("Other cities") {
                    ForEach(center.cities, id: \.self) { city in
                        NavigationLink { CityForecast(center: center, city: city) } label: { row(city, center.elsewhere[city]) }
                    }
                    .onDelete { rows in rows.map { center.cities[$0] }.forEach(center.remove) }
                }
            }
            Section {
                Button { center.followPhone() } label: { Label("Use where I am", systemImage: "location.fill") }
                HStack {
                    TextField("City", text: $text).submitLabel(.search).onSubmit { finder.search(text) }
                    Button("Search", systemImage: "magnifyingglass") { finder.search(text) }.labelStyle(.iconOnly)
                }
                ForEach(finder.results) { found in
                    Button {
                        let city = WeatherPlace(name: found.name, latitude: found.coordinate.latitude, longitude: found.coordinate.longitude, followsPhone: false)
                        if center.place == nil { center.choose(city) } else { center.add(city) }
                        text = ""
                        finder.search("")
                    } label: {
                        VStack(alignment: .leading) {
                            Text(found.name)
                            if let detail = found.detail { Text(detail).font(.caption).foregroundStyle(Color.quiet) }
                        }
                    }
                }
                if let status = center.status ?? finder.status { Text(status).foregroundStyle(Color.quiet) }
            } header: {
                Text(center.place == nil ? "Where?" : "Add")
            } footer: {
                Text("Up to \(WeatherCenter.maxCities) cities. Only a place rounded to about 1 km is sent to Open-Meteo to read its forecast.")
            }
        }
        .navigationTitle("Cities")
        .onAppear { center.refreshCities() }
    }

    private func row(_ place: WeatherPlace, _ weather: Weather?) -> some View {
        HStack {
            Label(place.name, systemImage: place.followsPhone ? "location.fill" : "mappin.circle.fill")
            Spacer()
            if let weather {
                Image(systemName: weather.now.symbol).foregroundStyle(Color.quiet).accessibilityLabel(Weather.title(weather.code))
                Text(WeatherText.degrees(weather.temperature)).font(.title3.weight(.semibold)).monospacedDigit()
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct CityForecast: View {
    @ObservedObject var center: WeatherCenter
    let city: WeatherPlace

    var body: some View {
        if let weather = center.elsewhere[city] {
            ForecastPage(weather: weather) {} bottom: {
                Button("Show this city on the watch") {
                    let before = center.place
                    center.choose(city)
                    center.remove(city)
                    if let before, !before.followsPhone { center.add(before) }
                }
                .buttonStyle(.bordered).tint(.white)
            }
        } else if center.place == city {
            Text("\(city.name) is now on your watch.").foregroundStyle(Color.quiet)
        } else {
            ProgressView().onAppear { center.refreshCities() }
        }
    }
}
