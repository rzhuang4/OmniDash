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
    private var peakElevatedAltMeters: Double = 0.0
    private var lastClassification: RoadElevationClass = .surface

    public init() {}

    public func reset() {
        samples.removeAll()
        cumulativeDistanceMeters = 0.0
        peakElevatedAltMeters = 0.0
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
            peakElevatedAltMeters = max(peakElevatedAltMeters, relativeAltitudeMeters)
            return .elevated
        }

        guard let oldest = samples.first else {
            return lastClassification
        }

        let spanDist = cumulativeDistanceMeters - oldest.distanceMeters

        // Typical Taiwan viaduct/expressway ramp climbs +5m to +18m over 120m to 450m
        if lastClassification == .elevated {
            peakElevatedAltMeters = max(peakElevatedAltMeters, relativeAltitudeMeters)
            if (peakElevatedAltMeters - relativeAltitudeMeters) >= 5.0 {
                lastClassification = .surface
                peakElevatedAltMeters = 0.0
                samples = [Sample(distanceMeters: cumulativeDistanceMeters, relativeAltMeters: relativeAltitudeMeters)]
            }
        } else if spanDist >= 100.0 {
            let minAlt = samples.map(\.relativeAltMeters).min() ?? relativeAltitudeMeters
            if (relativeAltitudeMeters - minAlt) >= 5.0 {
                lastClassification = .elevated
                peakElevatedAltMeters = relativeAltitudeMeters
            }
        }

        return lastClassification
    }

    public var currentClass: RoadElevationClass {
        lastClassification
    }
}
