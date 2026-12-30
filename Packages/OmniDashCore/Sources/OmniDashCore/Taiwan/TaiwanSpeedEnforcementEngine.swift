import Foundation

/// High-speed O(1) spatial-grid Taiwan enforcement engine supporting:
/// - Fixed speed cameras (固定測速) with heading-cone & elevation filtering
/// - Technology enforcement (科技執法)
/// - Interval speed zones (區間測速) state machine with live average speed & safe target speed
public final class TaiwanSpeedEnforcementEngine {
    private struct GridKey: Hashable {
        let latBucket: Int
        let lonBucket: Int
    }

    private struct ActiveIntervalState {
        let zone: IntervalSpeedZone
        let entryTime: TimeInterval
        var traveledMeters: Double
        var lastLat: Double
        var lastLon: Double
    }

    private let cellSizeDeg: Double = 0.01 // ~1.1 km buckets
    private var cameraGrid: [GridKey: [SpeedCameraPoint]] = [:]
    private var intervalZones: [IntervalSpeedZone] = []
    private var activeInterval: ActiveIntervalState?

    public var alertRadiusMeters: Double = 650.0
    public var headingToleranceDeg: Double = 65.0
    public var intervalGateRadiusMeters: Double = 55.0

    public init(database: TaiwanEnforcementDatabase = TaiwanEnforcementDatabase()) {
        load(database: database)
    }

    public func load(database: TaiwanEnforcementDatabase) {
        cameraGrid.removeAll()
        let allPoints = database.fixedCameras + database.techEnforcement
        for point in allPoints {
            let key = gridKey(lat: point.latitude, lon: point.longitude)
            cameraGrid[key, default: []].append(point)
        }
        intervalZones = database.intervalZones
        activeInterval = nil
    }

    public func resetActiveInterval() {
        activeInterval = nil
    }

    public func update(
        latitude: Double,
        longitude: Double,
        speedKmh: Double,
        courseDeg: Double,
        elevationClass: RoadElevationClass,
        timestamp: TimeInterval
    ) -> EnforcementAlertState {
        let nearby = queryNearbyPoints(latitude: latitude, longitude: longitude, radiusMeters: alertRadiusMeters)

        var bestCamera: SpeedCameraPoint?
        var bestScore: Double = .greatestFiniteMagnitude
        var bestDistance: Double = .greatestFiniteMagnitude
        var elevationMismatch = false

        for cam in nearby {
            let dist = Self.haversineMeters(lat1: latitude, lon1: longitude, lat2: cam.latitude, lon2: cam.longitude)
            guard dist <= alertRadiusMeters else { continue }

            // Check heading alignment to avoid oncoming lane false alarms
            if !cam.isBidirectional, let camBearing = cam.bearingDeg {
                let diff = Self.angleDifferenceDeg(courseDeg, camBearing)
                if diff > headingToleranceDeg { continue }
            }

            // Bearing from ego to camera: ignore cameras already passed (> 100° behind)
            if speedKmh > 10.0 {
                let bearingToCam = Self.bearingDeg(lat1: latitude, lon1: longitude, lat2: cam.latitude, lon2: cam.longitude)
                let aheadDiff = Self.angleDifferenceDeg(courseDeg, bearingToCam)
                if aheadDiff > 100.0 && dist > 35.0 { continue }
            }

            // Apply penalty when elevated/surface classification conflicts
            let isMismatch = (elevationClass == .elevated && !cam.isElevated) || (elevationClass == .surface && cam.isElevated)
            let score = isMismatch ? dist + 220.0 : dist
            if score < bestScore {
                bestScore = score
                bestCamera = cam
                bestDistance = dist
                elevationMismatch = isMismatch
            }
        }

        // Update Taiwan interval speed (區間測速) state machine
        let intervalStatus = updateIntervalZones(
            latitude: latitude,
            longitude: longitude,
            speedKmh: speedKmh,
            courseDeg: courseDeg,
            elevationClass: elevationClass,
            timestamp: timestamp
        )

        // Compute severity & zh-TW spoken hint
        var severity: AlertSeverity = .none
        var hint: String?

        if let interval = intervalStatus {
            if interval.isOverAverageLimit {
                severity = .critical
                hint = String(format: "區間測速均速超速，目前 %.0f，建議降至 %.0f 以下", interval.currentAvgSpeedKmh, max(20, interval.suggestedMaxSpeedKmh))
            } else if speedKmh > Double(interval.speedLimitKmh) + 3.0 {
                severity = .caution
                hint = String(format: "區間測速路段限速 %d，目前均速 %.0f", interval.speedLimitKmh, interval.currentAvgSpeedKmh)
            } else {
                severity = .info
            }
        } else if let cam = bestCamera, bestDistance <= 500.0 {
            let overLimit = cam.speedLimitKmh > 0 && speedKmh > Double(cam.speedLimitKmh) + 3.0
            if overLimit && bestDistance <= 350.0 {
                severity = .critical
                hint = "前方 \(Int(bestDistance)) 公尺\(cam.kind.displayNameZH)，限速 \(cam.speedLimitKmh)，請減速"
            } else if bestDistance <= 420.0 && !elevationMismatch {
                severity = .caution
                let limitText = cam.speedLimitKmh > 0 ? "，限速 \(cam.speedLimitKmh)" : ""
                hint = "前方 \(Int(bestDistance)) 公尺\(cam.kind.displayNameZH)\(limitText)"
            } else {
                severity = .info
            }
        }

        return EnforcementAlertState(
            nearestCamera: bestCamera,
            distanceToNearestMeters: bestCamera != nil ? bestDistance : nil,
            roadElevationMatchWarning: elevationMismatch,
            activeInterval: intervalStatus,
            severity: severity,
            spokenHintZH: hint
        )
    }

    private func updateIntervalZones(
        latitude: Double,
        longitude: Double,
        speedKmh: Double,
        courseDeg: Double,
        elevationClass: RoadElevationClass,
        timestamp: TimeInterval
    ) -> IntervalZoneStatus? {
        if var state = activeInterval {
            let stepDist = Self.haversineMeters(
                lat1: state.lastLat, lon1: state.lastLon,
                lat2: latitude, lon2: longitude
            )
            state.traveledMeters += stepDist
            state.lastLat = latitude
            state.lastLon = longitude

            let distToEnd = Self.haversineMeters(
                lat1: latitude, lon1: longitude,
                lat2: state.zone.endLat, lon2: state.zone.endLon
            )
            let elapsed = max(0.1, timestamp - state.entryTime)

            // Exit if end gate reached or exceeded corridor distance substantially
            if distToEnd <= intervalGateRadiusMeters || state.traveledMeters > state.zone.lengthMeters * 1.35 {
                activeInterval = nil
                return nil
            }

            activeInterval = state
            let effectiveTraveled = min(state.zone.lengthMeters, max(state.traveledMeters, state.zone.lengthMeters - distToEnd))
            let remaining = max(0.0, state.zone.lengthMeters - effectiveTraveled)
            let avgSpeedKmh = (effectiveTraveled / elapsed) * 3.6
            let limitMps = Double(state.zone.speedLimitKmh) / 3.6
            let totalAllowedSec = state.zone.lengthMeters / max(1.0, limitMps)
            let remainingBudgetSec = totalAllowedSec - elapsed
            let suggestedKmh: Double
            if remainingBudgetSec > 1.0 {
                suggestedKmh = min(Double(state.zone.speedLimitKmh) + 5.0, (remaining / remainingBudgetSec) * 3.6)
            } else {
                // Already over total time budget: advise safely below speed limit
                suggestedKmh = Double(max(20, state.zone.speedLimitKmh - 10))
            }

            return IntervalZoneStatus(
                zoneId: state.zone.id,
                zoneName: state.zone.name,
                speedLimitKmh: state.zone.speedLimitKmh,
                lengthMeters: state.zone.lengthMeters,
                traveledMeters: effectiveTraveled,
                remainingMeters: remaining,
                elapsedSeconds: elapsed,
                currentAvgSpeedKmh: avgSpeedKmh,
                suggestedMaxSpeedKmh: max(0.0, suggestedKmh),
                remainingTimeBudgetSec: remainingBudgetSec,
                isOverAverageLimit: avgSpeedKmh > Double(state.zone.speedLimitKmh)
            )
        }

        // Check if entering any interval zone start gate
        for zone in intervalZones {
            let distToStart = Self.haversineMeters(
                lat1: latitude, lon1: longitude,
                lat2: zone.startLat, lon2: zone.startLon
            )
            guard distToStart <= intervalGateRadiusMeters else { continue }
            let headingDiff = Self.angleDifferenceDeg(courseDeg, zone.bearingDeg)
            guard headingDiff <= headingToleranceDeg || speedKmh < 8.0 else { continue }
            if elevationClass == .elevated && !zone.isElevated { continue }

            activeInterval = ActiveIntervalState(
                zone: zone,
                entryTime: timestamp,
                traveledMeters: 0.0,
                lastLat: latitude,
                lastLon: longitude
            )
            let limitMps = Double(zone.speedLimitKmh) / 3.6
            return IntervalZoneStatus(
                zoneId: zone.id,
                zoneName: zone.name,
                speedLimitKmh: zone.speedLimitKmh,
                lengthMeters: zone.lengthMeters,
                traveledMeters: 0.0,
                remainingMeters: zone.lengthMeters,
                elapsedSeconds: 0.0,
                currentAvgSpeedKmh: speedKmh,
                suggestedMaxSpeedKmh: Double(zone.speedLimitKmh),
                remainingTimeBudgetSec: zone.lengthMeters / max(1.0, limitMps),
                isOverAverageLimit: false
            )
        }

        return nil
    }

    private func queryNearbyPoints(latitude: Double, longitude: Double, radiusMeters: Double) -> [SpeedCameraPoint] {
        let cellSpan = max(1, Int(ceil((radiusMeters / 111_000.0) / cellSizeDeg)))
        let center = gridKey(lat: latitude, lon: longitude)
        var results: [SpeedCameraPoint] = []
        for dLat in -cellSpan...cellSpan {
            for dLon in -cellSpan...cellSpan {
                let key = GridKey(latBucket: center.latBucket + dLat, lonBucket: center.lonBucket + dLon)
                if let pts = cameraGrid[key] {
                    results.append(contentsOf: pts)
                }
            }
        }
        return results
    }

    private func gridKey(lat: Double, lon: Double) -> GridKey {
        GridKey(
            latBucket: Int(floor(lat / cellSizeDeg)),
            lonBucket: Int(floor(lon / cellSizeDeg))
        )
    }

    public static func haversineMeters(lat1: Double, lon1: Double, lat2: Double, lon2: Double) -> Double {
        let r = 6_371_000.0
        let dLat = (lat2 - lat1) * .pi / 180.0
        let dLon = (lon2 - lon1) * .pi / 180.0
        let p1 = lat1 * .pi / 180.0
        let p2 = lat2 * .pi / 180.0
        let a = sin(dLat * 0.5) * sin(dLat * 0.5)
            + cos(p1) * cos(p2) * sin(dLon * 0.5) * sin(dLon * 0.5)
        let c = 2.0 * atan2(sqrt(a), sqrt(max(0.0, 1.0 - a)))
        return r * c
    }

    public static func bearingDeg(lat1: Double, lon1: Double, lat2: Double, lon2: Double) -> Double {
        let p1 = lat1 * .pi / 180.0
        let p2 = lat2 * .pi / 180.0
        let dLon = (lon2 - lon1) * .pi / 180.0
        let y = sin(dLon) * cos(p2)
        let x = cos(p1) * sin(p2) - sin(p1) * cos(p2) * cos(dLon)
        var deg = atan2(y, x) * 180.0 / .pi
        if deg < 0 { deg += 360.0 }
        return deg
    }

    public static func angleDifferenceDeg(_ a: Double, _ b: Double) -> Double {
        var diff = (a - b).truncatingRemainder(dividingBy: 360.0)
        if diff < -180.0 { diff += 360.0 }
        if diff > 180.0 { diff -= 360.0 }
        return abs(diff)
    }
}
