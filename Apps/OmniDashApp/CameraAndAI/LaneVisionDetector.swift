import Foundation
import CoreVideo
import OmniDashCore

/// Lightweight zero-ANE CPU lane-marking detector analyzing the lower perspective road ROI
/// for bright white and yellow lane paint clusters, feeding `LaneDeviationCalculator`.
final class LaneVisionDetector {
    private let calculator = LaneDeviationCalculator()
    private let queue = DispatchQueue(label: "com.omnidash.lane.detector", qos: .utility)
    private var isProcessing = false
    private var lastProcessTime: TimeInterval = 0

    func processFrame(
        _ pixelBuffer: CVPixelBuffer,
        egoSpeedKmh: Double,
        turnSignal: TurnSignalState,
        completion: @escaping (LaneDetectionState) -> Void
    ) {
        let now = CFAbsoluteTimeGetCurrent()
        guard !isProcessing, now - lastProcessTime >= 0.10 else { return }
        isProcessing = true
        lastProcessTime = now

        queue.async { [weak self] in
            guard let self else { return }
            defer { self.isProcessing = false }

            CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

            let width = CVPixelBufferGetWidth(pixelBuffer)
            let height = CVPixelBufferGetHeight(pixelBuffer)
            let bpr = CVPixelBufferGetBytesPerRow(pixelBuffer)
            guard width >= 160, height >= 120, let base = CVPixelBufferGetBaseAddress(pixelBuffer) else {
                completion(LaneDetectionState(departureStatus: .unavailable, confidence: 0))
                return
            }

            let ptr = base.assumingMemoryBound(to: UInt8.self)
            var leftNormSamples: [Double] = []
            var rightNormSamples: [Double] = []

            // Scan 8 horizontal bands in the lower road trapezoid (y: 62% .. 86%)
            let yBands = 8
            for band in 0..<yBands {
                let fracY = 0.62 + (Double(band) / Double(yBands)) * 0.24
                let y = min(height - 1, Int(fracY * Double(height)))

                var leftBestX: Int?
                var leftBestLum = 0
                var rightBestX: Int?
                var rightBestLum = 0

                // Left half (15% .. 48%)
                let lStart = Int(Double(width) * 0.15)
                let lEnd = Int(Double(width) * 0.48)
                for x in stride(from: lStart, to: lEnd, by: 4) {
                    let off = y * bpr + x * 4
                    let b = Int(ptr[off])
                    let g = Int(ptr[off + 1])
                    let r = Int(ptr[off + 2])
                    let isWhite = r > 185 && g > 185 && b > 185
                    let isYellow = r > 175 && g > 145 && b < 110
                    if isWhite || isYellow {
                        let lum = r + g + b
                        if lum > leftBestLum {
                            leftBestLum = lum
                            leftBestX = x
                        }
                    }
                }

                // Right half (52% .. 85%)
                let rStart = Int(Double(width) * 0.52)
                let rEnd = Int(Double(width) * 0.85)
                for x in stride(from: rStart, to: rEnd, by: 4) {
                    let off = y * bpr + x * 4
                    let b = Int(ptr[off])
                    let g = Int(ptr[off + 1])
                    let r = Int(ptr[off + 2])
                    let isWhite = r > 185 && g > 185 && b > 185
                    let isYellow = r > 175 && g > 145 && b < 110
                    if isWhite || isYellow {
                        let lum = r + g + b
                        if lum > rightBestLum {
                            rightBestLum = lum
                            rightBestX = x
                        }
                    }
                }

                if let lx = leftBestX {
                    leftNormSamples.append(Double(lx) / Double(width))
                }
                if let rx = rightBestX {
                    rightNormSamples.append(Double(rx) / Double(width))
                }
            }

            let leftMeters = LaneDeviationCalculator.fitLaneBoundaryMeters(samplesNormalizedX: leftNormSamples)
            let rightMeters = LaneDeviationCalculator.fitLaneBoundaryMeters(samplesNormalizedX: rightNormSamples)
            let totalHits = leftNormSamples.count + rightNormSamples.count
            let confidence = min(1.0, Double(totalHits) / Double(yBands * 2))

            let state = self.calculator.evaluate(
                leftBoundaryMeters: leftMeters,
                rightBoundaryMeters: rightMeters,
                egoSpeedKmh: egoSpeedKmh,
                turnSignal: turnSignal,
                confidence: confidence
            )
            completion(state)
        }
    }
}
