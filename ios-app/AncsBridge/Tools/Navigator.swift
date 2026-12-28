import CoreLocation
import MapKit

/// Guides with the iPhone's own location, also with the screen locked, and tells the watch each second. Main queue only.
final class Navigator: NSObject, ObservableObject, CLLocationManagerDelegate {
    struct Trip {
        let name: String
        let place: CLLocationCoordinate2D
        let mode: RouteMode
    }

    @Published private(set) var trip: Trip?
    @Published private(set) var guide: Guide?
    @Published private(set) var path: MKPolyline?
    private(set) var here: CLLocation?
    /// The moments worth sending to the watch. Nil when the trip ends.
    var changed: ((Guide?) -> Void)?
    /// Told of every good location of a trip.
    var located: ((CLLocation) -> Void)?

    private lazy var manager: CLLocationManager = {
        let manager = CLLocationManager()
        manager.delegate = self
        return manager
    }()
    private var track: RouteTrack?
    private(set) var map: RouteStreets?
    private var lost = LostCheck()
    /// What the watch shows of the map.
    private var view = MapView()
    /// Where the last route was searched from.
    private var searchedAt: CLLocation?
    private var pace = GuidePace()
    /// Keeps the app awake for the whole trip, with the screen off too.
    private var awake: CLBackgroundActivitySession?
    private var search: Task<Void, Never>?

    static func transport(_ mode: RouteMode) -> MKDirectionsTransportType {
        switch mode {
        case .drive: .automobile
        case .walk: .walking
        case .bicycle: .cycling
        }
    }

    func start(_ trip: Trip, route: MKRoute, from here: CLLocation) {
        stop(tell: false)
        self.trip = trip
        searchedAt = here
        follow(route)
        manager.activityType = trip.mode == .drive ? .automotiveNavigation : .otherNavigation
        manager.pausesLocationUpdatesAutomatically = false
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.startUpdatingLocation()
        awake = CLBackgroundActivitySession()
        move(to: here)
    }

    func stop() { stop(tell: true) }

    /// The watch opened or left the route screen.
    /// Nil when the route is not on the watch's screen.
    func watchIsLooking(at view: MapView?) {
        pace.watched = view != nil
        guard let view else { return }
        self.view = view
        if let now = moment() { guide = now }
        if let guide { changed?(guide) }
    }

    private func stop(tell: Bool) {
        guard trip != nil else { return }
        search?.cancel()
        search = nil
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        awake?.invalidate()
        awake = nil
        trip = nil
        guide = nil
        path = nil
        track = nil
        map = nil
        lost = LostCheck()
        view.level = 0
        view.pan = .zero
        searchedAt = nil
        pace = GuidePace()
        if tell { changed?(nil) }
    }

    private func follow(_ route: MKRoute) {
        path = route.polyline
        track = RouteTrack(path: route.polyline.coordinates, steps: route.steps.map { .init(text: $0.instructions, metres: $0.distance, end: $0.polyline.coordinates.last) }, duration: route.expectedTravelTime)
        map = track.map { RouteStreets(track: $0, mode: trip?.mode ?? .drive, before: map) }
        map?.ready = { [weak self] in self?.showNewStreets() }
        lost = LostCheck()
    }

    /// The watch waits for these streets: not until the next second.
    private func showNewStreets() {
        guard pace.watched, trip != nil, let now = moment(), let tile = now.tile, tile.key != guide?.tile?.key else { return }
        guide = now
        changed?(now)
    }

    private func moment() -> Guide? {
        guard var track, let here else { return nil }
        var now = track.guide(at: here.coordinate, reach: [1_000, 2_600, 9_000, 800][view.level], speed: max(0, here.speed))
        self.track = track
        now.rerouting = search != nil
        now.tile = map?.tile(at: track.along, from: here.coordinate, heading: now.heading, view: view)
        return now
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let here = locations.last, here.isNow(), here.horizontalAccuracy < 100 else { return }
        located?(here)
        move(to: here)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}

    private func move(to here: CLLocation) {
        guard let trip else { return }
        self.here = here
        guard var now = moment(), let track else { return }
        let isLost = lost.isLost(off: now.off, accuracy: here.horizontalAccuracy, along: track.along)
        // From a house or a car park the best route may start far away: another search from the same place finds the same
        if isLost, search == nil, searchedAt.map({ here.distance(from: $0) > 40 }) ?? true { reroute(from: here, trip) }
        now.rerouting = search != nil
        guide = now
        if pace.isDue(now, at: Date().timeIntervalSinceReferenceDate) { changed?(now) }
        // Never a distance filter: iOS may then suspend the app between locations
        let accuracy = now.needsBestLocation ? kCLLocationAccuracyBest : kCLLocationAccuracyNearestTenMeters
        if manager.desiredAccuracy != accuracy { manager.desiredAccuracy = accuracy }
        if now.arrived {
            search?.cancel()
            manager.stopUpdatingLocation()
            manager.allowsBackgroundLocationUpdates = false
            awake?.invalidate()
            awake = nil
        }
    }

    private func reroute(from here: CLLocation, _ trip: Trip) {
        searchedAt = here
        search = Task { @MainActor [weak self] in
            let found = try? await Self.route(from: here, to: trip.place, mode: trip.mode)
            guard let self, !Task.isCancelled else { return }
            self.search = nil
            // Without an answer, again in a while
            if let found { self.follow(found) } else { self.searchedAt = nil; self.lost.wait() }
        }
    }

    static func route(from here: CLLocation, to place: CLLocationCoordinate2D, mode: RouteMode) async throws -> MKRoute? {
        let request = MKDirections.Request()
        request.source = MKMapItem(location: here, address: nil)
        request.destination = MKMapItem(location: CLLocation(latitude: place.latitude, longitude: place.longitude), address: nil)
        request.transportType = transport(mode)
        return try await MKDirections(request: request).calculate().routes.first
    }
}

extension MKPolyline {
    var coordinates: [CLLocationCoordinate2D] {
        var points = [CLLocationCoordinate2D](repeating: .init(), count: pointCount)
        getCoordinates(&points, range: NSRange(location: 0, length: pointCount))
        return points
    }
}
