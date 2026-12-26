import SwiftUI

/// The forecast and the altitude: the same figures the watch shows.
struct WeatherView: View {
    @ObservedObject var tools: CompanionTools
    @ObservedObject private var center: WeatherCenter
    @StateObject private var finder = RouteFinder()
    @State private var text = ""

    init(tools: CompanionTools) {
        self.tools = tools
        center = tools.forecast
    }

    var body: some View {
        PageList {
            if let weather = center.weather {
                Section { now(weather) }
                Section("Altitude") { altitude(weather) }
                Section("Next hours") { hours(weather) }
                Section("Next days") { ForEach(weather.days) { day($0) } }
            }
            Section(center.place == nil ? "Where?" : "Change the place") {
                Button { center.followPhone() } label: { Label("Use where I am", systemImage: "location.fill") }
                HStack {
                    TextField("City", text: $text).submitLabel(.search).onSubmit { finder.search(text) }
                    Button("Search", systemImage: "magnifyingglass") { finder.search(text) }.labelStyle(.iconOnly)
                }
                ForEach(finder.results) { found in
                    Button {
                        center.choose(WeatherPlace(name: found.name, latitude: found.coordinate.latitude,
                                                   longitude: found.coordinate.longitude, followsPhone: false))
                        text = ""
                        finder.search("")
                    } label: {
                        VStack(alignment: .leading) {
                            Text(found.name)
                            if let detail = found.detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
                if let status = center.status ?? finder.status { Text(status).foregroundStyle(.secondary) }
            }
            Section {
                Link("Forecast by Open-Meteo.com", destination: URL(string: "https://open-meteo.com")!)
            } footer: {
                Text("Only a place rounded to about 1 km is sent to read the forecast. The watch asks this iPhone for it.")
            }
        }
        .navigationTitle(center.place?.name ?? "Weather")
        .refreshable { await withCheckedContinuation { done in center.refresh(force: true) { _ in done.resume() } } }
        .onAppear { center.catchUp() }
        .overlay { if center.loading, center.weather == nil { ProgressView() } }
    }

    private func now(_ weather: Weather) -> some View {
        HStack(spacing: 18) {
            Image(systemName: weather.now.symbol).symbolRenderingMode(.multicolor).font(.system(size: 54))
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.degrees(weather.temperature)).font(.system(size: 52, weight: .semibold, design: .rounded))
                Text(Weather.title(weather.code)).font(.headline)
                if let today = weather.days.first {
                    Text("High \(Self.degrees(today.high)), low \(Self.degrees(today.low))").foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func altitude(_ weather: Weather) -> some View {
        if let measured = tools.watchAltitude {
            LabeledContent { Text(Self.height(measured)).font(.title3.bold()) } label: {
                Label("Your watch now", systemImage: "mountain.2.fill")
            }
        }
        LabeledContent { Text(Self.height(weather.elevation)) } label: { Label(weather.place, systemImage: "mappin.and.ellipse") }
    }

    private func hours(_ weather: Weather) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 18) {
                ForEach(weather.hours) { hour in
                    VStack(spacing: 6) {
                        Text("\(hour.hour):00").font(.caption).foregroundStyle(.secondary)
                        Image(systemName: Weather.symbol(hour.code, isDay: (6..<18).contains(hour.hour)))
                            .symbolRenderingMode(.multicolor).font(.title3).frame(height: 26)
                        Text(Self.degrees(hour.temperature)).font(.headline)
                        Text("\(hour.rain)%").font(.caption).foregroundStyle(.blue)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func day(_ day: Weather.Day) -> some View {
        HStack {
            Text(Calendar.current.weekdaySymbols[day.weekday % 7].capitalized)
            Spacer()
            Text("\(day.rain)%").font(.subheadline).foregroundStyle(.blue)
            Image(systemName: Weather.symbol(day.code)).symbolRenderingMode(.multicolor).frame(width: 34)
            Text("\(Self.degrees(day.low))  \(Self.degrees(day.high))").monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    static func degrees(_ celsius: Double) -> String {
        Measurement(value: celsius, unit: UnitTemperature.celsius)
            .formatted(.measurement(width: .narrow, usage: .weather, numberFormatStyle: .number.precision(.fractionLength(0))))
    }

    static func height(_ metres: Double) -> String {
        Measurement(value: metres, unit: UnitLength.meters)
            .formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(0))))
    }
}

/// Turns the calendar on the watch on and off.
struct AgendaView: View {
    @ObservedObject var tools: CompanionTools

    var body: some View {
        PageList {
            Section {
                Toggle(isOn: Binding(get: { tools.shareAgenda }, set: { tools.setShareAgenda($0) })) {
                    Label("Show my calendar on the watch", systemImage: "calendar")
                }
                if let status = tools.agendaStatus { Text(status).foregroundStyle(.secondary) }
            } footer: {
                Text("The next \(Agenda.days) days: events and dated reminders. The watch asks for them when you open Calendar on it and does not save them. Confirm the watch code first.")
            }
        }
        .navigationTitle("Calendar")
    }
}
