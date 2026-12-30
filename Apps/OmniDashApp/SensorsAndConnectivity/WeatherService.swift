import Foundation
import Combine
import CoreLocation

struct WeatherSnapshot: Equatable {
    let temperatureC: Double
    let descriptionZH: String
    let symbolName: String
}

/// Zero-key Open-Meteo weather fetcher matching OmniDash local-first zero-backend design.
final class WeatherService: ObservableObject {
    @Published private(set) var current: WeatherSnapshot?
    private var lastFetchTime: TimeInterval = 0

    func fetchIfNeeded(coordinate: CLLocationCoordinate2D) {
        let now = CFAbsoluteTimeGetCurrent()
        guard now - lastFetchTime > 600.0 || current == nil else { return }
        lastFetchTime = now

        let urlStr = "https://api.open-meteo.com/v1/forecast?latitude=\(coordinate.latitude)&longitude=\(coordinate.longitude)&current=temperature_2m,weather_code&timezone=Asia%2FTaipei"
        guard let url = URL(string: urlStr) else { return }

        URLSession.shared.dataTask(with: url) { [weak self] data, _, error in
            guard error == nil, let data,
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let cur = root["current"] as? [String: Any],
                  let temp = cur["temperature_2m"] as? Double else { return }
            let code = cur["weather_code"] as? Int ?? 0
            let mapped = Self.mapWMOCode(code)
            DispatchQueue.main.async {
                self?.current = WeatherSnapshot(temperatureC: temp, descriptionZH: mapped.0, symbolName: mapped.1)
            }
        }.resume()
    }

    private static func mapWMOCode(_ code: Int) -> (String, String) {
        switch code {
        case 0: return ("晴朗", "sun.max.fill")
        case 1, 2: return ("多雲時晴", "cloud.sun.fill")
        case 3: return ("陰天", "cloud.fill")
        case 45, 48: return ("霧", "cloud.fog.fill")
        case 51...67: return ("降雨", "cloud.rain.fill")
        case 80...82: return ("陣雨", "cloud.heavyrain.fill")
        case 95...99: return ("雷雨", "cloud.bolt.rain.fill")
        default: return ("多雲", "cloud.fill")
        }
    }
}
