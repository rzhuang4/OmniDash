import XCTest
@testable import OmniDashCore

final class GeometryAndTaiwanTests: XCTestCase {
    func testMonocularDistanceProjectionAndLiDARFusion() {
        let cal = CameraCalibration(
            heightMeters: 1.25,
            bonnetLineNormalizedY: 0.85,
            verticalFovDeg: 45.0,
            horizontalFovDeg: 69.0,
            pitchOffsetDeg: 0.0,
            bumperOffsetMeters: 1.6
        )
        let estimator = MonocularDistanceEstimator(calibration: cal)

        // Close vehicle lower on frame
        let closeBox = NormalizedRect(x: 0.35, y: 0.45, width: 0.30, height: 0.32)
        let closeEst = estimator.estimate(box: closeBox, objectClass: .car)
        XCTAssertLessThan(closeEst.zMeters, 8.0)
        XCTAssertGreaterThan(closeEst.zMeters, 1.0)
        XCTAssertFalse(closeEst.usedLiDAR)

        // LiDAR short-range fusion overrides noisy monocular estimate
        let fusedEst = estimator.estimate(box: closeBox, objectClass: .car, lidarDepthMeters: 3.2)
        XCTAssertTrue(fusedEst.usedLiDAR)
        XCTAssertGreaterThan(fusedEst.zMeters, 1.0)
        XCTAssertLessThan(fusedEst.zMeters, 4.0)

        // Far vehicle higher toward horizon
        let farBox = NormalizedRect(x: 0.46, y: 0.49, width: 0.08, height: 0.06)
        let farEst = estimator.estimate(box: farBox, objectClass: .car)
        XCTAssertGreaterThan(farEst.zMeters, closeEst.zMeters)
    }

    func testTrackerFCWAndMotorcycleCutIn() {
        let tracker = MultiObjectTracker()
        let box1 = NormalizedRect(x: 0.45, y: 0.50, width: 0.10, height: 0.10)

        // Approaching car causing FCW
        _ = tracker.update(
            detections: [ObjectDetectionCandidate(objectClass: .car, confidence: 0.9, box: box1, xMeters: 0.0, zMeters: 18.0)],
            timestamp: 0.0, egoSpeedKmh: 60.0
        )
        let out2 = tracker.update(
            detections: [ObjectDetectionCandidate(objectClass: .car, confidence: 0.9, box: box1, xMeters: 0.0, zMeters: 14.5)],
            timestamp: 0.2, egoSpeedKmh: 60.0
        )
        XCTAssertNotNil(out2.events.nearestTtcSeconds)
        XCTAssertTrue(out2.events.forwardCollisionWarning)

        // Taiwan motorcycle cutting sharply inward from right lane
        tracker.reset()
        let motoBox = NormalizedRect(x: 0.65, y: 0.55, width: 0.07, height: 0.12)
        _ = tracker.update(
            detections: [ObjectDetectionCandidate(objectClass: .motorcycle, confidence: 0.72, box: motoBox, xMeters: 2.0, zMeters: 8.5)],
            timestamp: 1.0, egoSpeedKmh: 35.0
        )
        let moto2 = tracker.update(
            detections: [ObjectDetectionCandidate(objectClass: .motorcycle, confidence: 0.74, box: motoBox, xMeters: 1.4, zMeters: 8.2)],
            timestamp: 1.2, egoSpeedKmh: 35.0
        )
        XCTAssertTrue(moto2.events.motorcycleCutInWarning)
    }

    func testTrackerLeadMoveOffAndGreenLight() {
        let tracker = MultiObjectTracker()
        let leadBox = NormalizedRect(x: 0.42, y: 0.48, width: 0.16, height: 0.14)
        let lightBox = NormalizedRect(x: 0.48, y: 0.22, width: 0.03, height: 0.07)

        _ = tracker.update(
            detections: [
                ObjectDetectionCandidate(objectClass: .car, confidence: 0.9, box: leadBox, xMeters: 0.0, zMeters: 5.0),
                ObjectDetectionCandidate(objectClass: .trafficLight, confidence: 0.8, box: lightBox, xMeters: 0.0, zMeters: 20.0, trafficLightColor: .red)
            ],
            timestamp: 0.0, egoSpeedKmh: 0.0
        )
        _ = tracker.update(
            detections: [
                ObjectDetectionCandidate(objectClass: .car, confidence: 0.9, box: leadBox, xMeters: 0.0, zMeters: 5.1),
                ObjectDetectionCandidate(objectClass: .trafficLight, confidence: 0.8, box: lightBox, xMeters: 0.0, zMeters: 20.0, trafficLightColor: .red)
            ],
            timestamp: 1.0, egoSpeedKmh: 0.0
        )
        let moved = tracker.update(
            detections: [
                ObjectDetectionCandidate(objectClass: .car, confidence: 0.9, box: leadBox, xMeters: 0.0, zMeters: 8.5),
                ObjectDetectionCandidate(objectClass: .trafficLight, confidence: 0.85, box: lightBox, xMeters: 0.0, zMeters: 20.0, trafficLightColor: .green)
            ],
            timestamp: 2.2, egoSpeedKmh: 0.0
        )
        XCTAssertTrue(moved.events.greenLightAhead)
        XCTAssertTrue(moved.events.leadVehicleMovedOff)
    }

    func testTaiwanFixedAndIntervalSpeedStateMachine() {
        let fixed = SpeedCameraPoint(
            id: "FX-1",
            kind: .fixedSpeed,
            city: "台北市",
            address: "市民大道測試點",
            latitude: 25.0450,
            longitude: 121.5650,
            speedLimitKmh: 60,
            bearingDeg: 0.0,
            isBidirectional: false,
            isElevated: true
        )
        // ~1000m north-south straight interval zone (limit 60 km/h -> 60s allowed)
        let zone = IntervalSpeedZone(
            id: "IV-1",
            name: "測試區間測速",
            city: "新北市",
            startLat: 25.0000,
            startLon: 121.5000,
            endLat: 25.0090,
            endLon: 121.5000,
            lengthMeters: 1000.0,
            speedLimitKmh: 60,
            bearingDeg: 0.0,
            isElevated: false
        )
        let engine = TaiwanSpeedEnforcementEngine(
            database: TaiwanEnforcementDatabase(fixedCameras: [fixed], intervalZones: [zone])
        )

        // Heading north toward fixed elevated camera from south
        let alertElevated = engine.update(
            latitude: 25.0425, longitude: 121.5650, speedKmh: 72, courseDeg: 0.0, elevationClass: .elevated, timestamp: 100
        )
        XCTAssertEqual(alertElevated.nearestCamera?.id, "FX-1")
        XCTAssertFalse(alertElevated.roadElevationMatchWarning)
        XCTAssertEqual(alertElevated.severity, .critical)

        // Opposite heading should filter out unidirectional camera
        let alertOpposite = engine.update(
            latitude: 25.0425, longitude: 121.5650, speedKmh: 72, courseDeg: 180.0, elevationClass: .elevated, timestamp: 101
        )
        XCTAssertNil(alertOpposite.nearestCamera)

        // Enter interval zone
        let enter = engine.update(
            latitude: 25.0000, longitude: 121.5000, speedKmh: 80, courseDeg: 0.0, elevationClass: .surface, timestamp: 200
        )
        XCTAssertNotNil(enter.activeInterval)
        XCTAssertEqual(enter.activeInterval?.zoneId, "IV-1")

        // Halfway (≈500m) in 20 seconds -> avg ≈ 90 km/h > 60 limit!
        let mid = engine.update(
            latitude: 25.0045, longitude: 121.5000, speedKmh: 90, courseDeg: 0.0, elevationClass: .surface, timestamp: 220
        )
        XCTAssertNotNil(mid.activeInterval)
        XCTAssertTrue(mid.activeInterval?.isOverAverageLimit ?? false)
        XCTAssertGreaterThan(mid.activeInterval?.currentAvgSpeedKmh ?? 0, 80.0)
        XCTAssertLessThan(mid.activeInterval?.suggestedMaxSpeedKmh ?? 99, 55.0)
        XCTAssertEqual(mid.severity, .critical)

        // Exit at end gate
        let exit = engine.update(
            latitude: 25.0090, longitude: 121.5000, speedKmh: 50, courseDeg: 0.0, elevationClass: .surface, timestamp: 265
        )
        XCTAssertNil(exit.activeInterval)
    }

    func testElevationRoadClassifier() {
        let classifier = ElevationRoadClassifier()
        XCTAssertEqual(classifier.update(relativeAltitudeMeters: 0.0, deltaDistanceMeters: 0, osmIsElevatedBridge: false), .surface)
        XCTAssertEqual(classifier.update(relativeAltitudeMeters: 3.0, deltaDistanceMeters: 80, osmIsElevatedBridge: false), .surface)
        XCTAssertEqual(classifier.update(relativeAltitudeMeters: 7.5, deltaDistanceMeters: 80, osmIsElevatedBridge: false), .elevated)
        XCTAssertEqual(classifier.update(relativeAltitudeMeters: 7.8, deltaDistanceMeters: 100, osmIsElevatedBridge: false), .elevated)
        XCTAssertEqual(classifier.update(relativeAltitudeMeters: 1.0, deltaDistanceMeters: 150, osmIsElevatedBridge: false), .surface)
    }

    func testSolarCalculatorTaipei() {
        let iso = ISO8601DateFormatter()
        let noonTaipei = iso.date(from: "2026-06-21T04:00:00Z")! // 12:00 TST
        let midnightTaipei = iso.date(from: "2026-06-21T16:00:00Z")! // 00:00 TST
        XCTAssertEqual(SolarCalculator.period(latitude: 25.0330, longitude: 121.5654, date: noonTaipei), .day)
        XCTAssertEqual(SolarCalculator.period(latitude: 25.0330, longitude: 121.5654, date: midnightTaipei), .night)
    }
}
