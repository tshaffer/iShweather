import Foundation
import Observation

enum ForecastView: String, CaseIterable {
    case daily, hourly
}

enum ForecastState<T> {
    case idle
    case loading
    case loaded(T)
    case error(String)
}

@Observable
final class AppViewModel {
    // Location
    var selectedLocation: ShweatherLocation? {
        didSet { persistLastLocation(); loadForecast() }
    }
    var recentLocations: [ShweatherLocation] = [] {
        didSet { persistRecentLocations() }
    }

    // Search
    var searchText: String = ""
    var searchResults: [PlacePrediction] = []
    var isSearching: Bool = false
    /// Shown under the search bar when a place search or lookup fails.
    var searchError: String?

    // Forecast
    var forecastViewType: ForecastView = .daily {
        didSet {
            UserDefaults.standard.set(forecastViewType.rawValue, forKey: "forecastView")
            loadForecast()
        }
    }
    var dailyState: ForecastState<[DailyForecastDay]> = .idle
    /// Time zone of the location in `dailyState`, for showing sunrise/sunset in local time.
    var dailyTimeZone: TimeZone?
    var hourlyState: ForecastState<[HourlyForecastHour]> = .idle

    private var searchTask: Task<Void, Never>?

    init() {
        loadPersistedData()
    }

    // MARK: - Search

    func updateSearch(_ text: String) {
        searchText = text
        searchError = nil
        searchTask?.cancel()
        guard !text.isEmpty else { searchResults = []; return }
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            do {
                let results = try await PlacesService.shared.autocomplete(query: text)
                await MainActor.run {
                    guard !Task.isCancelled else { return }
                    self.searchResults = results
                }
            } catch {
                await MainActor.run {
                    guard !Task.isCancelled else { return }
                    self.searchError = "Search failed: \(error.localizedDescription)"
                }
            }
        }
    }

    func selectPlace(_ prediction: PlacePrediction) {
        searchTask?.cancel()
        searchText = ""
        searchResults = []
        searchError = nil
        Task {
            do {
                let location = try await PlacesService.shared.fetchDetails(placeId: prediction.place_id)
                await MainActor.run {
                    self.selectedLocation = location
                    self.addToRecents(location)
                }
            } catch {
                await MainActor.run {
                    self.searchError = "Couldn't look up \(prediction.description): \(error.localizedDescription)"
                }
            }
        }
    }

    func selectRecentLocation(_ location: ShweatherLocation) {
        selectedLocation = location
        addToRecents(location)
    }

    func removeRecentLocation(_ location: ShweatherLocation) {
        recentLocations.removeAll { $0.id == location.id }
    }

    private func addToRecents(_ location: ShweatherLocation) {
        var recents = recentLocations.filter { $0.id != location.id }
        recents.insert(location, at: 0)
        if recents.count > 15 { recents = Array(recents.prefix(15)) }
        recentLocations = recents
    }

    // MARK: - Forecast Loading

    func loadForecast() {
        guard let loc = selectedLocation else { return }
        switch forecastViewType {
        case .daily: loadDaily(lat: loc.latitude, lng: loc.longitude)
        case .hourly: loadHourly(lat: loc.latitude, lng: loc.longitude)
        }
    }

    // One in-flight request per view. Starting a new load cancels the old one, so a
    // slow response for a previous location can't overwrite the current forecast.
    private var dailyTask: Task<Void, Never>?
    private var hourlyTask: Task<Void, Never>?

    private func loadDaily(lat: Double, lng: Double) {
        dailyTask?.cancel()
        dailyState = .loading
        dailyTask = Task {
            do {
                let response = try await WeatherService.shared.fetchDailyForecast(lat: lat, lng: lng)
                let timeZone = response.timeZone.flatMap(TimeZone.init(identifier:))
                await MainActor.run {
                    guard !Task.isCancelled else { return }
                    self.dailyTimeZone = timeZone
                    self.dailyState = .loaded(response.days)
                }
            } catch {
                await MainActor.run {
                    guard !Task.isCancelled else { return }
                    self.dailyState = .error(error.localizedDescription)
                }
            }
        }
    }

    private func loadHourly(lat: Double, lng: Double) {
        hourlyTask?.cancel()
        hourlyState = .loading
        hourlyTask = Task {
            do {
                let response = try await WeatherService.shared.fetchHourlyForecast(lat: lat, lng: lng)
                await MainActor.run {
                    guard !Task.isCancelled else { return }
                    self.hourlyState = .loaded(response.hours)
                }
            } catch {
                await MainActor.run {
                    guard !Task.isCancelled else { return }
                    self.hourlyState = .error(error.localizedDescription)
                }
            }
        }
    }

    // MARK: - Persistence

    private func loadPersistedData() {
        if let raw = UserDefaults.standard.string(forKey: "forecastView"),
           let view = ForecastView(rawValue: raw) {
            forecastViewType = view
        }
        if let data = UserDefaults.standard.data(forKey: "recentLocations"),
           let locations = try? JSONDecoder().decode([ShweatherLocation].self, from: data) {
            recentLocations = locations
        }
        if let data = UserDefaults.standard.data(forKey: "lastLocation"),
           let location = try? JSONDecoder().decode(ShweatherLocation.self, from: data) {
            // Set without triggering didSet persistence cycle
            _selectedLocation = location
        }
    }

    private func persistLastLocation() {
        if let loc = selectedLocation,
           let data = try? JSONEncoder().encode(loc) {
            UserDefaults.standard.set(data, forKey: "lastLocation")
        }
    }

    private func persistRecentLocations() {
        if let data = try? JSONEncoder().encode(recentLocations) {
            UserDefaults.standard.set(data, forKey: "recentLocations")
        }
    }
}
