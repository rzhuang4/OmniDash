import Foundation

public enum CockpitDisplayMode: String, Codable, CaseIterable, Sendable {
    case standard3D
    case mirrorHUD
    case oledBlackScreen
    case fullMap
    case sentryMode
    case parkedEntertainment

    public var displayNameZH: String {
        switch self {
        case .standard3D: return "3D 座艙"
        case .mirrorHUD: return "鏡像 HUD"
        case .oledBlackScreen: return "OLED 黑屏"
        case .fullMap: return "全螢幕地圖"
        case .sentryMode: return "哨兵模式"
        case .parkedEntertainment: return "停車娛樂"
        }
    }
}

public enum DeviceRole: String, Codable, CaseIterable, Sendable {
    case standalone
    case sensorHost
    case displayClient

    public var displayNameZH: String {
        switch self {
        case .standalone: return "單機全能 (iPhone)"
        case .sensorHost: return "雙機感測端 (前擋手機)"
        case .displayClient: return "雙機顯示端 (平板主螢幕)"
        }
    }
}

public enum ThermalTier: String, Codable, CaseIterable, Sendable {
    case nominal
    case fair
    case serious
    case critical

    public var targetRFDETRFps: Int {
        switch self {
        case .nominal: return 15
        case .fair: return 10
        case .serious: return 5
        case .critical: return 0
        }
    }

    public var targetFrontCabinFps: Int {
        switch self {
        case .nominal: return 10
        case .fair: return 6
        case .serious: return 0
        case .critical: return 0
        }
    }

    public var enablesFrontCamera: Bool {
        targetFrontCabinFps > 0
    }

    public var recommendsBlackScreen: Bool {
        self == .serious || self == .critical
    }

    public var displayNameZH: String {
        switch self {
        case .nominal: return "正常"
        case .fair: return "微溫 (10fps)"
        case .serious: return "高溫節流 (5fps)"
        case .critical: return "過熱保護"
        }
    }
}

public enum SolarPeriod: String, Codable, Sendable {
    case day
    case twilight
    case night
}

public struct TripRecord: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var label: String
    public var distanceKm: Double
    public var durationSeconds: Double
    public var maxSpeedKmh: Double
    public var startDate: Date

    public init(
        id: String = UUID().uuidString,
        label: String,
        distanceKm: Double = 0,
        durationSeconds: Double = 0,
        maxSpeedKmh: Double = 0,
        startDate: Date = Date()
    ) {
        self.id = id
        self.label = label
        self.distanceKm = distanceKm
        self.durationSeconds = durationSeconds
        self.maxSpeedKmh = maxSpeedKmh
        self.startDate = startDate
    }

    public var avgSpeedKmh: Double {
        guard durationSeconds > 1.0 else { return 0 }
        return distanceKm / (durationSeconds / 3600.0)
    }
}

public struct MaintenanceItem: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var titleZH: String
    public var intervalKm: Double
    public var lastServiceOdometerKm: Double

    public init(
        id: String = UUID().uuidString,
        titleZH: String,
        intervalKm: Double,
        lastServiceOdometerKm: Double
    ) {
        self.id = id
        self.titleZH = titleZH
        self.intervalKm = intervalKm
        self.lastServiceOdometerKm = lastServiceOdometerKm
    }

    public func remainingKm(currentOdometerKm: Double) -> Double {
        return (lastServiceOdometerKm + intervalKm) - currentOdometerKm
    }

    public func isDueSoon(currentOdometerKm: Double) -> Bool {
        return remainingKm(currentOdometerKm: currentOdometerKm) <= 500.0
    }
}

public enum AccelerationPhase: String, Codable, Sendable {
    case armed
    case running
    case finished
}

public struct AccelerationRunState: Codable, Equatable, Sendable {
    public var phase: AccelerationPhase
    public var targetKmh: Double
    public var elapsedSeconds: Double
    public var bestSeconds: Double?
    public var zeroToSixtyMphSeconds: Double?

    public init(
        phase: AccelerationPhase = .armed,
        targetKmh: Double = 100.0,
        elapsedSeconds: Double = 0.0,
        bestSeconds: Double? = nil,
        zeroToSixtyMphSeconds: Double? = nil
    ) {
        self.phase = phase
        self.targetKmh = targetKmh
        self.elapsedSeconds = elapsedSeconds
        self.bestSeconds = bestSeconds
        self.zeroToSixtyMphSeconds = zeroToSixtyMphSeconds
    }
}

public struct CameraCalibration: Codable, Equatable, Sendable {
    public var heightMeters: Double
    public var bonnetLineNormalizedY: Double
    public var verticalFovDeg: Double
    public var horizontalFovDeg: Double
    public var pitchOffsetDeg: Double
    public var bumperOffsetMeters: Double

    public init(
        heightMeters: Double = 1.25,
        bonnetLineNormalizedY: Double = 0.84,
        verticalFovDeg: Double = 45.0,
        horizontalFovDeg: Double = 69.0,
        pitchOffsetDeg: Double = 0.0,
        bumperOffsetMeters: Double = 1.6
    ) {
        self.heightMeters = heightMeters
        self.bonnetLineNormalizedY = bonnetLineNormalizedY
        self.verticalFovDeg = verticalFovDeg
        self.horizontalFovDeg = horizontalFovDeg
        self.pitchOffsetDeg = pitchOffsetDeg
        self.bumperOffsetMeters = bumperOffsetMeters
    }
}
