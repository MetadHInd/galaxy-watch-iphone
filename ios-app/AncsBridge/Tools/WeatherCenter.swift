import CoreLocation
import MapKit

/// Keeps the forecast of one place fresh, for the screens and for the watch. Main queue only.
final class WeatherCenter: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var weather: Weather?
    @Published private(set) var place: WeatherPlace?
    @Published private(set) var status: String?
    @Published private(set) var loading = false

    private let defaults: UserDefaults
    private let load: (WeatherPlace) async throws -> Weather
    private lazy var location: CLLocationManager = {
        let manager = CLLocationManager()
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        manager.delegate = self
        return manager
    }()
    private var waiting: [(Weather?) -> Void] = []
    private var fetched: Date?
    private var asked = false
    private var work: Task<Void, Never>?
    private static let key = "weather.place"
    static let fresh: TimeInterval = 20 * 60
    /// An old forecast is still better than none, up to here.
    static let usable: TimeInterval = 6 * 3600

    init(defaults: UserDefaults = .standard, load: @escaping (WeatherPlace) async throws -> Weather = OpenMeteo.load) {
        self.defaults = defaults
        self.load = load
        place = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(WeatherPlace.self, from: $0) }
    }

    /// Calls back with the newest forecast there is, or nil.
    func refresh(force: Bool = false, _ done: @escaping (Weather?) -> Void = { _ in }) {
        guard let place else { done(nil); return }
        if !force, let weather, let fetched, Date().timeIntervalSince(fetched) < Self.fresh { done(weather); return }
        waiting.append(done)
        guard work == nil else { return }
        loading = true
        work = Task { @MainActor [weak self, load] in
            let result = try? await load(place)
            guard let self else { return }
            self.work = nil
            self.loading = false
            guard self.place == place else {
                // The place changed meanwhile: that answer is for the old one
                let all = self.waiting
                self.waiting = []
                self.refresh(force: true) { newest in all.forEach { $0(newest) } }
                return
            }
            if let result {
                self.weather = result
                self.fetched = Date()
                self.status = nil
            } else {
                self.status = "The forecast could not be read. Check the internet connection."
                if let fetched = self.fetched, Date().timeIntervalSince(fetched) > Self.usable { self.weather = nil }
            }
            let all = self.waiting
            self.waiting = []
            all.forEach { $0(self.weather) }
        }
    }

    func choose(_ place: WeatherPlace) {
        guard place != self.place else { refresh(); return }
        self.place = place
        weather = nil
        fetched = nil
        if let data = try? JSONEncoder().encode(place) { defaults.set(data, forKey: Self.key) }
        refresh(force: true)
    }

    // MARK: Where the iPhone is

    /// Asks for permission the first time.
    func followPhone() {
        status = nil
        asked = true
        switch location.authorizationStatus {
        case .notDetermined: location.requestWhenInUseAuthorization()
        case .denied, .restricted: status = "Location is off for WearBridge. Turn it on in Settings, or search for a city."
        default: location.requestLocation()
        }
    }

    /// On opening the app, for whoever chose to follow the iPhone.
    func catchUp() {
        if place?.followsPhone == true, [.authorizedWhenInUse, .authorizedAlways].contains(location.authorizationStatus) {
            asked = true
            location.requestLocation()
        } else {
            refresh()
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard asked, manager.authorizationStatus != .notDetermined else { return }
        followPhone()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard asked, let here = locations.last else { return }
        asked = false
        let (latitude, longitude) = (here.coordinate.latitude, here.coordinate.longitude)
        Task { @MainActor [weak self] in
            let found = try? await MKReverseGeocodingRequest(location: here)?.mapItems.first
            let name = found?.addressRepresentations?.cityName ?? "Here"
            self?.choose(WeatherPlace(name: name, latitude: latitude, longitude: longitude, followsPhone: true))
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        asked = false
        if place == nil { status = "The iPhone could not find where it is. Search for a city." }
        refresh()
    }
}
