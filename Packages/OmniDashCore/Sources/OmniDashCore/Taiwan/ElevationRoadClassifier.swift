import Foundation

public enum RoadElevationClass: String, Codable, Sendable {
    case surface
    case elevated
    case uncertain

    public var displayNameZH: String {
        switch self {
        case .surface: return "平面"
        case .elevated: return "高架/橋梁"
        case .uncertain: return "待確認"
        }
    }
}

/// Uses barometric relative altitude (CMAltimeter) climb signatures combined with
/// OpenStreetMap bridge tags to separate Taiwan elevated expressways (高架) from surface roads (平面).
public final class ElevationRoadClassifier {
    private struct Sample {
        let distanceMeters: Double
        let relativeAltMeters: Double
    }

    private var samples: [Sample] = []
    private var cumulativeDistanceMeters: Double = 0.0
    private var lastClassification: RoadElevationClass = .surface

    public init() {}

    public func reset() {
        samples.removeAll()
        cumulativeDistanceMeters = 0.0
        lastClassification = .surface
    }

    public func update(
        relativeAltitudeMeters: Double,
        deltaDistanceMeters: Double,
        osmIsElevatedBridge: Bool
    ) -> RoadElevationClass {
        cumulativeDistanceMeters += max(0.0, deltaDistanceMeters)
        samples.append(Sample(distanceMeters: cumulativeDistanceMeters, relativeAltMeters: relativeAltitudeMeters))

        // Retain 450m sliding distance window
        let cutoff = cumulativeDistanceMeters - 450.0
        samples.removeAll { $0.distanceMeters < cutoff }

        if osmIsElevatedBridge {
            lastClassification = .elevated
            return .elevated
        }

        guard let oldest = samples.first, let newest = samples.last else {
            return lastClassification
        }

        let spanDist = newest.distanceMeters - oldest.distanceMeters
        let altDelta = newest.relativeAltMeters - oldest.relativeAltMeters

        // Typical Taiwan viaduct/expressway ramp climbs +5m to +18m over 120m to 450m
        if spanDist >= 100.0 {
            if altDelta >= 5.0 {
                lastClassification = .elevated
                return .elevated
            } else if altDelta <= -5.0 {
                lastClassification = .surface
                return .surface
            } else if lastClassification == .elevated && abs(altDelta) < 2.0 {
                return .elevated
            }
        }

        return lastClassification
    }

    public var currentClass: RoadElevationClass {
        lastClassification
    }
}
