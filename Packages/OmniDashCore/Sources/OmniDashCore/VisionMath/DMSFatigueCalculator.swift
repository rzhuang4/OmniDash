import Foundation

public struct Point2D: Equatable, Sendable {
    public let x: Double
    public let y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public func distance(to other: Point2D) -> Double {
        hypot(x - other.x, y - other.y)
    }
}

/// Computes Driver Monitoring System (DMS) fatigue and distraction states from
/// front-camera facial landmarks (Eye Aspect Ratio, Mouth Aspect Ratio, head pose).
public final class DMSFatigueCalculator {
    public var eyeClosedEarThreshold: Double = 0.21
    public var yawnMarThreshold: Double = 0.62
    public var drowsyCloseDurationSec: Double = 1.5
    public var criticalCloseDurationSec: Double = 2.2
    public var distractionAnglePitchDownDeg: Double = -20.0
    public var distractionAngleYawDeg: Double = 32.0
    public var distractionDurationSec: Double = 2.0
    public var activeSpeedThresholdKmh: Double = 15.0

    private var closedEyeStart: TimeInterval?
    private var distractedStart: TimeInterval?
    private var lastYawnEnd: TimeInterval = -1000
    private var isCurrentlyYawning: Bool = false
    private var yawnTimestamps: [TimeInterval] = []

    public init() {}

    public func reset() {
        closedEyeStart = nil
        distractedStart = nil
        isCurrentlyYawning = false
        yawnTimestamps.removeAll()
        lastYawnEnd = -1000
    }

    public func update(
        leftEye6: [Point2D],
        rightEye6: [Point2D],
        innerMouth: [Point2D],
        headPitchDeg: Double,
        headYawDeg: Double,
        egoSpeedKmh: Double,
        timestamp: TimeInterval
    ) -> DMSState {
        let earLeft = Self.eyeAspectRatio(leftEye6)
        let earRight = Self.eyeAspectRatio(rightEye6)
        let avgEar = (earLeft + earRight) * 0.5
        let mar = Self.mouthAspectRatio(innerMouth)

        // Purge yawns older than 60 seconds
        yawnTimestamps.removeAll { timestamp - $0 > 60.0 }

        // Gate fatigue alerts to active driving so parked drivers aren't nagged
        guard egoSpeedKmh >= activeSpeedThresholdKmh else {
            closedEyeStart = nil
            distractedStart = nil
            isCurrentlyYawning = false
            return DMSState(
                ear: avgEar,
                mar: mar,
                headPitchDeg: headPitchDeg,
                headYawDeg: headYawDeg,
                fatigueLevel: .alert,
                closedEyeDurationSec: 0,
                yawnCountLastMinute: yawnTimestamps.count,
                isDistracted: false
            )
        }

        // Sustained eye closure tracking
        let closedDuration: Double
        if avgEar < eyeClosedEarThreshold {
            if let start = closedEyeStart {
                closedDuration = max(0.0, timestamp - start)
            } else {
                closedEyeStart = timestamp
                closedDuration = 0.0
            }
        } else {
            closedEyeStart = nil
            closedDuration = 0.0
        }

        // Yawn detection (hysteresis debounce)
        if mar > yawnMarThreshold {
            isCurrentlyYawning = true
        } else if isCurrentlyYawning {
            isCurrentlyYawning = false
            if timestamp - lastYawnEnd > 3.5 {
                yawnTimestamps.append(timestamp)
                lastYawnEnd = timestamp
            }
        }

        // Head pose distraction tracking (looking down at phone or turned far away)
        let lookingAway = (headPitchDeg < distractionAnglePitchDownDeg) || (abs(headYawDeg) > distractionAngleYawDeg)
        let distractedDuration: Double
        if lookingAway {
            if let start = distractedStart {
                distractedDuration = max(0.0, timestamp - start)
            } else {
                distractedStart = timestamp
                distractedDuration = 0.0
            }
        } else {
            distractedStart = nil
            distractedDuration = 0.0
        }

        let isDistracted = distractedDuration >= distractionDurationSec
        let level: FatigueLevel
        if closedDuration >= criticalCloseDurationSec {
            level = .criticalAlert
        } else if closedDuration >= drowsyCloseDurationSec {
            level = .drowsyWarning
        } else if isDistracted {
            level = .distractedWarning
        } else if yawnTimestamps.count >= 2 {
            level = .mildFatigue
        } else {
            level = .alert
        }

        return DMSState(
            ear: avgEar,
            mar: mar,
            headPitchDeg: headPitchDeg,
            headYawDeg: headYawDeg,
            fatigueLevel: level,
            closedEyeDurationSec: closedDuration,
            yawnCountLastMinute: yawnTimestamps.count,
            isDistracted: isDistracted
        )
    }

    /// Standard Soukupová & Čech 6-point Eye Aspect Ratio.
    public static func eyeAspectRatio(_ pts: [Point2D]) -> Double {
        guard pts.count >= 6 else { return 0.30 }
        let v1 = pts[1].distance(to: pts[5])
        let v2 = pts[2].distance(to: pts[4])
        let h = pts[0].distance(to: pts[3])
        guard h > 1e-6 else { return 0.30 }
        return (v1 + v2) / (2.0 * h)
    }

    /// Mouth Aspect Ratio using outer/inner lip height over horizontal mouth width.
    /// Expects 4+ ordered points (left, top, right, bottom) or 6/8-point polygon.
    public static func mouthAspectRatio(_ pts: [Point2D]) -> Double {
        guard pts.count >= 4 else { return 0.10 }
        let minX = pts.map(\.x).min() ?? 0
        let maxX = pts.map(\.x).max() ?? 1
        let minY = pts.map(\.y).min() ?? 0
        let maxY = pts.map(\.y).max() ?? 0
        let width = maxX - minX
        let height = maxY - minY
        guard width > 1e-6 else { return 0.10 }
        return height / width
    }
}
