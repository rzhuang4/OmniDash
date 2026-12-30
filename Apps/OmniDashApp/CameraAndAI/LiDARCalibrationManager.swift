import Foundation
import AVFoundation
import CoreMotion
import CoreVideo
import OmniDashCore

/// Runs a brief 3-second single-camera LiDAR + IMU pitch calibration on iPhone 14 Pro Max
/// to measure windshield camera height and horizon pitch automatically.
final class LiDARCalibrationManager: NSObject, AVCaptureDepthDataOutputDelegate {
    struct CalibrationResult {
        let heightMeters: Double
        let pitchOffsetDeg: Double
        let sampleCount: Int
    }

    private let session = AVCaptureSession()
    private let motionManager = CMMotionManager()
    private let queue = DispatchQueue(label: "com.omnidash.lidar.calibration")
    private var depthSamples: [Double] = []
    private var pitchSamples: [Double] = []
    private var completion: ((Result<CalibrationResult, Error>) -> Void)?

    var isLiDARAvailable: Bool {
        AVCaptureDevice.default(.builtInLiDARDepthCamera, for: .video, position: .back) != nil
    }

    enum CalibrationError: LocalizedError {
        case lidarUnavailable
        case insufficientSamples

        var errorDescription: String? {
            switch self {
            case .lidarUnavailable:
                return "此裝置無 LiDAR 掃描儀，請改用手動拉桿校準。"
            case .insufficientSamples:
                return "LiDAR 取樣不足，請確保前方 1–5 公尺光線充足且無遮擋。"
            }
        }
    }

    func runQuickCalibration(durationSec: Double = 3.0, completion: @escaping (Result<CalibrationResult, Error>) -> Void) {
        self.completion = completion
        depthSamples.removeAll()
        pitchSamples.removeAll()

        guard let device = AVCaptureDevice.default(.builtInLiDARDepthCamera, for: .video, position: .back) else {
            completion(.failure(CalibrationError.lidarUnavailable))
            return
        }

        queue.async { [weak self] in
            guard let self else { return }
            self.session.beginConfiguration()
            self.session.inputs.forEach { self.session.removeInput($0) }
            self.session.outputs.forEach { self.session.removeOutput($0) }

            guard let input = try? AVCaptureDeviceInput(device: device),
                  self.session.canAddInput(input) else {
                self.session.commitConfiguration()
                DispatchQueue.main.async {
                    completion(.failure(CalibrationError.lidarUnavailable))
                }
                return
            }
            self.session.addInput(input)

            let depthOutput = AVCaptureDepthDataOutput()
            depthOutput.isFilteringEnabled = true
            depthOutput.setDelegate(self, callbackQueue: self.queue)
            guard self.session.canAddOutput(depthOutput) else {
                self.session.commitConfiguration()
                DispatchQueue.main.async {
                    completion(.failure(CalibrationError.lidarUnavailable))
                }
                return
            }
            self.session.addOutput(depthOutput)
            self.session.commitConfiguration()
            self.session.startRunning()

            if self.motionManager.isDeviceMotionAvailable {
                self.motionManager.deviceMotionUpdateInterval = 0.05
                self.motionManager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
                    guard let self, let attitude = motion?.attitude else { return }
                    // Convert device landscape pitch relative to level horizon
                    let pitchDeg = attitude.roll * 180.0 / .pi
                    let clampedOffset = max(-15.0, min(15.0, pitchDeg - 90.0))
                    self.pitchSamples.append(clampedOffset)
                }
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + durationSec) { [weak self] in
                self?.finishCalibration()
            }
        }
    }

    private func finishCalibration() {
        queue.async { [weak self] in
            guard let self else { return }
            self.session.stopRunning()
            self.motionManager.stopDeviceMotionUpdates()

            let validDepths = self.depthSamples.filter { $0 >= 0.6 && $0 <= 5.0 }
            let avgPitch = self.pitchSamples.isEmpty ? 0.0 : self.pitchSamples.reduce(0, +) / Double(self.pitchSamples.count)

            guard !validDepths.isEmpty else {
                DispatchQueue.main.async {
                    self.completion?(.failure(CalibrationError.insufficientSamples))
                }
                return
            }

            // Median depth of ground patch estimates approximate mounting elevation ratio
            let sorted = validDepths.sorted()
            let medianDist = sorted[sorted.count / 2]
            let depressionRad = max(0.18, (22.0 + avgPitch) * .pi / 180.0)
            let estHeight = max(0.95, min(2.10, medianDist * sin(depressionRad)))

            let result = CalibrationResult(
                heightMeters: estHeight,
                pitchOffsetDeg: avgPitch,
                sampleCount: validDepths.count
            )
            DispatchQueue.main.async {
                self.completion?(.success(result))
            }
        }
    }

    func depthDataOutput(
        _ output: AVCaptureDepthDataOutput,
        didOutput depthData: AVDepthData,
        timestamp: CMTime,
        connection: AVCaptureConnection
    ) {
        let converted = depthData.converting(toDepthDataType: kCVPixelFormatType_DepthFloat32)
        let buffer = converted.depthDataMap
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }

        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return }
        let floatsPerRow = CVPixelBufferGetBytesPerRow(buffer) / MemoryLayout<Float32>.stride
        let ptr = base.assumingMemoryBound(to: Float32.self)

        // Sample lower-center road patch (rows 65%-85%, cols 40%-60%)
        let rStart = Int(Double(height) * 0.65)
        let rEnd = Int(Double(height) * 0.85)
        let cStart = Int(Double(width) * 0.40)
        let cEnd = Int(Double(width) * 0.60)
        var patch: [Float32] = []
        for r in stride(from: rStart, to: rEnd, by: 2) {
            for c in stride(from: cStart, to: cEnd, by: 2) {
                let d = ptr[r * floatsPerRow + c]
                if d.isFinite && d > 0.5 && d < 5.0 {
                    patch.append(d)
                }
            }
        }
        if !patch.isEmpty {
            patch.sort()
            depthSamples.append(Double(patch[patch.count / 2]))
        }
    }
}
