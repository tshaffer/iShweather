import Foundation

// Calls Google Places REST API directly.
// API key is fetched from the backend at startup so it never lives in the app binary.

enum PlacesServiceError: LocalizedError {
    case notConfigured
    case invalidURL
    case networkError(Error)
    case decodingError(Error)
    case apiError(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured: return "Places API key not yet loaded."
        case .invalidURL: return "Invalid request URL."
        case .networkError(let e): return e.localizedDescription
        case .decodingError(let e): return "Could not parse place data: \(e.localizedDescription)"
        case .apiError(let s): return s
        }
    }
}

final class PlacesService {
    static let shared = PlacesService()
    private let backendURL = "https://shweather-2a66bb6234aa.herokuapp.com"
    private var apiKey: String?

    private init() {}

    // Called at startup, and again by a search if the startup fetch failed
    // (e.g. the app opened offline).
    func loadAPIKey() async throws {
        guard let url = URL(string: "\(backendURL)/env-config.json") else { throw PlacesServiceError.invalidURL }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: String],
                  let key = json["GOOGLE_MAPS_API_KEY"], !key.isEmpty else {
                throw PlacesServiceError.notConfigured
            }
            apiKey = key
        } catch let error as PlacesServiceError {
            throw error
        } catch {
            throw PlacesServiceError.networkError(error)
        }
    }

    private func key() async throws -> String {
        if let apiKey { return apiKey }
        try await loadAPIKey()
        guard let apiKey else { throw PlacesServiceError.notConfigured }
        return apiKey
    }

    func autocomplete(query: String) async throws -> [PlacePrediction] {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        let key = try await key()

        var components = URLComponents(string: "https://maps.googleapis.com/maps/api/place/autocomplete/json")!
        components.queryItems = [
            URLQueryItem(name: "input", value: query),
            URLQueryItem(name: "key", value: key)
        ]
        guard let url = components.url else { throw PlacesServiceError.invalidURL }

        let (data, _) = try await URLSession.shared.data(from: url)
        let response = try JSONDecoder().decode(PlaceAutocompleteResponse.self, from: data)
        // Google reports a rejected key as status REQUEST_DENIED with no predictions.
        if let status = response.status, status != "OK", status != "ZERO_RESULTS" {
            throw PlacesServiceError.apiError(response.error_message ?? "Places API status: \(status)")
        }
        return response.predictions
    }

    func fetchDetails(placeId: String) async throws -> ShweatherLocation {
        let key = try await key()

        var components = URLComponents(string: "https://maps.googleapis.com/maps/api/place/details/json")!
        components.queryItems = [
            URLQueryItem(name: "place_id", value: placeId),
            URLQueryItem(name: "fields", value: "geometry,name,formatted_address"),
            URLQueryItem(name: "key", value: key)
        ]
        guard let url = components.url else { throw PlacesServiceError.invalidURL }

        let (data, _) = try await URLSession.shared.data(from: url)
        let response = try JSONDecoder().decode(PlaceDetailsResponse.self, from: data)

        guard response.status == "OK", let result = response.result else {
            throw PlacesServiceError.apiError(response.error_message ?? "Places API status: \(response.status)")
        }

        let geo = result.geometry.location
        let name = result.formatted_address ?? result.name
        return ShweatherLocation(id: placeId, friendlyName: name, latitude: geo.lat, longitude: geo.lng)
    }
}
