import Foundation

public enum EnforcementKind: String, Codable, CaseIterable, Sendable {
    case fixedSpeed
    case intervalSpeed
    case techEnforcement
    case mobileHotspot

    public var displayNameZH: String {
        switch self {
        case .fixedSpeed: return "固定測速"
        case .intervalSpeed: return "區間測速"
        case .techEnforcement: return "科技執法"
        case .mobileHotspot: return "移動熱點"
        }
    }
}

public struct SpeedCameraPoint: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var kind: EnforcementKind
    public var city: String
    public var district: String
    public var address: String
    public var latitude: Double
    public var longitude: Double
    public var speedLimitKmh: Int
    public var bearingDeg: Double?
    public var isBidirectional: Bool
    public var isElevated: Bool
    public var enforcementItems: [String]

    public init(
        id: String,
        kind: EnforcementKind,
        city: String,
        district: String = "",
        address: String,
        latitude: Double,
        longitude: Double,
        speedLimitKmh: Int,
        bearingDeg: Double? = nil,
        isBidirectional: Bool = true,
        isElevated: Bool = false,
        enforcementItems: [String] = []
    ) {
        self.id = id
        self.kind = kind
        self.city = city
        self.district = district
        self.address = address
        self.latitude = latitude
        self.longitude = longitude
        self.speedLimitKmh = speedLimitKmh
        self.bearingDeg = bearingDeg
        self.isBidirectional = isBidirectional
        self.isElevated = isElevated
        self.enforcementItems = enforcementItems
    }
}

public struct IntervalSpeedZone: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var city: String
    public var startLat: Double
    public var startLon: Double
    public var endLat: Double
    public var endLon: Double
    public var lengthMeters: Double
    public var speedLimitKmh: Int
    public var bearingDeg: Double
    public var isElevated: Bool

    public init(
        id: String,
        name: String,
        city: String,
        startLat: Double,
        startLon: Double,
        endLat: Double,
        endLon: Double,
        lengthMeters: Double,
        speedLimitKmh: Int,
        bearingDeg: Double,
        isElevated: Bool = false
    ) {
        self.id = id
        self.name = name
        self.city = city
        self.startLat = startLat
        self.startLon = startLon
        self.endLat = endLat
        self.endLon = endLon
        self.lengthMeters = lengthMeters
        self.speedLimitKmh = speedLimitKmh
        self.bearingDeg = bearingDeg
        self.isElevated = isElevated
    }
}

public struct TaiwanEnforcementDatabase: Codable, Equatable, Sendable {
    public var version: String
    public var updatedAt: String
    public var source: String
    public var fixedCameras: [SpeedCameraPoint]
    public var intervalZones: [IntervalSpeedZone]
    public var techEnforcement: [SpeedCameraPoint]

    public init(
        version: String = "1.0.0",
        updatedAt: String = "",
        source: String = "seed",
        fixedCameras: [SpeedCameraPoint] = [],
        intervalZones: [IntervalSpeedZone] = [],
        techEnforcement: [SpeedCameraPoint] = []
    ) {
        self.version = version
        self.updatedAt = updatedAt
        self.source = source
        self.fixedCameras = fixedCameras
        self.intervalZones = intervalZones
        self.techEnforcement = techEnforcement
    }
}

public enum AlertSeverity: String, Codable, Sendable {
    case none
    case info
    case caution
    case critical
}

public struct IntervalZoneStatus: Codable, Equatable, Sendable {
    public var zoneId: String
    public var zoneName: String
    public var speedLimitKmh: Int
    public var lengthMeters: Double
    public var traveledMeters: Double
    public var remainingMeters: Double
    public var elapsedSeconds: Double
    public var currentAvgSpeedKmh: Double
    public var suggestedMaxSpeedKmh: Double
    public var remainingTimeBudgetSec: Double
    public var isOverAverageLimit: Bool

    public init(
        zoneId: String,
        zoneName: String,
        speedLimitKmh: Int,
        lengthMeters: Double,
        traveledMeters: Double,
        remainingMeters: Double,
        elapsedSeconds: Double,
        currentAvgSpeedKmh: Double,
        suggestedMaxSpeedKmh: Double,
        remainingTimeBudgetSec: Double,
        isOverAverageLimit: Bool
    ) {
        self.zoneId = zoneId
        self.zoneName = zoneName
        self.speedLimitKmh = speedLimitKmh
        self.lengthMeters = lengthMeters
        self.traveledMeters = remainingMeters >= 0 ? traveledMeters : lengthMeters
        self.remainingMeters = max(0, remainingMeters)
        self.elapsedSeconds = max(0, elapsedSeconds)
        self.currentAvgSpeedKmh = max(0, currentAvgSpeedKmh)
        self.suggestedMaxSpeedKmh = max(0, suggestedMaxSpeedKmh)
        self.remainingTimeBudgetSec = remainingTimeBudgetSec
        self.isOverAverageLimit = isOverAverageLimit
    }

    public var progressFraction: Double {
        guard lengthMeters > 0 else { return 0 }
        return min(1.0, max(0.0, traveledMeters / lengthMeters))
    }
}

public struct EnforcementAlertState: Codable, Equatable, Sendable {
    public var nearestCamera: SpeedCameraPoint?
    public var distanceToNearestMeters: Double?
    public var roadElevationMatchWarning: Bool
    public var activeInterval: IntervalZoneStatus?
    public var severity: AlertSeverity
    public var spokenHintZH: String?

    public init(
        nearestCamera: SpeedCameraPoint? = nil,
        distanceToNearestMeters: Double? = nil,
        roadElevationMatchWarning: Bool = false,
        activeInterval: IntervalZoneStatus? = nil,
        severity: AlertSeverity = .none,
        spokenHintZH: String? = nil
    ) {
        self.nearestCamera = nearestCamera
        self.distanceToNearestMeters = distanceToNearestMeters
        self.roadElevationMatchWarning = roadElevationMatchWarning
        self.activeInterval = activeInterval
        self.severity = severity
        self.spokenHintZH = spokenHintZH
    }
}
