import SwiftUI

/// The forecast of where one is, with what the watch measures: the same figures the watch shows.
struct WeatherView: View {
    @ObservedObject var tools: CompanionTools
    @ObservedObject private var center: WeatherCenter

    init(tools: CompanionTools) {
        self.tools = tools
        center = tools.forecast
    }

    var body: some View {
        content
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if center.weather != nil { NavigationLink { CitiesView(center: center) } label: { Label("Cities", systemImage: "list.bullet") } }
            }
            .onAppear { center.catchUp(); tools.askPressure() }
    }

    @ViewBuilder private var content: some View {
        if let weather = center.weather {
            ForecastPage(weather: weather, watch: WatchAir(pressure: tools.watchPressure, altitude: tools.watchAltitude)) {
                if let status = center.status { Text(status).font(.subheadline) }
            } bottom: {
                VStack(spacing: 6) {
                    Link("Forecast by Open-Meteo.com", destination: URL(string: "https://open-meteo.com")!).underline()
                    Text("Only a place rounded to about 1 km is sent to read the forecast. The watch asks this iPhone for it.").multilineTextAlignment(.center)
                }
                .font(.footnote)
            }
            .refreshable { await withCheckedContinuation { done in center.refresh(force: true) { _ in done.resume() } } }
        } else if center.loading {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.page)
        } else {
            CitiesView(center: center).navigationTitle("Weather")
        }
    }
}

/// Turns the calendar on the watch on and off.
struct AgendaView: View {
    @ObservedObject var tools: CompanionTools

    var body: some View {
        PageList {
            BannerSection(function: .calendar)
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
