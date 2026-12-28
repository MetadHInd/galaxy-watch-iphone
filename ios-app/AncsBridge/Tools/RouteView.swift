import Combine
import MapKit
import SwiftUI
import UniformTypeIdentifiers

/// Reads a search the way a person means it. Pure.
enum PlaceQuery {
    static func plain(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
    }

    /// "burger king en bogotá" may end with a city: every way to split it, the longest city first.
    static func cities(in text: String) -> [(city: String, rest: String)] {
        let words = plain(text).split(separator: " ").map(String.init)
        guard words.count > 1 else { return [] }
        return (1...min(3, words.count - 1)).reversed().compactMap { count in
            var rest = Array(words.dropLast(count))
            while let last = rest.last, ["en", "de", "in", "at"].contains(last) { rest.removeLast() }
            guard !rest.isEmpty else { return nil }
            return (words.suffix(count).joined(separator: " "), rest.joined(separator: " "))
        }
    }

    /// Every word of the search is in the name or the address.
    static func matches(_ text: String, name: String, detail: String?) -> Bool {
        let found = Set(plain(name + " " + (detail ?? "")).split(separator: " "))
        return plain(text).split(separator: " ").allSatisfy(found.contains)
    }
}

/// Finds the destination of a typed search or a Google Maps link, near the iPhone first.
@MainActor
final class RouteFinder: NSObject, ObservableObject, @MainActor CLLocationManagerDelegate, @MainActor MKLocalSearchCompleterDelegate {
    struct Result: Identifiable, Equatable {
        let id = UUID()
        let name: String
        let detail: String?
        let coordinate: CLLocationCoordinate2D
        var metres: Double?
        static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    }

    @Published private(set) var results: [Result] = []
    @Published var chosen: Result?
    @Published var mode = RouteMode.drive
    @Published private(set) var status: String?
    @Published private(set) var here: CLLocation?
    /// Where the way is drawn from. It only changes after a real move, not with each location.
    @Published private(set) var start: CLLocation?
    @Published private(set) var locationOff = false
    struct Suggestion: Hashable {
        let title: String
        let subtitle: String
        /// Nil when it is Google's.
        var apple: MKLocalSearchCompletion?
    }
    @Published private(set) var suggestions: [Suggestion] = []
    private var task: Task<Void, Never>?
    private var typing: Task<Void, Never>?
    private var locating = false
    private lazy var manager = CLLocationManager()
    private lazy var completer = MKLocalSearchCompleter()
    /// A city and its surroundings.
    private static let around: CLLocationDistance = 60_000

    // MARK: Where the iPhone is

    /// Live while the map is open.
    func locate() {
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        manager.startUpdatingLocation()
        locating = true
    }

    func stopLocating() {
        manager.stopUpdatingLocation()
        locating = false
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last, last.isNow() else { return }
        if here == nil { completer.region = Self.region(last.coordinate) }
        here = last
        if Self.isAnotherStart(last, after: start) { start = last }
    }

    /// Another place, or the same one known much better.
    nonisolated static func isAnotherStart(_ here: CLLocation, after start: CLLocation?) -> Bool {
        guard let start else { return true }
        return here.distance(from: start) > 300 || start.horizontalAccuracy > 100 && here.horizontalAccuracy < 50
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        locationOff = [.denied, .restricted].contains(manager.authorizationStatus)
        if manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways { manager.startUpdatingLocation() }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}

    private static func region(_ center: CLLocationCoordinate2D) -> MKCoordinateRegion {
        MKCoordinateRegion(center: center, latitudinalMeters: around, longitudinalMeters: around)
    }

    // MARK: Suggestions while typing

    func suggest(_ text: String) {
        typing?.cancel()
        guard text.count > 1, RouteLink.link(in: text) == nil else { suggestions = []; return }
        guard GooglePlaces.key != nil else { return suggestApple(text) }
        // After a pause: each question to Google counts
        typing = Task {
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            let hints = await GooglePlaces.hints(text, near: here?.coordinate)
            guard !Task.isCancelled else { return }
            if let hints { suggestions = hints.prefix(5).map { .init(title: $0.title, subtitle: $0.subtitle) } } else { suggestApple(text) }
        }
    }

    private func suggestApple(_ text: String) {
        completer.delegate = self
        completer.resultTypes = [.pointOfInterest, .address, .query]
        if let here { completer.region = Self.region(here.coordinate) }
        completer.queryFragment = text
    }

    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        suggestions = completer.results.prefix(5).map { .init(title: $0.title, subtitle: $0.subtitle, apple: $0) }
    }
    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) { suggestions = [] }

    func pick(_ suggestion: Suggestion) {
        guard let completion = suggestion.apple else { return search([suggestion.title, suggestion.subtitle].filter { !$0.isEmpty }.joined(separator: ", ")) }
        run { [weak self] in
            let found = try await MKLocalSearch(request: .init(completion: completion)).start().mapItems
            try Task.checkCancellation()
            self?.show(found, for: suggestion.title)
        }
    }

    // MARK: Search

    /// `kind`: any restaurant, not one with that name.
    func search(_ text: String, kind: Bool = false) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { clear(); return }
        run { [weak self] in
            if let link = RouteLink.link(in: text) { try await self?.open(link) } else { try await self?.lookUp(text, kind: kind) }
        }
    }

    /// A place tapped on the map itself.
    func choose(name: String, at place: CLLocationCoordinate2D) {
        chosen = Result(name: name, detail: nil, coordinate: place, metres: here?.distance(from: CLLocation(latitude: place.latitude, longitude: place.longitude)))
    }

    func clear() {
        task?.cancel()
        typing?.cancel()
        results = []
        chosen = nil
        status = nil
        suggestions = []
    }

    private func run(_ work: @escaping () async throws -> Void) {
        clear()
        status = "Looking…"
        task = Task {
            do {
                try await work()
            } catch is CancellationError {
            } catch {
                if !Task.isCancelled { status = "Nothing found. Check the internet connection or try another name." }
            }
        }
    }

    private func open(_ url: URL) async throws {
        var url = url
        if RouteLink.isShort(url) {
            var request = URLRequest(url: url, timeoutInterval: 15)
            request.httpMethod = "HEAD"
            let session = URLSession(configuration: .ephemeral)
            defer { session.finishTasksAndInvalidate() }
            url = try await session.data(for: request).1.url ?? url
        }
        try Task.checkCancellation()
        guard let link = RouteLink(url) else {
            status = "This link does not say where to go. Search for the place instead."
            return
        }
        if let found = link.mode { mode = found }
        switch link.place {
        case .point(let latitude, let longitude):
            status = nil
            chosen = Result(name: "Google Maps destination", detail: nil,
                            coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude))
        case .search(let name):
            try await lookUp(name)
        }
    }

    /// Near the iPhone first. A city in the text wins over that: "burger king bogotá" means Bogotá from anywhere.
    private func lookUp(_ text: String, kind: Bool = false) async throws {
        // Without knowing where the iPhone is, the answer would be from any city
        for _ in 0..<25 where locating && here == nil && !locationOff { try await Task.sleep(for: .milliseconds(200)) }
        if let found = await GooglePlaces.search(text, near: here?.coordinate) {
            try Task.checkCancellation()
            show(found.map { Result(name: $0.name, detail: $0.detail, coordinate: .init(latitude: $0.latitude, longitude: $0.longitude)) }, for: kind ? "" : text)
            return
        }
        try Task.checkCancellation()
        var near: [MKMapItem] = []
        if let here {
            near = await items(text, in: Self.region(here.coordinate))
            try Task.checkCancellation()
            let exact = near.filter { PlaceQuery.matches(text, name: $0.name ?? "", detail: $0.address?.fullAddress) }
            if !exact.isEmpty { show(exact, for: text); return }
        }
        for (city, rest) in PlaceQuery.cities(in: text) {
            guard let center = await center(of: city) else { continue }
            try Task.checkCancellation()
            var found = await items(rest, in: Self.region(center))
            if found.isEmpty { found = await items(text, in: Self.region(center)) }
            try Task.checkCancellation()
            if !found.isEmpty { show(found, for: text); return }
        }
        if near.isEmpty { near = await items(text, in: nil) }
        try Task.checkCancellation()
        show(near, for: text)
    }

    /// Only inside `region` when there is one.
    private func items(_ text: String, in region: MKCoordinateRegion?) async -> [MKMapItem] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        if let region {
            request.region = region
            request.regionPriority = .required
        }
        return (try? await MKLocalSearch(request: request).start().mapItems) ?? []
    }

    private func center(of city: String) async -> CLLocationCoordinate2D? {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = city
        request.resultTypes = .address
        if let here { request.region = Self.region(here.coordinate) }
        let found = try? await MKLocalSearch(request: request).start().mapItems
        return found?.first { item in
            [item.name, item.addressRepresentations?.cityName].compactMap { $0 }.contains { PlaceQuery.plain($0) == city }
        }?.location.coordinate
    }

    private func show(_ items: [MKMapItem], for text: String) {
        show(items.map { Result(name: $0.name ?? text, detail: $0.address?.shortAddress ?? $0.address?.fullAddress, coordinate: $0.location.coordinate) }, for: text)
    }

    /// The best match first. When it is around here: those with the name that was asked for, and the nearest first.
    nonisolated static func sorted(_ found: [Result], for text: String) -> [Result] {
        guard let first = found.first?.metres, first < 60_000 else { return found }
        func rank(_ place: Result) -> (Int, Double) { (PlaceQuery.matches(text, name: place.name, detail: place.detail) ? 0 : 1, place.metres ?? .infinity) }
        return found.sorted { rank($0) < rank($1) }
    }

    private func show(_ found: [Result], for text: String) {
        results = Self.sorted(found.prefix(25).map { place in
            var place = place
            place.metres = here?.distance(from: CLLocation(latitude: place.coordinate.latitude, longitude: place.coordinate.longitude))
            return place
        }, for: text)
        status = results.isEmpty ? "Nothing found." : nil
        if results.count == 1 { chosen = results.first }
    }
}

/// What the route screen starts with: typed or pasted text, or nothing.
struct RouteRequest: Identifiable {
    let id = UUID()
    var text: String?
}

/// Why a route cannot go to the watch yet. Nil when it can.
enum RouteBlocker: Equatable {
    case noWatch, disconnected

    static func current(trusted: Bool, canSend: Bool) -> RouteBlocker? {
        canSend ? nil : trusted ? .disconnected : .noWatch
    }

    var message: String {
        switch self {
        case .noWatch: "Pair your watch and confirm its code first."
        case .disconnected: "The watch is not connected. Open WearBridge on it and tap Connect."
        }
    }
}

extension RouteMode {
    var title: String {
        switch self {
        case .drive: "Drive"
        case .walk: "Walk"
        case .bicycle: "Bike"
        }
    }

    var image: String {
        switch self {
        case .drive: "car.fill"
        case .walk: "figure.walk"
        case .bicycle: "bicycle"
        }
    }
}

extension OpenURLAction {
    /// The app, or the web page without it.
    func googleMaps() {
        callAsFunction(URL(string: "comgooglemaps://")!) { opened in
            if !opened { callAsFunction(URL(string: "https://maps.google.com")!) }
        }
    }
}

/// The system's paste button: the clipboard is read only when it is tapped.
struct RoutePasteButton: View {
    let use: (String) -> Void

    var body: some View {
        PasteButton(supportedContentTypes: [.url, .plainText]) { providers in
            guard let item = providers.first else { return }
            if item.canLoadObject(ofClass: URL.self) {
                _ = item.loadObject(ofClass: URL.self) { url, _ in deliver(url?.absoluteString) }
            } else {
                _ = item.loadObject(ofClass: String.self) { text, _ in deliver(text) }
            }
        }
        .buttonBorderShape(.capsule)
    }

    private func deliver(_ text: String?) {
        guard let text, !text.isEmpty else { return }
        Task { @MainActor in use(text) }
    }
}

/// Knows if a link was copied, never which one: iOS answers that without reading the clipboard.
struct CopiedLinkCheck: ViewModifier {
    @Binding var copied: Bool
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content.task(id: phase) {
            guard phase == .active else { return }
            let found = try? await UIPasteboard.general.detectedPatterns(for: [\UIPasteboard.DetectedValues.probableWebURL])
            copied = found?.contains(\UIPasteboard.DetectedValues.probableWebURL) == true
        }
    }
}

/// On the home: type a place, or bring a route from Google Maps.
struct WhereToCard: View {
    let open: (RouteRequest) -> Void
    @State private var text = ""
    @State private var copied = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Where to?", systemImage: "map.fill").font(.title3.bold()).accessibilityAddTraits(.isHeader)
            Text("See the map, choose a place and follow the turns on your watch.").font(.subheadline)
            RouteSearchField(text: $text) {
                open(RouteRequest(text: text))
                text = ""
            }
            Button { open(RouteRequest()) } label: {
                Label("Open the map", systemImage: "location.fill").font(.headline).foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.borderedProminent).tint(Color.action).controlSize(.large)
            if copied {
                Label("You copied a link. If it is your route, tap Paste.", systemImage: "arrow.down.circle.fill")
                    .font(.subheadline.weight(.semibold))
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { mapsButton; Spacer(minLength: 0); paste }
                VStack(alignment: .leading, spacing: 12) { mapsButton; paste }
            }
        }
        .foregroundStyle(Color.onTint)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Hue.blue.fill, in: RoundedRectangle(cornerRadius: 20))
        .modifier(CopiedLinkCheck(copied: $copied))
    }

    private var mapsButton: some View {
        Button { openURL.googleMaps() } label: {
            Label("Open Google Maps", systemImage: "arrow.up.forward.app").font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14).frame(minHeight: 44)
                .background(Color.card.opacity(0.35), in: Capsule())
                .overlay(Capsule().stroke(Color.onTint.opacity(0.5)))
        }
        .buttonStyle(.plain)
    }

    private var paste: some View {
        RoutePasteButton { open(RouteRequest(text: $0)) }
            .tint(copied ? Color.confirm : Color.action)
            .controlSize(.large)
    }
}

private struct RouteSearchField: View {
    @Binding var text: String
    let search: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(Color.quiet).accessibilityHidden(true)
            TextField("Place or address", text: $text)
                .foregroundStyle(Color.primary)
                .submitLabel(.search)
                .onSubmit { if !empty { search() } }
            if !empty {
                Button(action: search) { Image(systemName: "arrow.right.circle.fill").font(.title2) }
                    .foregroundStyle(Hue.blue.accent)
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityLabel("Search")
            }
        }
        .padding(.leading, 14).padding(.trailing, empty ? 14 : 2)
        .frame(minHeight: 48)
        .background(Color.card, in: RoundedRectangle(cornerRadius: 14))
    }

    private var empty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

/// A map to pick a destination on and send it to Google Maps on the watch.
struct RouteView: View {
    @ObservedObject var tools: CompanionTools
    @ObservedObject private var navigator: Navigator
    private let initialText: String?
    @StateObject private var finder = RouteFinder()
    @State private var text = ""
    @State private var started = false
    @State private var copied = false
    @State private var camera = MapCameraPosition.userLocation(fallback: .automatic)
    @State private var look = MapLook(.me)
    @State private var satellite = false
    @State private var path: MKRoute?
    /// A pin of the search, or any place Apple draws on the map.
    @State private var picked: MapSelection<UUID>?
    @FocusState private var typing: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    init(tools: CompanionTools, initialText: String? = nil) {
        self.tools = tools
        self.initialText = initialText
        navigator = tools.navigator
    }

    private static let nearby = [("Food", "fork.knife", "restaurant"), ("Coffee", "cup.and.saucer.fill", "cafe"), ("Gas", "fuelpump.fill", "gas station"),
                                 ("Pharmacy", "cross.fill", "pharmacy"), ("ATM", "banknote.fill", "atm"), ("Market", "cart.fill", "supermarket")]

    var body: some View {
        map
            .safeAreaInset(edge: .top, spacing: 0) { if navigator.trip == nil { top } else { closeButton.padding(12).frame(maxWidth: .infinity, alignment: .trailing) } }
            .safeAreaInset(edge: .bottom, spacing: 0) { if let trip = navigator.trip { guidance(trip) } else { bottom } }
            .modifier(CopiedLinkCheck(copied: $copied))
            .onAppear {
                if navigator.trip == nil { finder.locate() }
                guard !started else { return }
                started = true
                tools.clearRouteStatus()
                if let initialText { find(initialText) }
            }
            .onDisappear { finder.stopLocating() }
            .onChange(of: text) { if typing { finder.suggest(text) } }
            .onChange(of: picked) { choosePicked() }
            .onChange(of: navigator.trip == nil) { if navigator.trip == nil { finder.locate() } else { finder.stopLocating() } }
            .onChange(of: finder.results.map(\.id)) { if finder.results.count > 1 { aim(.results) } }
            .onChange(of: finder.chosen?.id) {
                tools.clearRouteStatus()
                picked = finder.chosen.map { MapSelection($0.id) }
            }
            .task(id: Trip(to: finder.chosen?.id, mode: finder.mode, from: finder.start?.timestamp)) { await draw() }
    }

    // MARK: Map

    @ViewBuilder private var map: some View {
        if GoogleMap.isReady {
            GoogleMap(results: finder.results, chosen: finder.chosen, line: (navigator.path ?? path?.polyline)?.coordinates ?? [],
                      here: (navigator.trip == nil ? finder.here : navigator.here)?.coordinate, heading: navigator.guide?.heading ?? 0,
                      satellite: satellite, look: look) { place in
                if navigator.trip == nil { finder.chosen = place }
            } pickPlace: { name, place in
                if navigator.trip == nil { finder.choose(name: name, at: place) }
            }
            .ignoresSafeArea()
        } else {
            appleMap
        }
    }

    private func aim(_ aim: MapLook.Aim, _ position: MapCameraPosition = .automatic) {
        look = MapLook(aim)
        withAnimation { camera = position }
    }

    private var appleMap: some View {
        Map(position: $camera, selection: $picked) {
            UserAnnotation()
            ForEach(finder.results) { Marker($0.name, coordinate: $0.coordinate).tag(MapSelection($0.id)) }
            if let chosen = finder.chosen, !finder.results.contains(chosen) {
                Marker(chosen.name, coordinate: chosen.coordinate).tag(MapSelection(chosen.id))
            }
            if let line = navigator.path ?? path?.polyline { MapPolyline(line).stroke(.blue, style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round)) }
        }
        .mapStyle(satellite ? .hybrid(elevation: .realistic) : .standard(elevation: .realistic, showsTraffic: true))
        .mapControls {
            MapUserLocationButton()
            MapCompass()
            MapScaleView()
        }
    }

    private func choosePicked() {
        guard navigator.trip == nil, let picked else { return }
        if let feature = picked.feature {
            finder.choose(name: feature.title ?? "This place", at: feature.coordinate)
        } else if let found = finder.results.first(where: { $0.id == picked.value }) {
            finder.chosen = found
        }
    }

    private struct Trip: Equatable {
        let to: UUID?
        let mode: RouteMode
        let from: Date?
    }

    /// The way there, for the time and the line. Google Maps on the watch chooses its own.
    private func draw() async {
        guard navigator.trip == nil else { aim(.follow, .userLocation(followsHeading: true, fallback: .automatic)); return }
        path = nil
        guard let chosen = finder.chosen else { return }
        let place = MKCoordinateRegion(center: chosen.coordinate, latitudinalMeters: 1500, longitudinalMeters: 1500)
        guard let here = finder.here else { aim(.place, .region(place)); return }
        let found = try? await Navigator.route(from: here, to: chosen.coordinate, mode: finder.mode)
        guard !Task.isCancelled else { return }
        path = found
        if let box = found?.polyline.boundingMapRect {
            aim(.way, .rect(box.insetBy(dx: -box.width * 0.2 - 500, dy: -box.height * 0.2 - 500)))
        } else {
            aim(.place, .region(place))
        }
    }

    // MARK: Search

    private var top: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Color.quiet).accessibilityHidden(true)
                    TextField("Search near you, or add a city", text: $text)
                        .focused($typing).submitLabel(.search).autocorrectionDisabled()
                        .onSubmit { find(text) }
                    if !text.isEmpty {
                        Button("Clear", systemImage: "xmark.circle.fill") { text = ""; finder.clear(); typing = true }
                            .labelStyle(.iconOnly).foregroundStyle(Color.quiet).frame(minWidth: 44, minHeight: 44)
                    }
                }
                .padding(.leading, 14).frame(minHeight: 50)
                .background(Color.card, in: Capsule())
                closeButton
            }
            if typing, !finder.suggestions.isEmpty { suggestions } else if finder.chosen == nil, finder.results.isEmpty { chips }
        }
        .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    private var closeButton: some View {
        Button("Close", systemImage: "xmark") { dismiss() }
            .labelStyle(.iconOnly).font(.headline).foregroundStyle(Color.primary)
            .frame(width: 50, height: 50).background(Color.card, in: Circle())
    }

    private var suggestions: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(finder.suggestions, id: \.self) { suggestion in
                Button {
                    typing = false
                    text = suggestion.title
                    finder.pick(suggestion)
                } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(suggestion.title).foregroundStyle(Color.primary).lineLimit(1)
                        if !suggestion.subtitle.isEmpty { Text(suggestion.subtitle).font(.footnote).foregroundStyle(Color.quiet).lineLimit(1) }
                    }
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 6)
        .background(Color.card, in: RoundedRectangle(cornerRadius: 22))
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Self.nearby, id: \.0) { name, image, query in
                    Button { text = name; finder.search(query, kind: true) } label: {
                        Label(name, systemImage: image).font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary)
                            .padding(.horizontal, 14).frame(minHeight: 44).background(Color.card, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .scrollClipDisabled()
    }

    private func find(_ new: String) {
        typing = false
        text = new
        finder.search(new)
    }

    // MARK: Below the map

    private var bottom: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let chosen = finder.chosen {
                destination(chosen)
            } else if finder.results.count > 1 {
                Text("Tap a pin on the map, or choose here. Nearest first.").font(.subheadline.weight(.semibold))
                ScrollView { VStack(spacing: 0) { ForEach(finder.results) { row($0) } } }.frame(height: 230)
            } else {
                if let status = finder.status { Text(status) }
                if finder.status == nil { Text("Search, or tap any place on the map to go there.").font(.subheadline.weight(.semibold)) }
                if finder.locationOff {
                    Link("Turn on location to search near you", destination: URL(string: UIApplication.openSettingsURLString)!)
                }
                google
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.card, in: UnevenRoundedRectangle(topLeadingRadius: 26, topTrailingRadius: 26))
        .background(alignment: .bottom) { Color.card.frame(height: 40).offset(y: 40) }
        .overlay(alignment: .topTrailing) {
            Button("Satellite", systemImage: satellite ? "map" : "globe.americas.fill") { satellite.toggle() }
                .labelStyle(.iconOnly).font(.title3).foregroundStyle(Color.primary)
                .frame(width: 46, height: 46).background(Color.card, in: Circle())
                .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
                .offset(x: -12, y: -56)
        }
    }

    private var google: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(copied ? "You copied a link. If it is your route, tap Paste." : "Or in Google Maps: tap Share, Copy link, and paste it here.")
                .font(.subheadline).foregroundStyle(Color.quiet)
            HStack(spacing: 12) {
                Button { openURL.googleMaps() } label: { Label("Google Maps", systemImage: "arrow.up.forward.app").frame(minHeight: 32) }
                    .buttonStyle(.bordered)
                RoutePasteButton(use: find).controlSize(.large).tint(copied ? Color.confirm : Color.action)
            }
        }
    }

    private func row(_ result: RouteFinder.Result) -> some View {
        Button { finder.chosen = result } label: {
            HStack(spacing: 12) {
                Image(systemName: "mappin.circle.fill").font(.title2).foregroundStyle(Hue.coral.accent).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(result.name).foregroundStyle(Color.primary)
                    if let detail = result.detail { Text(detail).font(.footnote).foregroundStyle(Color.quiet).lineLimit(1) }
                }
                Spacer(minLength: 0)
                if let metres = result.metres { Text(Self.distance(metres)).font(.subheadline.weight(.semibold)).foregroundStyle(Color.quiet) }
            }
            .frame(minHeight: 54).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func destination(_ chosen: RouteFinder.Result) -> some View {
        let blocker = RouteBlocker.current(trusted: tools.trustedPeer != nil, canSend: tools.canSendRoute)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Go here?").font(.subheadline.weight(.semibold)).foregroundStyle(Hue.blue.accent)
                    Text(chosen.name).font(.title3.bold()).lineLimit(2)
                    if let detail = chosen.detail { Text(detail).font(.subheadline).foregroundStyle(Color.quiet).lineLimit(2) }
                }
                Spacer(minLength: 8)
                Button("No, go back", systemImage: "xmark") {
                    finder.chosen = nil
                    if finder.results.count > 1 { aim(.results) } else { aim(.me, .userLocation(fallback: .automatic)) }
                }
                .labelStyle(.iconOnly).font(.headline).foregroundStyle(Color.primary)
                .frame(width: 44, height: 44).background(Color.page, in: Circle())
            }
            if let path {
                Label("\(Self.time(path.expectedTravelTime)), \(Self.distance(path.distance))", systemImage: finder.mode.image).font(.headline)
            }
            HStack(spacing: 10) { ForEach([RouteMode.drive, .walk, .bicycle]) { modeButton($0) } }
            if let note = tools.routeStatus ?? blocker?.message { Text(note).font(.subheadline.weight(.semibold)) }
            Button {
                guard let path, let here = finder.here else { return }
                navigator.start(.init(name: chosen.name, place: chosen.coordinate, mode: finder.mode), route: path, from: here)
                aim(.follow, .userLocation(followsHeading: true, fallback: .automatic))
            } label: {
                Label(blocker == nil ? "Yes, guide me on the watch too" : "Yes, guide me", systemImage: "location.north.fill")
                    .font(.headline).frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.borderedProminent).tint(Color.action).controlSize(.large).disabled(path == nil || finder.here == nil)
            if finder.here == nil { Text(finder.locationOff ? "Turn on location for WearBridge to be guided." : "Finding where you are…").font(.footnote).foregroundStyle(Color.quiet) }
            Menu {
                Button("On the iPhone", systemImage: "iphone") {
                    openURL(RouteLink.navigation(mode: finder.mode, latitude: chosen.coordinate.latitude, longitude: chosen.coordinate.longitude))
                }
                Button("On the watch, with its own GPS", systemImage: "applewatch") { tools.sendRoute(mode: finder.mode, to: chosen.coordinate) }
                    .disabled(blocker != nil)
            } label: {
                Label("Open in Google Maps", systemImage: "arrow.up.forward.app").frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.bordered).controlSize(.large)
        }
    }

    /// While moving: the next turn in large, as on the watch.
    private func guidance(_ trip: Navigator.Trip) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let guide = navigator.guide {
                HStack(spacing: 16) {
                    Image(systemName: guide.turn.image).font(.system(size: 44, weight: .bold)).foregroundStyle(Hue.blue.accent).frame(width: 60)
                    VStack(alignment: .leading, spacing: 2) {
                        if !guide.arrived { Text(Self.distance(guide.toTurn)).font(.title.bold()).monospacedDigit() }
                        Text(guide.rerouting ? "Finding another way…" : guide.text).font(.headline).lineLimit(3)
                    }
                }
                .accessibilityElement(children: .combine)
                if !guide.arrived {
                    Text("\(Self.time(guide.seconds)), \(Self.distance(guide.left)) to \(trip.name)").foregroundStyle(Color.quiet).lineLimit(2)
                }
            }
            Button(role: .destructive) {
                navigator.stop()
                aim(.me)
            } label: { Text(navigator.guide?.arrived == true ? "Done" : "End").font(.headline).frame(maxWidth: .infinity, minHeight: 32) }
                .buttonStyle(.bordered).controlSize(.large)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(Color.card, in: UnevenRoundedRectangle(topLeadingRadius: 26, topTrailingRadius: 26))
        .background(alignment: .bottom) { Color.card.frame(height: 40).offset(y: 40) }
    }

    private func modeButton(_ mode: RouteMode) -> some View {
        let on = finder.mode == mode
        return Button { finder.mode = mode } label: {
            Label(mode.title, systemImage: mode.image).font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 46)
                .foregroundStyle(on ? Color.white : .primary)
                .background(on ? Color.action : Color.page, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    static func distance(_ metres: Double) -> String {
        Measurement(value: metres, unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .road))
    }

    static func time(_ seconds: TimeInterval) -> String {
        Duration.seconds(max(60, seconds)).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}
