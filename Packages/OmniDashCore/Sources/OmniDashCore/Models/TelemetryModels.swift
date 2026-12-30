import Foundation

public enum DetectedObjectClass: String, Codable, CaseIterable, Sendable {
    case person
    case bicycle
    case car
    case motorcycle
    case bus
    case truck
    case trafficLight
    case stopSign

    public var displayNameZH: String {
        switch self {
        case .person: return "行人"
        case .bicycle: return "腳踏車"
        case .car: return "汽車"
        case .motorcycle: return "機車"
        case .bus: return "公車"
        case .truck: return "貨車"
        case .trafficLight: return "紅綠燈"
        case .stopSign: return "停標誌"
        }
    }

    public var priorWidthMeters: Double {
        switch self {
        case .person: return 0.55
        case .bicycle: return 0.65
        case .car: return 1.85
        case .motorcycle: return 0.78
        case .bus: return 2.55
        case .truck: return 2.45
        case .trafficLight: return 0.38
        case .stopSign: return 0.75
        }
    }

    public var priorHeightMeters: Double {
        switch self {
        case .person: return 1.70
        case .bicycle: return 1.55
        case .car: return 1.52
        case .motorcycle: return 1.35
        case .bus: return 3.20
        case .truck: return 3.10
        case .trafficLight: return 0.90
        case .stopSign: return 0.75
        }
    }

    public var defaultConfidenceThreshold: Float {
        switch self {
        case .motorcycle, .person, .trafficLight, .bicycle:
            return 0.38
        case .car, .bus, .truck, .stopSign:
            return 0.45
        }
    }

    public var isVehicle: Bool {
        switch self {
        case .car, .motorcycle, .bus, .truck, .bicycle:
            return true
        case .person, .trafficLight, .stopSign:
            return false
        }
    }
}

public enum TrafficLightColor: String, Codable, Sendable {
    case red
    case yellow
    case green
    case unknown
}

public struct NormalizedRect: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var minX: Double { x }
    public var maxX: Double { x + width }
    public var minY: Double { y }
    public var maxY: Double { y + height }
    public var midX: Double { x + width * 0.5 }
    public var midY: Double { y + height * 0.5 }
    public var area: Double { max(0.0, width) * max(0.0, height) }

    public func intersectionOverUnion(with other: NormalizedRect) -> Double {
        let ix0 = max(minX, other.minX)
        let iy0 = max(minY, other.minY)
        let ix1 = min(maxX, other.maxX)
        let iy1 = min(maxY, other.maxY)
        let interArea = max(0.0, ix1 - ix0) * max(0.0, iy1 - iy0)
        let unionArea = area + other.area - interArea
        guard unionArea > 1e-6 else { return 0.0 }
        return interArea / unionArea
    }
}

public struct TrackedRoadObject: Codable, Equatable, Identifiable, Sendable {
    public var id: Int
    public var objectClass: DetectedObjectClass
    public var xMeters: Double
    public var zMeters: Double
    public var vxMps: Double
    public var vzMps: Double
    public var confidence: Float
    public var boundingBoxNormalized: NormalizedRect
    public var trafficLightColor: TrafficLightColor
    public var ttcSeconds: Double?
    public var isCutInRisk: Bool

    public init(
        id: Int,
        objectClass: DetectedObjectClass,
        xMeters: Double,
        zMeters: Double,
        vxMps: Double = 0,
        vzMps: Double = 0,
        confidence: Float,
        boundingBoxNormalized: NormalizedRect,
        trafficLightColor: TrafficLightColor = .unknown,
        ttcSeconds: Double? = nil,
        isCutInRisk: Bool = false
    ) {
        self.id = id
        self.objectClass = objectClass
        self.xMeters = xMeters
        self.zMeters = zMeters
        self.vxMps = vxMps
        self.vzMps = vzMps
        self.confidence = confidence
        self.boundingBoxNormalized = boundingBoxNormalized
        self.trafficLightColor = trafficLightColor
        self.ttcSeconds = ttcSeconds
        self.isCutInRisk = isCutInRisk
    }
}

public struct RoadPolylinePoint: Codable, Equatable, Sendable {
    public var lateralMeters: Double
    public var forwardMeters: Double

    public init(lateralMeters: Double, forwardMeters: Double) {
        self.lateralMeters = lateralMeters
        self.forwardMeters = forwardMeters
    }
}

public struct RoadLaneGeometry: Codable, Equatable, Sendable {
    public var laneCount: Int
    public var speedLimitKmh: Int
    public var roadName: String
    public var isElevatedBridge: Bool
    public var curvature: Double
    public var polylineOffsets: [RoadPolylinePoint]

    public init(
        laneCount: Int = 2,
        speedLimitKmh: Int = 50,
        roadName: String = "一般道路",
        isElevatedBridge: Bool = false,
        curvature: Double = 0.0,
        polylineOffsets: [RoadPolylinePoint] = []
    ) {
        self.laneCount = max(1, laneCount)
        self.speedLimitKmh = max(10, speedLimitKmh)
        self.roadName = roadName
        self.isElevatedBridge = isElevatedBridge
        self.curvature = curvature
        self.polylineOffsets = polylineOffsets
    }
}

public enum LaneDepartureStatus: String, Codable, Sendable {
    case centered
    case leftWarning
    case rightWarning
    case unavailable
}

public struct LaneDetectionState: Codable, Equatable, Sendable {
    public var leftOffsetMeters: Double
    public var rightOffsetMeters: Double
    public var laneWidthMeters: Double
    public var departureStatus: LaneDepartureStatus
    public var confidence: Double

    public init(
        leftOffsetMeters: Double = -1.75,
        rightOffsetMeters: Double = 1.75,
        laneWidthMeters: Double = 3.5,
        departureStatus: LaneDepartureStatus = .unavailable,
        confidence: Double = 0.0
    ) {
        self.leftOffsetMeters = leftOffsetMeters
        self.rightOffsetMeters = rightOffsetMeters
        self.laneWidthMeters = laneWidthMeters
        self.departureStatus = departureStatus
        self.confidence = confidence
    }
}

public enum FatigueLevel: String, Codable, Sendable {
    case alert
    case mildFatigue
    case drowsyWarning
    case distractedWarning
    case criticalAlert
}

public struct DMSState: Codable, Equatable, Sendable {
    public var ear: Double
    public var mar: Double
    public var headPitchDeg: Double
    public var headYawDeg: Double
    public var fatigueLevel: FatigueLevel
    public var closedEyeDurationSec: Double
    public var yawnCountLastMinute: Int
    public var isDistracted: Bool

    public init(
        ear: Double = 0.30,
        mar: Double = 0.12,
        headPitchDeg: Double = 0.0,
        headYawDeg: Double = 0.0,
        fatigueLevel: FatigueLevel = .alert,
        closedEyeDurationSec: Double = 0.0,
        yawnCountLastMinute: Int = 0,
        isDistracted: Bool = false
    ) {
        self.ear = ear
        self.mar = mar
        self.headPitchDeg = headPitchDeg
        self.headYawDeg = headYawDeg
        self.fatigueLevel = fatigueLevel
        self.closedEyeDurationSec = closedEyeDurationSec
        self.yawnCountLastMinute = yawnCountLastMinute
        self.isDistracted = isDistracted
    }
}

public struct OBDTelemetry: Codable, Equatable, Sendable {
    public var isConnected: Bool
    public var isSimulated: Bool
    public var rpm: Double
    public var speedKmh: Double
    public var coolantTempC: Double
    public var batteryVoltage: Double
    public var throttlePercent: Double
    public var engineLoadPercent: Double
    public var dtcCodes: [String]

    public init(
        isConnected: Bool = false,
        isSimulated: Bool = false,
        rpm: Double = 0,
        speedKmh: Double = 0,
        coolantTempC: Double = 0,
        batteryVoltage: Double = 0,
        throttlePercent: Double = 0,
        engineLoadPercent: Double = 0,
        dtcCodes: [String] = []
    ) {
        self.isConnected = isConnected
        self.isSimulated = isSimulated
        self.rpm = rpm
        self.speedKmh = speedKmh
        self.coolantTempC = coolantTempC
        self.batteryVoltage = batteryVoltage
        self.throttlePercent = throttlePercent
        self.engineLoadPercent = engineLoadPercent
        self.dtcCodes = dtcCodes
    }
}

public enum TurnSignalState: String, Codable, Sendable {
    case off
    case left
    case right
    case hazard
}

public struct TelemetryPacket: Codable, Equatable, Sendable {
    public var timestamp: TimeInterval
    public var latitude: Double
    public var longitude: Double
    public var altitudeMeters: Double
    public var relativeAltitudeMeters: Double
    public var speedKmh: Double
    public var courseDeg: Double
    public var lateralG: Double
    public var longitudinalG: Double
    public var egoRollDeg: Double
    public var turnSignal: TurnSignalState
    public var objects: [TrackedRoadObject]
    public var roadGeometry: RoadLaneGeometry
    public var laneState: LaneDetectionState
    public var dmsState: DMSState
    public var obd: OBDTelemetry
    public var enforcementAlert: EnforcementAlertState?
    public var thermalLevel: ThermalTier

    public init(
        timestamp: TimeInterval = Date().timeIntervalSince1970,
        latitude: Double = 25.0330,
        longitude: Double = 121.5654,
        altitudeMeters: Double = 10.0,
        relativeAltitudeMeters: Double = 0.0,
        speedKmh: Double = 0.0,
        courseDeg: Double = 0.0,
        lateralG: Double = 0.0,
        longitudinalG: Double = 0.0,
        egoRollDeg: Double = 0.0,
        turnSignal: TurnSignalState = .off,
        objects: [TrackedRoadObject] = [],
        roadGeometry: RoadLaneGeometry = RoadLaneGeometry(),
        laneState: LaneDetectionState = LaneDetectionState(),
        dmsState: DMSState = DMSState(),
        obd: OBDTelemetry = OBDTelemetry(),
        enforcementAlert: EnforcementAlertState? = nil,
        thermalLevel: ThermalTier = .nominal
    ) {
        self.timestamp = timestamp
        self.latitude = latitude
        self.longitude = longitude
        self.altitudeMeters = altitudeMeters
        self.relativeAltitudeMeters = relativeAltitudeMeters
        self.speedKmh = speedKmh
        self.courseDeg = courseDeg
        self.lateralG = lateralG
        self.longitudinalG = longitudinalG
        self.egoRollDeg = egoRollDeg
        self.turnSignal = turnSignal
        self.objects = objects
        self.roadGeometry = roadGeometry
        self.laneState = laneState
        self.dmsState = dmsState
        self.obd = obd
        self.enforcementAlert = enforcementAlert
        self.thermalLevel = thermalLevel
    }
}
