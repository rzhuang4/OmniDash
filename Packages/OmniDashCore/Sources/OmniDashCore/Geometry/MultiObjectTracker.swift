import Foundation

public struct ObjectDetectionCandidate: Equatable, Sendable {
    public let objectClass: DetectedObjectClass
    public let confidence: Float
    public let box: NormalizedRect
    public let xMeters: Double
    public let zMeters: Double
    public let trafficLightColor: TrafficLightColor

    public init(
        objectClass: DetectedObjectClass,
        confidence: Float,
        box: NormalizedRect,
        xMeters: Double,
        zMeters: Double,
        trafficLightColor: TrafficLightColor = .unknown
    ) {
        self.objectClass = objectClass
        self.confidence = confidence
        self.box = box
        self.xMeters = xMeters
        self.zMeters = zMeters
        self.trafficLightColor = trafficLightColor
    }
}

public struct TrackerEvents: Equatable, Sendable {
    public let forwardCollisionWarning: Bool
    public let nearestTtcSeconds: Double?
    public let leadVehicleMovedOff: Bool
    public let motorcycleCutInWarning: Bool
    public let cutInObjectId: Int?
    public let greenLightAhead: Bool

    public init(
        forwardCollisionWarning: Bool = false,
        nearestTtcSeconds: Double? = nil,
        leadVehicleMovedOff: Bool = false,
        motorcycleCutInWarning: Bool = false,
        cutInObjectId: Int? = nil,
        greenLightAhead: Bool = false
    ) {
        self.forwardCollisionWarning = forwardCollisionWarning
        self.nearestTtcSeconds = nearestTtcSeconds
        self.leadVehicleMovedOff = leadVehicleMovedOff
        self.motorcycleCutInWarning = motorcycleCutInWarning
        self.cutInObjectId = cutInObjectId
        self.greenLightAhead = greenLightAhead
    }
}

public struct TrackerOutput: Equatable, Sendable {
    public let objects: [TrackedRoadObject]
    public let events: TrackerEvents

    public init(objects: [TrackedRoadObject], events: TrackerEvents) {
        self.objects = objects
        self.events = events
    }
}

/// Multi-object tracker using IoU + 3D proximity association with alpha-beta smoothing.
/// Emits Forward Collision Warning (TTC), lead-car move-off, green-light chime, and
/// Taiwan motorcycle lane-splitting cut-in alerts.
public final class MultiObjectTracker {
    private struct TrackState {
        var id: Int
        var objectClass: DetectedObjectClass
        var x: Double
        var z: Double
        var vx: Double
        var vz: Double
        var box: NormalizedRect
        var confidence: Float
        var trafficLightColor: TrafficLightColor
        var ageFrames: Int
        var missedFrames: Int
        var lastTimestamp: TimeInterval
    }

    private var tracks: [TrackState] = []
    private var nextId: Int = 1
    private var previousLeadId: Int?
    private var previousLeadZ: Double?
    private var leadWasStopped: Bool = false
    private var previousLightWasRed: Bool = false
    private var lastGreenAlertTime: TimeInterval = -1000
    private var lastMoveOffAlertTime: TimeInterval = -1000

    public var maxMissedFrames: Int = 5
    public var alphaPosition: Double = 0.65
    public var betaVelocity: Double = 0.25

    public init() {}

    public func reset() {
        tracks.removeAll()
        nextId = 1
        previousLeadId = nil
        previousLeadZ = nil
        leadWasStopped = false
        previousLightWasRed = false
        lastGreenAlertTime = -1000
        lastMoveOffAlertTime = -1000
    }

    public func update(
        detections: [ObjectDetectionCandidate],
        timestamp: TimeInterval,
        egoSpeedKmh: Double
    ) -> TrackerOutput {
        var matchedTrackIndices = Set<Int>()
        var matchedDetectionIndices = Set<Int>()

        // Build candidate match pairs sorted by composite score (IoU + 3D distance)
        var pairs: [(trackIdx: Int, detIdx: Int, score: Double)] = []
        for (ti, track) in tracks.enumerated() {
            for (di, det) in detections.enumerated() {
                guard track.objectClass == det.objectClass else { continue }
                let iou = track.box.intersectionOverUnion(with: det.box)
                let dt = max(0.016, min(0.5, timestamp - track.lastTimestamp))
                let predX = track.x + track.vx * dt
                let predZ = track.z + track.vz * dt
                let dist3D = hypot(predX - det.xMeters, predZ - det.zMeters)
                guard iou >= 0.15 || dist3D <= 4.5 else { continue }
                let distScore = max(0.0, 1.0 - dist3D / 6.0)
                let score = iou * 0.6 + distScore * 0.4
                pairs.append((ti, di, score))
            }
        }
        pairs.sort { $0.score > $1.score }

        for pair in pairs {
            if matchedTrackIndices.contains(pair.trackIdx) || matchedDetectionIndices.contains(pair.detIdx) {
                continue
            }
            matchedTrackIndices.insert(pair.trackIdx)
            matchedDetectionIndices.insert(pair.detIdx)

            let det = detections[pair.detIdx]
            var track = tracks[pair.trackIdx]
            let dt = max(0.016, min(0.5, timestamp - track.lastTimestamp))

            let predX = track.x + track.vx * dt
            let predZ = track.z + track.vz * dt
            let resX = det.xMeters - predX
            let resZ = det.zMeters - predZ

            let velocityGain = (track.ageFrames == 1) ? 0.75 : betaVelocity
            track.x = predX + alphaPosition * resX
            track.z = max(0.2, predZ + alphaPosition * resZ)
            track.vx = clamp(track.vx + (velocityGain / dt) * resX, lo: -25.0, hi: 25.0)
            track.vz = clamp(track.vz + (velocityGain / dt) * resZ, lo: -55.0, hi: 55.0)
            track.box = det.box
            track.confidence = det.confidence
            if det.trafficLightColor != .unknown {
                track.trafficLightColor = det.trafficLightColor
            }
            track.ageFrames += 1
            track.missedFrames = 0
            track.lastTimestamp = timestamp
            tracks[pair.trackIdx] = track
        }

        // Age unmatched tracks and purge expired
        for idx in tracks.indices where !matchedTrackIndices.contains(idx) {
            tracks[idx].missedFrames += 1
        }
        tracks.removeAll { $0.missedFrames > maxMissedFrames }

        // Create new tracks for unmatched detections
        for (di, det) in detections.enumerated() where !matchedDetectionIndices.contains(di) {
            let newTrack = TrackState(
                id: nextId,
                objectClass: det.objectClass,
                x: det.xMeters,
                z: det.zMeters,
                vx: 0.0,
                vz: 0.0,
                box: det.box,
                confidence: det.confidence,
                trafficLightColor: det.trafficLightColor,
                ageFrames: 1,
                missedFrames: 0,
                lastTimestamp: timestamp
            )
            nextId += 1
            tracks.append(newTrack)
        }

        // Emit tracked objects and compute safety alerts
        var outputObjects: [TrackedRoadObject] = []
        var fcw = false
        var minTtc: Double?
        var cutInWarning = false
        var cutInId: Int?

        var nearestLead: TrackState?
        var sawRedLight = false
        var sawGreenLight = false

        for track in tracks {
            var ttc: Double?
            if track.objectClass.isVehicle || track.objectClass == .person {
                // Approaching ego vehicle means vz < -0.5 m/s (distance shrinking)
                if abs(track.x) < 1.85 && track.z > 0.3 && track.vz < -0.8 {
                    let computedTtc = track.z / (-track.vz)
                    if computedTtc <= 10.0 {
                        ttc = computedTtc
                        if minTtc == nil || computedTtc < (minTtc ?? 99.0) {
                            minTtc = computedTtc
                        }
                        if egoSpeedKmh >= 18.0 && computedTtc <= 2.4 && track.z <= 45.0 {
                            fcw = true
                        }
                    }
                }
            }

            // Taiwan motorcycle lane-splitting / cut-in risk:
            // Scooter within 18m ahead, laterally converging quickly toward ego lane center.
            var isCutIn = false
            if track.objectClass == .motorcycle && track.z > 0.5 && track.z <= 18.0 {
                let absX = abs(track.x)
                let movingInward = (track.x > 0.4 && track.vx < -0.75) || (track.x < -0.4 && track.vx > 0.75)
                if (absX < 2.2 && movingInward) || (absX < 1.35 && track.z < 9.0 && egoSpeedKmh >= 8.0) {
                    isCutIn = true
                    cutInWarning = true
                    if cutInId == nil {
                        cutInId = track.id
                    }
                }
            }

            if track.objectClass.isVehicle && abs(track.x) < 1.65 && track.z > 1.0 && track.z < 25.0 {
                if nearestLead == nil || track.z < (nearestLead?.z ?? 999.0) {
                    nearestLead = track
                }
            }

            if track.objectClass == .trafficLight && track.z < 65.0 {
                if track.trafficLightColor == .red {
                    sawRedLight = true
                } else if track.trafficLightColor == .green {
                    sawGreenLight = true
                }
            }

            outputObjects.append(
                TrackedRoadObject(
                    id: track.id,
                    objectClass: track.objectClass,
                    xMeters: track.x,
                    zMeters: track.z,
                    vxMps: track.vx,
                    vzMps: track.vz,
                    confidence: track.confidence,
                    boundingBoxNormalized: track.box,
                    trafficLightColor: track.trafficLightColor,
                    ttcSeconds: ttc,
                    isCutInRisk: isCutIn
                )
            )
        }

        // Detect lead-car move-off while ego is stopped
        var leadMovedOff = false
        if egoSpeedKmh < 3.0, let lead = nearestLead {
            if previousLeadId == lead.id, let prevZ = previousLeadZ {
                if leadWasStopped && (lead.z - prevZ) > 1.2 && (timestamp - lastMoveOffAlertTime) > 8.0 {
                    leadMovedOff = true
                    lastMoveOffAlertTime = timestamp
                    leadWasStopped = false
                } else if abs(lead.vz) < 0.45 && lead.z < 12.0 {
                    leadWasStopped = true
                }
            } else {
                previousLeadId = lead.id
                previousLeadZ = lead.z
                leadWasStopped = lead.z < 10.0
            }
            if !leadMovedOff && previousLeadId == lead.id {
                // Keep initial baseline while stopped until it pulls away
                if let prevZ = previousLeadZ, lead.z < prevZ {
                    previousLeadZ = lead.z
                }
            }
        } else {
            previousLeadId = nearestLead?.id
            previousLeadZ = nearestLead?.z
            leadWasStopped = false
        }

        // Detect red -> green traffic light transition while ego is stopped
        var greenChime = false
        if egoSpeedKmh < 3.0 {
            if previousLightWasRed && sawGreenLight && !sawRedLight && (timestamp - lastGreenAlertTime) > 6.0 {
                greenChime = true
                lastGreenAlertTime = timestamp
            }
            if sawRedLight {
                previousLightWasRed = true
            } else if sawGreenLight {
                previousLightWasRed = false
            }
        } else {
            previousLightWasRed = false
        }

        outputObjects.sort { $0.zMeters < $1.zMeters }
        return TrackerOutput(
            objects: outputObjects,
            events: TrackerEvents(
                forwardCollisionWarning: fcw,
                nearestTtcSeconds: minTtc,
                leadVehicleMovedOff: leadMovedOff,
                motorcycleCutInWarning: cutInWarning,
                cutInObjectId: cutInId,
                greenLightAhead: greenChime
            )
        )
    }

    private func clamp(_ value: Double, lo: Double, hi: Double) -> Double {
        min(hi, max(lo, value))
    }
}
