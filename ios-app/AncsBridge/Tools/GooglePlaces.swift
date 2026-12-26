import CoreLocation
import Foundation

/// Google's place search: what to ask and how to read the answer. Pure, apart from `ask`.
enum GooglePlaces {
    struct Place: Equatable { let name: String; let detail: String?; let latitude: Double; let longitude: Double }
    struct Hint: Equatable { let title: String; let subtitle: String }

    /// Needs WEARBRIDGE_GOOGLE_PLACES_KEY in Local.xcconfig. Nil: Apple's search is used.
    static let key: String? = {
        let key = Bundle.main.object(forInfoDictionaryKey: "WearBridgePlacesKey") as? String
        return key?.isEmpty == false ? key : nil
    }()

    static func search(_ text: String, near here: CLLocationCoordinate2D?) async -> [Place]? {
        let mask = "places.displayName,places.shortFormattedAddress,places.formattedAddress,places.location"
        return await ask("searchText", body(["textQuery": text, "pageSize": 20], near: here), mask: mask).flatMap(places)
    }

    static func hints(_ text: String, near here: CLLocationCoordinate2D?) async -> [Hint]? {
        await ask("autocomplete", body(["input": text], near: here), mask: "suggestions.placePrediction.structuredFormat").flatMap(hints)
    }

    /// Prefers what is around, without hiding a place that names another city.
    static func body(_ fields: [String: Any], near here: CLLocationCoordinate2D?) -> [String: Any] {
        var body = fields
        body["languageCode"] = Locale.preferredLanguages.first?.split(separator: "-").first.map(String.init) ?? "en"
        if let here {
            body["locationBias"] = ["circle": ["center": ["latitude": here.latitude, "longitude": here.longitude], "radius": 8_000.0] as [String: Any]]
        }
        return body
    }

    private struct Label: Decodable { let text: String }

    static func places(_ data: Data) -> [Place]? {
        struct Point: Decodable { let latitude: Double?; let longitude: Double? }
        struct Item: Decodable { let displayName: Label?; let shortFormattedAddress: String?; let formattedAddress: String?; let location: Point? }
        struct Answer: Decodable { let places: [Item]? }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { return nil }
        return (answer.places ?? []).compactMap { item in
            guard let name = item.displayName?.text, let point = item.location else { return nil }
            // Google leaves out a zero
            let place = CLLocationCoordinate2D(latitude: point.latitude ?? 0, longitude: point.longitude ?? 0)
            guard CLLocationCoordinate2DIsValid(place) else { return nil }
            return Place(name: name, detail: item.shortFormattedAddress ?? item.formattedAddress, latitude: place.latitude, longitude: place.longitude)
        }
    }

    static func hints(_ data: Data) -> [Hint]? {
        struct Format: Decodable { let mainText: Label?; let secondaryText: Label? }
        struct Prediction: Decodable { let structuredFormat: Format? }
        struct Item: Decodable { let placePrediction: Prediction? }
        struct Answer: Decodable { let suggestions: [Item]? }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { return nil }
        return (answer.suggestions ?? []).compactMap { item in
            guard let format = item.placePrediction?.structuredFormat, let title = format.mainText?.text else { return nil }
            return Hint(title: title, subtitle: format.secondaryText?.text ?? "")
        }
    }

    /// Nil when Google does not answer, so that Apple's search can.
    private static func ask(_ method: String, _ body: [String: Any], mask: String) async -> Data? {
        guard let key, let json = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        var request = URLRequest(url: URL(string: "https://places.googleapis.com/v1/places:\(method)")!, timeoutInterval: 10)
        request.httpMethod = "POST"
        request.httpBody = json
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(key, forHTTPHeaderField: "X-Goog-Api-Key")
        request.setValue(mask, forHTTPHeaderField: "X-Goog-FieldMask")
        guard let (data, response) = try? await URLSession.shared.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }
}
