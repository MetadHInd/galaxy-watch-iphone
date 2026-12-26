import Foundation

enum RouteMode: UInt8, CaseIterable, Identifiable {
    case drive = 0, walk = 1, bicycle = 2
    var id: UInt8 { rawValue }
}

/// What a Google Maps link points to. Pure.
struct RouteLink: Equatable {
    enum Place: Equatable {
        case point(latitude: Double, longitude: Double)
        /// Only a name or address: it has to be looked up, and the user checks the result.
        case search(String)
    }

    let place: Place
    let mode: RouteMode?

    static let shortHosts: Set<String> = ["maps.app.goo.gl", "goo.gl"]

    /// The first link inside shared text, only when it belongs to Google Maps.
    static func link(in text: String) -> URL? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        return detector.matches(in: text, range: range).compactMap(\.url).first(where: isGoogleMaps)
    }

    static func isShort(_ url: URL) -> Bool { shortHosts.contains(url.host()?.lowercased() ?? "") }

    static func isGoogleMaps(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host()?.lowercased() else { return false }
        if host == "maps.app.goo.gl" { return true }
        if host == "goo.gl" { return url.path().hasPrefix("/maps") }
        // google.com, google.com.co, maps.google.co.uk… and never google.com.evil.example
        guard host.wholeMatch(of: /(www\.|maps\.)?google\.(com|[a-z]{2}|com?\.[a-z]{2})/) != nil else { return false }
        return host.hasPrefix("maps.") || url.path().hasPrefix("/maps")
    }

    /// Parses a full link. Nil when it does not say where to go.
    init?(_ url: URL) {
        guard Self.isGoogleMaps(url), !Self.isShort(url),
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        var query: [String: String] = [:]
        for item in parts.queryItems ?? [] { query[item.name] = item.value?.replacingOccurrences(of: "+", with: " ") }
        let path = parts.percentEncodedPath
        mode = Self.mode(path: path, query: query)

        // The destination is the last point of the link's data, after any start and stops.
        if let match = path.matches(of: /!3d(-?\d+(?:\.\d+)?)!4d(-?\d+(?:\.\d+)?)/).last,
           let point = Self.point(String(match.1), String(match.2)) {
            place = point
            return
        }
        let segments = path.split(separator: "/").map { String($0).replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? "" }
        let isDirections = segments.dropFirst().first == "dir"
        if isDirections, let match = path.matches(of: /!1d(-?\d+(?:\.\d+)?)!2d(-?\d+(?:\.\d+)?)/).last,
           let point = Self.point(String(match.2), String(match.1)) {
            place = point
            return
        }
        var names: [String?] = [query["daddr"], query["destination"], query["query"], query["q"]]
        if segments.count > 2, ["dir", "place", "search"].contains(segments[1]) {
            let stops = segments.dropFirst(2).prefix { !$0.hasPrefix("@") && !$0.hasPrefix("data=") }
            names.append(isDirections ? (stops.count > 1 ? stops.last : nil) : stops.first)
        }
        guard let name = names.compactMap({ $0?.trimmingCharacters(in: .whitespacesAndNewlines) }).first(where: { !$0.isEmpty }) else { return nil }
        if let match = name.wholeMatch(of: /(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)/) {
            guard let point = Self.point(String(match.1), String(match.2)) else { return nil }
            place = point
        } else {
            place = .search(name)
        }
    }

    private static func point(_ latitude: String, _ longitude: String) -> Place? {
        guard let latitude = Double(latitude), let longitude = Double(longitude),
              abs(latitude) <= 90, abs(longitude) <= 180 else { return nil }
        return .point(latitude: latitude, longitude: longitude)
    }

    private static func mode(path: String, query: [String: String]) -> RouteMode? {
        if let match = path.matches(of: /!3e(\d)/).last { return ["0": .drive, "1": .bicycle, "2": .walk][String(match.1)] }
        return ["driving": .drive, "walking": .walk, "bicycling": .bicycle, "d": .drive, "w": .walk, "b": .bicycle][query["travelmode"] ?? query["dirflg"] ?? ""]
    }

    /// Documented Google Maps link that starts guidance in the app, or in the browser without it.
    static func navigation(mode: RouteMode, latitude: Double, longitude: Double) -> URL {
        let travel = [RouteMode.drive: "driving", .walk: "walking", .bicycle: "bicycling"][mode]!
        let point = String(format: "%.7f,%.7f", locale: Locale(identifier: "en_US_POSIX"), latitude, longitude)
        return URL(string: "https://www.google.com/maps/dir/?api=1&destination=\(point)&travelmode=\(travel)&dir_action=navigate")!
    }

    /// B7 payload: mode, latitude and longitude in 1e-7 degrees, little endian.
    static func payload(mode: RouteMode, latitude: Double, longitude: Double) -> [UInt8]? {
        guard abs(latitude) <= 90, abs(longitude) <= 180 else { return nil }
        return [mode.rawValue] + [latitude, longitude].flatMap { value in
            let fixed = UInt32(bitPattern: Int32((value * 1e7).rounded()))
            return (0..<4).map { UInt8(truncatingIfNeeded: fixed >> (8 * $0)) }
        }
    }
}
