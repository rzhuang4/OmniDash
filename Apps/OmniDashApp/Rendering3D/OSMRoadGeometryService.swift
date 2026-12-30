import Foundation
import CoreLocation
import OmniDashCore

/// Fetches nearby road lane counts, speed limits, road names, and bridge/elevated flags
/// from OpenStreetMap Overpass API with distance-debounced in-memory caching and offline fallback.
final class OSMRoadGeometryService {
    private var lastFetchLocation: CLLocation?
    private var lastFetchTime: TimeInterval = 0
    private var cachedGeometry = RoadLaneGeometry()
    private let session: URLSession

    init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 6.0
        self.session = URLSession(configuration: cfg)
    }

    func fetchIfNeeded(
        location: CLLocation,
        completion: @escaping (RoadLaneGeometry) -> Void
    ) {
        let now = CFAbsoluteTimeGetCurrent()
        if let prev = lastFetchLocation,
           location.distance(from: prev) < 80.0,
           (now - lastFetchTime) < 18.0 {
            completion(cachedGeometry)
            return
        }
        lastFetchLocation = location
        lastFetchTime = now

        let lat = location.coordinate.latitude
        let lon = location.coordinate.longitude
        let query = """
        [out:json][timeout:5];
        way(around:35,\(lat),\(lon))["highway"];
        out tags geom 1;
        """
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://overpass-api.de/api/interpreter?data=\(encoded)") else {
            completion(cachedGeometry)
            return
        }

        session.dataTask(with: url) { [weak self] data, _, error in
            guard let self else { return }
            guard error == nil, let data,
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let elements = root["elements"] as? [[String: Any]],
                  let first = elements.first,
                  let tags = first["tags"] as? [String: Any] else {
                DispatchQueue.main.async { completion(self.cachedGeometry) }
                return
            }

            let name = (tags["name:zh-Hant"] as? String)
                ?? (tags["name"] as? String)
                ?? (tags["ref"] as? String)
                ?? "一般道路"
            let laneCount = Int(tags["lanes"] as? String ?? "") ?? self.defaultLanes(for: tags["highway"] as? String)
            let speedLimit = self.parseMaxSpeed(tags["maxspeed"] as? String, highway: tags["highway"] as? String)
            let isBridge = (tags["bridge"] as? String) == "yes" || (tags["layer"] as? String) == "1"

            let geom = RoadLaneGeometry(
                laneCount: max(1, min(6, laneCount)),
                speedLimitKmh: speedLimit,
                roadName: name,
                isElevatedBridge: isBridge,
                curvature: 0.0
            )
            self.cachedGeometry = geom
            DispatchQueue.main.async { completion(geom) }
        }.resume()
    }

    private func defaultLanes(for highway: String?) -> Int {
        switch highway {
        case "motorway": return 3
        case "trunk", "primary": return 2
        default: return 2
        }
    }

    private func parseMaxSpeed(_ raw: String?, highway: String?) -> Int {
        if let raw {
            let digits = raw.filter(\.isNumber)
            if let val = Int(digits), val >= 20, val <= 130 {
                return val
            }
        }
        switch highway {
        case "motorway": return 110
        case "trunk": return 80
        case "primary": return 60
        case "secondary": return 50
        default: return 50
        }
    }
}
