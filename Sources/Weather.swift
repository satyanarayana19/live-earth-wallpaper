import Foundation

/// Current temperatures from Open-Meteo.com. Only the fixed city coordinates are sent. Use from the main thread.
final class Weather {
    static let shared = Weather()
    private(set) var version = 0
    private var temps: [String: Double] = [:], updated = Date.distantPast, tried = Date.distantPast
    private let session = URLSession(configuration: .ephemeral)
    private let places = cities.map { ($0.name, $0.lat, $0.lon) } + indianCities.map { ($0.name, $0.lat, $0.lon) }

    /// Text such as " 21°C", or nothing if there is no reading from the last two hours.
    func label(_ city: String) -> String {
        guard Date().timeIntervalSince(updated) < 7200, let t = temps[city] else { return "" }
        return "  \(Int(t.rounded()))°C"
    }

    /// Updates every 30 minutes; after a failure it waits 2 minutes before trying again.
    func refreshIfNeeded(_ done: (() -> Void)? = nil) {
        let now = Date()
        guard now.timeIntervalSince(updated) > 1800, now.timeIntervalSince(tried) > 120 else { return }
        tried = now
        var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        c.queryItems = [URLQueryItem(name: "latitude", value: places.map { String($0.1) }.joined(separator: ",")),
                        URLQueryItem(name: "longitude", value: places.map { String($0.2) }.joined(separator: ",")),
                        URLQueryItem(name: "current", value: "temperature_2m")]
        struct Reply: Decodable { struct Now: Decodable { let temperature_2m: Double }; let current: Now }
        session.dataTask(with: URLRequest(url: c.url!, timeoutInterval: 20)) { data, response, _ in
            let ok = (response as? HTTPURLResponse)?.statusCode == 200
            let list = ok ? data.flatMap { try? JSONDecoder().decode([Reply].self, from: $0) } : nil
            DispatchQueue.main.async {
                if let list, list.count == self.places.count {
                    for (p, r) in zip(self.places, list) { self.temps[p.0] = r.current.temperature_2m }
                    self.updated = Date(); self.version += 1
                }
                done?()
            }
        }.resume()
    }
}
