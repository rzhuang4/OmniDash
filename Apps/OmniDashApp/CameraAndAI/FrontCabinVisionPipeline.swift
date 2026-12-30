import Foundation
import Vision
import CoreVideo
import OmniDashCore

/// Runs Apple Vision face landmarks (DMS fatigue/distraction) and hand pose (Air Gestures)
/// simultaneously on the front VGA camera stream.
final class FrontCabinVisionPipeline {
    private let visionQueue = DispatchQueue(label: "com.omnidash.front.vision", qos: .userInitiated)
    private let dmsCalculator = DMSFatigueCalculator()
    private let gestureClassifier = AirGestureClassifier()
    private var isBusy = false

    func reset() {
        dmsCalculator.reset()
        gestureClassifier.reset()
    }

    func processFrontFrame(
        _ pixelBuffer: CVPixelBuffer,
        timestamp: TimeInterval,
        egoSpeedKmh: Double,
        onDMS: @escaping (DMSState) -> Void,
        onGesture: @escaping (AirGestureEvent) -> Void
    ) {
        guard !isBusy else { return }
        isBusy = true

        visionQueue.async { [weak self] in
            guard let self else { return }
            defer { self.isBusy = false }

            let faceRequest = VNDetectFaceLandmarksRequest()
            let handRequest = VNDetectHumanHandPoseRequest()
            handRequest.maximumHandCount = 1

            let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])
            do {
                try handler.perform([faceRequest, handRequest])
            } catch {
                return
            }

            // 1. DMS fatigue & head pose analysis
            if let face = faceRequest.results?.first, let landmarks = face.landmarks {
                let leftEye = self.sample6Points(landmarks.leftEye)
                let rightEye = self.sample6Points(landmarks.rightEye)
                let mouth = landmarks.innerLips?.normalizedPoints.map { Point2D(x: Double($0.x), y: Double($0.y)) } ?? []

                let yawDeg = (face.yaw?.doubleValue ?? 0.0) * 180.0 / .pi
                let pitchDeg = (face.pitch?.doubleValue ?? 0.0) * 180.0 / .pi

                let state = self.dmsCalculator.update(
                    leftEye6: leftEye,
                    rightEye6: rightEye,
                    innerMouth: mouth,
                    headPitchDeg: pitchDeg,
                    headYawDeg: yawDeg,
                    egoSpeedKmh: egoSpeedKmh,
                    timestamp: timestamp
                )
                onDMS(state)
            }

            // 2. Contactless Air Gestures (swipe left/right, pinch volume, open palm hold)
            if let hand = handRequest.results?.first {
                guard
                    let wrist = try? hand.recognizedPoint(.wrist), wrist.confidence > 0.35,
                    let middleMCP = try? hand.recognizedPoint(.middleMCP), middleMCP.confidence > 0.35
                else { return }

                let palm = Point2D(
                    x: Double((wrist.location.x + middleMCP.location.x) * 0.5),
                    y: Double((wrist.location.y + middleMCP.location.y) * 0.5)
                )
                let thumbTipPt: Point2D? = (try? hand.recognizedPoint(.thumbTip)).flatMap {
                    $0.confidence > 0.4 ? Point2D(x: Double($0.location.x), y: Double($0.location.y)) : nil
                }
                let indexTipPt: Point2D? = (try? hand.recognizedPoint(.indexTip)).flatMap {
                    $0.confidence > 0.4 ? Point2D(x: Double($0.location.x), y: Double($0.location.y)) : nil
                }

                let indexExtended = self.isFingerExtended(hand: hand, tip: .indexTip, mcp: .indexMCP)
                let middleExtended = self.isFingerExtended(hand: hand, tip: .middleTip, mcp: .middleMCP)
                let ringExtended = self.isFingerExtended(hand: hand, tip: .ringTip, mcp: .ringMCP)
                let extended = indexExtended && middleExtended && ringExtended

                if let gesture = self.gestureClassifier.update(
                    palmCenter: palm,
                    thumbTip: thumbTipPt,
                    indexTip: indexTipPt,
                    areFingersExtended: extended,
                    timestamp: timestamp
                ) {
                    onGesture(gesture)
                }
            }
        }
    }

    private func sample6Points(_ region: VNFaceLandmarkRegion2D?) -> [Point2D] {
        guard let pts = region?.normalizedPoints, pts.count >= 6 else { return [] }
        if pts.count == 6 {
            return pts.map { Point2D(x: Double($0.x), y: Double($0.y)) }
        }
        // Resample evenly around the eye contour into 6 points (Soukupová & Čech ordering)
        let indices = [0, pts.count / 6, (pts.count * 2) / 6, pts.count / 2, (pts.count * 4) / 6, (pts.count * 5) / 6]
        return indices.map { idx in
            let p = pts[min(idx, pts.count - 1)]
            return Point2D(x: Double(p.x), y: Double(p.y))
        }
    }

    private func isFingerExtended(
        hand: VNHumanHandPoseObservation,
        tip: VNHumanHandPoseObservation.JointName,
        mcp: VNHumanHandPoseObservation.JointName
    ) -> Bool {
        guard
            let t = try? hand.recognizedPoint(tip), t.confidence > 0.35,
            let m = try? hand.recognizedPoint(mcp), m.confidence > 0.35
        else { return false }
        return (t.location.y - m.location.y) > 0.08
    }
}
