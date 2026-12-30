import Foundation

public struct EstimatedGroundPosition: Equatable, Sendable {
    public let xMeters: Double
    public let zMeters: Double
    public let usedLiDAR: Bool

    public init(xMeters: Double, zMeters: Double, usedLiDAR: Bool) {
        self.xMeters = xMeters
        self.zMeters = zMeters
        self.usedLiDAR = usedLiDAR
    }
}

/// Estimates 3D ground-plane coordinates `(x, z)` from a normalized 2D bounding box
/// using pinhole ground-plane projection, class-width prior fallback, and optional LiDAR fusion.
public struct MonocularDistanceEstimator: Sendable {
    public var calibration: CameraCalibration

    public init(calibration: CameraCalibration = CameraCalibration()) {
        self.calibration = calibration
    }

    public func estimate(
        box: NormalizedRect,
        objectClass: DetectedObjectClass,
        lidarDepthMeters: Double? = nil,
        cameraPitchOffsetDeg: Double? = nil
    ) -> EstimatedGroundPosition {
        let vFovRad = calibration.verticalFovDeg * .pi / 180.0
        let hFovRad = calibration.horizontalFovDeg * .pi / 180.0
        let pitchRad = (cameraPitchOffsetDeg ?? calibration.pitchOffsetDeg) * .pi / 180.0

        // Focal lengths in normalized image coordinates (0...1)
        let fy = 0.5 / tan(vFovRad * 0.5)
        let fx = 0.5 / tan(hFovRad * 0.5)

        // Contact point on the ground plane is bottom-center of bounding box
        let clampedBottomY = min(calibration.bonnetLineNormalizedY, max(0.01, box.maxY))
        let dy = clampedBottomY - 0.5
        let angleBelowCenter = atan2(dy, fy)
        let depressionAngle = angleBelowCenter + pitchRad

        let groundZ: Double
        if depressionAngle > 0.018 {
            // Distance from camera to ground contact point along optical forward axis
            let rawCameraZ = calibration.heightMeters / tan(depressionAngle)
            groundZ = max(0.5, min(140.0, rawCameraZ))
        } else {
            // Near or above horizon: rely on class width prior
            groundZ = estimateDepthFromWidthPrior(box: box, objectClass: objectClass, fx: fx)
        }

        // Width-prior estimate stabilizes long-range monocular jitter
        let priorZ = estimateDepthFromWidthPrior(box: box, objectClass: objectClass, fx: fx)
        var fusedCameraZ: Double
        if groundZ > 35.0 {
            let alpha = min(0.75, (groundZ - 35.0) / 50.0)
            fusedCameraZ = groundZ * (1.0 - alpha) + priorZ * alpha
        } else {
            fusedCameraZ = groundZ
        }

        // Fuse high-confidence short-range LiDAR depth (0.5m ... 5.0m) on iPhone 14 Pro Max
        var usedLiDAR = false
        if let lidar = lidarDepthMeters, lidar >= 0.5, lidar <= 5.0 {
            let lidarWeight = 0.80
            fusedCameraZ = lidar * lidarWeight + fusedCameraZ * (1.0 - lidarWeight)
            usedLiDAR = true
        }

        // Lateral offset from image center
        let dx = box.midX - 0.5
        let lateralX = (dx / fx) * fusedCameraZ

        // Convert camera-relative Z to bumper-relative Z
        let bumperZ = max(0.2, fusedCameraZ - calibration.bumperOffsetMeters)
        return EstimatedGroundPosition(
            xMeters: lateralX,
            zMeters: bumperZ,
            usedLiDAR: usedLiDAR
        )
    }

    private func estimateDepthFromWidthPrior(
        box: NormalizedRect,
        objectClass: DetectedObjectClass,
        fx: Double
    ) -> Double {
        let normWidth = max(0.008, box.width)
        let rawZ = (objectClass.priorWidthMeters * fx) / normWidth
        return max(1.0, min(150.0, rawZ))
    }
}
