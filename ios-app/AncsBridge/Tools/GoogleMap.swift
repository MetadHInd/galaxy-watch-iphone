import GoogleMaps
import SwiftUI

/// Where the map should look. A new one moves the map once.
struct MapLook: Equatable {
    enum Aim { case me, follow, results, way, place }
    let id = UUID()
    let aim: Aim
    init(_ aim: Aim) { self.aim = aim }
    static func == (a: Self, b: Self) -> Bool { a.id == b.id }
}

/// Google's map. Needs WEARBRIDGE_GOOGLE_MAPS_KEY in Local.xcconfig: without it the screen shows Apple's.
struct GoogleMap: UIViewRepresentable {
    /// Read once, before the first map.
    static let isReady: Bool = {
        guard let key = Bundle.main.object(forInfoDictionaryKey: "GMSAPIKey") as? String, !key.isEmpty else { return false }
        return GMSServices.provideAPIKey(key)
    }()

    let results: [RouteFinder.Result]
    let chosen: RouteFinder.Result?
    let line: [CLLocationCoordinate2D]
    let here: CLLocationCoordinate2D?
    let heading: Double
    let satellite: Bool
    let look: MapLook
    let pick: (RouteFinder.Result) -> Void
    let pickPlace: (String, CLLocationCoordinate2D) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> GMSMapView {
        let options = GMSMapViewOptions()
        if let here { options.camera = GMSCameraPosition(target: here, zoom: 15) }
        let map = GMSMapView(options: options)
        map.delegate = context.coordinator
        map.overrideUserInterfaceStyle = .unspecified
        map.isMyLocationEnabled = true
        map.isTrafficEnabled = true
        map.settings.myLocationButton = true
        map.settings.compassButton = true
        return map
    }

    func updateUIView(_ map: GMSMapView, context: Context) {
        let type: GMSMapViewType = satellite ? .hybrid : .normal
        if map.mapType != type { map.mapType = type }
        context.coordinator.show(self, on: map)
    }

    @MainActor final class Coordinator: NSObject, @MainActor GMSMapViewDelegate {
        private var view: GoogleMap?
        private var pins: [UUID: GMSMarker] = [:]
        private var line: GMSPolyline?
        private var drawn: [CLLocationCoordinate2D] = []
        private var look: MapLook?
        /// False while the person looks around with a finger.
        private var following = false

        func show(_ view: GoogleMap, on map: GMSMapView) {
            self.view = view
            var places = view.results
            if let chosen = view.chosen, !places.contains(chosen) { places.append(chosen) }
            for (id, pin) in pins where !places.contains(where: { $0.id == id }) {
                pin.map = nil
                pins[id] = nil
            }
            for place in places {
                let pin = pins[place.id] ?? GMSMarker(position: place.coordinate)
                let isChosen = place.id == view.chosen?.id
                if pins[place.id] == nil || (pin.zIndex == 1) != isChosen {
                    pin.icon = GMSMarker.markerImage(with: isChosen ? .systemBlue : nil)
                    pin.zIndex = isChosen ? 1 : 0
                }
                if pins[place.id] == nil {
                    pin.title = place.name
                    pin.userData = place.id
                    pin.map = map
                    pins[place.id] = pin
                }
            }
            if !Self.same(drawn, view.line) {
                drawn = view.line
                line?.map = nil
                let path = GMSMutablePath()
                view.line.forEach(path.add)
                line = GMSPolyline(path: path)
                line?.strokeWidth = 7
                line?.strokeColor = .systemBlue
                line?.map = map
            }
            aim(map)
        }

        private static func same(_ a: [CLLocationCoordinate2D], _ b: [CLLocationCoordinate2D]) -> Bool {
            a.count == b.count && a.first?.latitude == b.first?.latitude && a.last?.longitude == b.last?.longitude
        }

        private func aim(_ map: GMSMapView) {
            guard let view else { return }
            if look == view.look {
                if following, let here = view.here { follow(here, on: map) }
                return
            }
            switch view.look.aim {
            case .me, .follow:
                // Waits for the first location
                guard let here = view.here else { return }
                following = view.look.aim == .follow
                if following { follow(here, on: map) } else { map.animate(to: GMSCameraPosition(target: here, zoom: 15)) }
            case .place:
                following = false
                if let place = view.chosen?.coordinate { map.animate(to: GMSCameraPosition(target: place, zoom: 15)) }
            case .results: fit(view.results.map(\.coordinate), on: map)
            case .way: fit(view.line, on: map)
            }
            look = view.look
        }

        private func follow(_ here: CLLocationCoordinate2D, on map: GMSMapView) {
            map.animate(to: GMSCameraPosition(target: here, zoom: 17.5, bearing: view?.heading ?? 0, viewingAngle: 45))
        }

        private func fit(_ points: [CLLocationCoordinate2D], on map: GMSMapView) {
            following = false
            guard let first = points.first else { return }
            let bounds = points.reduce(GMSCoordinateBounds(coordinate: first, coordinate: first)) { $0.includingCoordinate($1) }
            map.animate(with: GMSCameraUpdate.fit(bounds, withPadding: 50))
        }

        func mapView(_ mapView: GMSMapView, willMove gesture: Bool) { if gesture { following = false } }

        func didTapMyLocationButton(for mapView: GMSMapView) -> Bool {
            guard view?.look.aim == .follow else { return false }
            following = true
            if let here = view?.here { follow(here, on: mapView) }
            return true
        }

        func mapView(_ mapView: GMSMapView, didTap marker: GMSMarker) -> Bool {
            if let place = view?.results.first(where: { $0.id == marker.userData as? UUID }) { view?.pick(place) }
            return true
        }

        func mapView(_ mapView: GMSMapView, didTapPOIWithPlaceID placeID: String, name: String, location: CLLocationCoordinate2D) {
            view?.pickPlace(name.replacingOccurrences(of: "\n", with: " "), location)
        }

        func mapView(_ mapView: GMSMapView, didLongPressAt coordinate: CLLocationCoordinate2D) { view?.pickPlace("This place", coordinate) }
    }
}
