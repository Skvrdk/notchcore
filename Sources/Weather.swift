import Foundation

struct Weather: Equatable {
    var place: String
    var temperature: Int
    var symbol: String
    var rainChance: Int

    /// WMO weather codes, as Open-Meteo reports them.
    static func symbol(for code: Int) -> String {
        switch code {
        case 0: "sun.max.fill"
        case 1, 2: "cloud.sun.fill"
        case 45, 48: "cloud.fog.fill"
        case 51...67, 80...82: "cloud.rain.fill"
        case 71...77, 85, 86: "cloud.snow.fill"
        case 95...: "cloud.bolt.rain.fill"
        default: "cloud.fill"
        }
    }

    private struct Places: Decodable {
        struct Place: Decodable { var name: String, latitude: Double, longitude: Double }
        var results: [Place]?
    }
    private struct Forecast: Decodable {
        struct Current: Decodable { var temperature_2m: Double, weather_code: Int }
        struct Hourly: Decodable { var precipitation_probability: [Int?] }
        var current: Current, hourly: Hourly
    }

    static func parse(_ data: Data, place: String) throws -> Weather {
        let forecast = try JSONDecoder().decode(Forecast.self, from: data)
        return Weather(place: place, temperature: Int(forecast.current.temperature_2m.rounded()), symbol: symbol(for: forecast.current.weather_code),
                       rainChance: forecast.hourly.precipitation_probability.compactMap { $0 }.max() ?? 0)
    }

    static func load(city: String) async throws -> Weather? {
        func get(_ base: String, _ query: [String: String]) async throws -> Data {
            var url = URLComponents(string: base)!
            url.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
            return try await URLSession.shared.data(from: url.url!).0
        }
        let found = try await get("https://geocoding-api.open-meteo.com/v1/search", ["name": city, "count": "1", "language": "ru"])
        guard let place = try JSONDecoder().decode(Places.self, from: found).results?.first else { return nil }
        let data = try await get("https://api.open-meteo.com/v1/forecast", [
            "latitude": "\(place.latitude)", "longitude": "\(place.longitude)",
            "current": "temperature_2m,weather_code", "hourly": "precipitation_probability", "forecast_hours": "6",
        ])
        return try parse(data, place: place.name)
    }
}

/// Refreshes every half hour while a city is set; sends nothing otherwise.
final class WeatherFeed {
    private let island: Island
    private var city = ""
    private var timer: Timer?

    init(island: Island) {
        self.island = island
        timer = Timer.scheduledTimer(withTimeInterval: 1800, repeats: true) { [weak self] _ in self?.load() }
    }

    func apply() {
        let new = UserDefaults.standard.string(forKey: "city") ?? ""
        guard new != city else { return }
        city = new
        island.weather = nil
        load()
    }

    private func load() {
        guard !city.isEmpty else { return }
        let city = city
        Task { @MainActor in
            // A failed refresh keeps the last known weather.
            if let weather = try? await Weather.load(city: city), city == self.city { island.weather = weather }
        }
    }
}
