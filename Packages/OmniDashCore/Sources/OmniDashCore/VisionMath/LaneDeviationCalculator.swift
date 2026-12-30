import Foundation

/// Evaluates lane center offset from left/right boundary estimates and emits
/// speed- and turn-signal-gated Lane Departure Warnings (LDW).
public struct LaneDeviationCalculator: Sendable {
    public var minimumWarningSpeedKmh: Double = 45.0
    public var departureMarginMeters: Double = 0.85
    public var minimumConfidence: Double = 0.35

    public init() {}

    public func evaluate(
        leftBoundaryMeters: Double?,
        rightBoundaryMeters: Double?,
        egoSpeedKmh: Double,
        turnSignal: TurnSignalState,
        confidence: Double
    ) -> LaneDetectionState {
        guard confidence >= minimumConfidence else {
            return LaneDetectionState(departureStatus: .unavailable, confidence: confidence)
        }

        let defaultHalfWidth = 1.75
        let left = leftBoundaryMeters ?? (rightBoundaryMeters.map { $0 - 3.5 } ?? -defaultHalfWidth)
        let right = rightBoundaryMeters ?? (leftBoundaryMeters.map { $0 + 3.5 } ?? defaultHalfWidth)
        let width = max(2.2, min(5.0, right - left))

        guard egoSpeedKmh >= minimumWarningSpeedKmh else {
            return LaneDetectionState(
                leftOffsetMeters: left,
                rightOffsetMeters: right,
                laneWidthMeters: width,
                departureStatus: .centered,
                confidence: confidence
            )
        }

        // Half vehicle width ≈ 0.92m; trigger when boundary closes within margin
        var status: LaneDepartureStatus = .centered
        if abs(left) < departureMarginMeters && turnSignal != .left && turnSignal != .hazard {
            status = .leftWarning
        } else if abs(right) < departureMarginMeters && turnSignal != .right && turnSignal != .hazard {
            status = .rightWarning
        }

        return LaneDetectionState(
            leftOffsetMeters: left,
            rightOffsetMeters: right,
            laneWidthMeters: width,
            departureStatus: status,
            confidence: confidence
        )
    }

    /// Fits simple linear offset `x = a * y + b` from normalized IPM pixel samples (`0...1` width).
    public static func fitLaneBoundaryMeters(
        samplesNormalizedX: [Double],
        pixelsWidthMeters: Double = 7.0
    ) -> Double? {
        guard samplesNormalizedX.count >= 3 else { return nil }
        let avgNormX = samplesNormalizedX.reduce(0.0, +) / Double(samplesNormalizedX.count)
        return (avgNormX - 0.5) * pixelsWidthMeters
    }
}
