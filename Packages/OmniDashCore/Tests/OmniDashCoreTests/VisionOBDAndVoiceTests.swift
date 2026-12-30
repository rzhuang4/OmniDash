import XCTest
@testable import OmniDashCore

final class VisionOBDAndVoiceTests: XCTestCase {
    func testRFDETRPostProcessorSigmoidAndTaiwanThresholds() {
        let processor = RFDETRPostProcessor(classNamesFromMetadata: ["background", "person", "bicycle", "car", "motorcycle"])
        // 2 queries, 5 classes
        let boxes: [Float] = [
            0.50, 0.60, 0.20, 0.30, // motorcycle
            0.20, 0.50, 0.15, 0.25  // car
        ]
        // Query 0: motorcycle logit = -0.3 -> sigmoid ≈ 0.425 (passes Taiwan 0.38 threshold!)
        // Query 1: car logit = -0.3 -> sigmoid ≈ 0.425 (below car 0.45 threshold!)
        let logits: [Float] = [
            -5.0, -5.0, -5.0, -5.0, -0.3,
            -5.0, -5.0, -5.0, -0.3, -5.0
        ]
        let dets = processor.decode(boxesCxCyWH: boxes, labelLogits: logits, numQueries: 2, numClasses: 5)
        XCTAssertEqual(dets.count, 1)
        XCTAssertEqual(dets.first?.objectClass, .motorcycle)
        XCTAssertEqual(dets.first?.box.midX ?? 0, 0.50, accuracy: 0.001)
    }

    func testDMSFatigueAndDistraction() {
        let dms = DMSFatigueCalculator()
        let closedEye: [Point2D] = [
            Point2D(x: 0.0, y: 0.5),
            Point2D(x: 0.3, y: 0.52),
            Point2D(x: 0.7, y: 0.52),
            Point2D(x: 1.0, y: 0.5),
            Point2D(x: 0.7, y: 0.48),
            Point2D(x: 0.3, y: 0.48)
        ]
        let openEye: [Point2D] = [
            Point2D(x: 0.0, y: 0.5),
            Point2D(x: 0.3, y: 0.68),
            Point2D(x: 0.7, y: 0.68),
            Point2D(x: 1.0, y: 0.5),
            Point2D(x: 0.7, y: 0.32),
            Point2D(x: 0.3, y: 0.32)
        ]
        let neutralMouth: [Point2D] = [
            Point2D(x: 0.0, y: 0.5),
            Point2D(x: 0.5, y: 0.55),
            Point2D(x: 1.0, y: 0.5),
            Point2D(x: 0.5, y: 0.45)
        ]

        // Parked should stay alert even with closed eyes
        let parked = dms.update(
            leftEye6: closedEye, rightEye6: closedEye, innerMouth: neutralMouth,
            headPitchDeg: 0, headYawDeg: 0, egoSpeedKmh: 0, timestamp: 0
        )
        XCTAssertEqual(parked.fatigueLevel, .alert)

        // Driving eyes closed >= 1.5s -> drowsyWarning, >= 2.2s -> criticalAlert
        _ = dms.update(leftEye6: closedEye, rightEye6: closedEye, innerMouth: neutralMouth, headPitchDeg: 0, headYawDeg: 0, egoSpeedKmh: 60, timestamp: 10.0)
        let warn = dms.update(leftEye6: closedEye, rightEye6: closedEye, innerMouth: neutralMouth, headPitchDeg: 0, headYawDeg: 0, egoSpeedKmh: 60, timestamp: 11.7)
        XCTAssertEqual(warn.fatigueLevel, .drowsyWarning)
        let crit = dms.update(leftEye6: closedEye, rightEye6: closedEye, innerMouth: neutralMouth, headPitchDeg: 0, headYawDeg: 0, egoSpeedKmh: 60, timestamp: 12.4)
        XCTAssertEqual(crit.fatigueLevel, .criticalAlert)

        // Head-down distraction
        _ = dms.update(leftEye6: openEye, rightEye6: openEye, innerMouth: neutralMouth, headPitchDeg: -28, headYawDeg: 0, egoSpeedKmh: 50, timestamp: 20.0)
        let distracted = dms.update(leftEye6: openEye, rightEye6: openEye, innerMouth: neutralMouth, headPitchDeg: -28, headYawDeg: 0, egoSpeedKmh: 50, timestamp: 22.3)
        XCTAssertEqual(distracted.fatigueLevel, .distractedWarning)
        XCTAssertTrue(distracted.isDistracted)
    }

    func testAirGestureSwipeAndPinch() {
        let classifier = AirGestureClassifier()
        // Swipe left from 0.72 -> 0.40 in 0.25s
        XCTAssertNil(classifier.update(palmCenter: Point2D(x: 0.72, y: 0.5), thumbTip: nil, indexTip: nil, areFingersExtended: true, timestamp: 0.0))
        let swipe = classifier.update(palmCenter: Point2D(x: 0.40, y: 0.51), thumbTip: nil, indexTip: nil, areFingersExtended: true, timestamp: 0.25)
        XCTAssertEqual(swipe, .swipeLeft)

        // Pinch volume increase
        XCTAssertNil(classifier.update(palmCenter: Point2D(x: 0.5, y: 0.5), thumbTip: Point2D(x: 0.5, y: 0.5), indexTip: Point2D(x: 0.54, y: 0.5), areFingersExtended: false, timestamp: 1.5))
        let pinch = classifier.update(palmCenter: Point2D(x: 0.5, y: 0.5), thumbTip: Point2D(x: 0.5, y: 0.5), indexTip: Point2D(x: 0.59, y: 0.5), areFingersExtended: false, timestamp: 1.65)
        if case .pinchVolume(let delta) = pinch {
            XCTAssertGreaterThan(delta, 0)
        } else {
            XCTFail("Expected pinchVolume event, got \(String(describing: pinch))")
        }
    }

    func testLaneDeviationWarningTurnSignalGating() {
        let calc = LaneDeviationCalculator()
        let warn = calc.evaluate(leftBoundaryMeters: -0.60, rightBoundaryMeters: 2.90, egoSpeedKmh: 70, turnSignal: .off, confidence: 0.9)
        XCTAssertEqual(warn.departureStatus, .leftWarning)

        let suppressed = calc.evaluate(leftBoundaryMeters: -0.60, rightBoundaryMeters: 2.90, egoSpeedKmh: 70, turnSignal: .left, confidence: 0.9)
        XCTAssertEqual(suppressed.departureStatus, .centered)
    }

    func testELM327ProtocolAndDTCKnowledgeBase() {
        XCTAssertEqual(ELM327Protocol.parseRPM("410C1AF8>"), 1726.0)
        XCTAssertEqual(ELM327Protocol.parseSpeedKmh("41 0D 3C"), 60.0)
        XCTAssertEqual(ELM327Protocol.parseCoolantTempC("410582"), 90.0)
        XCTAssertEqual(ELM327Protocol.parseBatteryVoltage("12.8V\r>"), 12.8)
        XCTAssertEqual(ELM327Protocol.parseDTCCodes("43030101710000"), ["P0301", "P0171"])
        XCTAssertTrue(DTCKnowledgeBaseTW.lookup("P0301").titleZH.contains("失火"))
        XCTAssertGreaterThanOrEqual(DTCKnowledgeBaseTW.entries.count, 50)
    }

    func testVoiceCommandRouterZH() {
        XCTAssertEqual(VoiceCommandRouter.parse("幫我切換成鏡像 HUD"), .switchDisplayMode(.mirrorHUD))
        XCTAssertEqual(VoiceCommandRouter.parse("黑屏省電"), .switchDisplayMode(.oledBlackScreen))
        XCTAssertEqual(VoiceCommandRouter.parse("儲存影片"), .saveDriveVideo)
        XCTAssertEqual(VoiceCommandRouter.parse("切下一首"), .nextTrack)
        XCTAssertEqual(VoiceCommandRouter.parse("目前區間均速多少"), .queryIntervalSpeed)
        XCTAssertEqual(VoiceCommandRouter.parse("導航到台北101"), .navigateTo(query: "台北101"))
        XCTAssertEqual(VoiceCommandRouter.parse("檢查故障碼"), .diagnoseDTC)
    }
}
