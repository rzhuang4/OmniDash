import Foundation
import CoreML
import CoreVideo
import CoreImage
import OmniDashCore

/// Runs RF-DETR Nano FP16 on the Apple Neural Engine (`.cpuAndNeuralEngine`) with
/// ImageNet normalization, dynamic metadata class decoding, and HSV traffic-light state classification.
/// Gracefully reports unavailable mode when the `.mlpackage`/`.mlmodelc` is omitted.
final class RFDETRCoreMLDetector {
    private let inputSize = 384
    private let inferenceQueue = DispatchQueue(label: "com.omnidash.rfdetr.ane", qos: .userInitiated)
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private let mean: [Float] = [0.485, 0.456, 0.406]
    private let std: [Float] = [0.229, 0.224, 0.225]

    private var model: MLModel?
    private var inputName: String = "input"
    private var detsOutputName: String = "dets"
    private var labelsOutputName: String = "labels"
    private var postProcessor = RFDETRPostProcessor()
    private var distanceEstimator = MonocularDistanceEstimator()
    private var isProcessing = false
    private var lastInferenceTime: TimeInterval = 0

    var targetFps: Int = 15
    var lastLatencyMs: Double = 0
    private(set) var isModelLoaded: Bool = false
    private(set) var statusDescription: String = "載入 RF-DETR 模型中..."

    func updateCalibration(_ calibration: CameraCalibration) {
        distanceEstimator.calibration = calibration
    }

    func loadModelAsync(completion: @escaping (Bool, String) -> Void) {
        inferenceQueue.async { [weak self] in
            guard let self else { return }
            let bundle = Bundle.main
            let compiledURLs: [URL?] = [
                bundle.url(forResource: "RFDETRNano_fp16_ane", withExtension: "mlmodelc", subdirectory: "Models"),
                bundle.url(forResource: "RFDETRNano_fp16_ane", withExtension: "mlmodelc"),
                bundle.url(forResource: "RFDETRNano", withExtension: "mlmodelc", subdirectory: "Models"),
                bundle.url(forResource: "RFDETRNano", withExtension: "mlmodelc")
            ]
            let packageURLs: [URL?] = [
                bundle.url(forResource: "RFDETRNano_fp16_ane", withExtension: "mlpackage", subdirectory: "Models"),
                bundle.url(forResource: "RFDETRNano_fp16_ane", withExtension: "mlpackage"),
                bundle.url(forResource: "RFDETRNano", withExtension: "mlpackage", subdirectory: "Models"),
                bundle.url(forResource: "RFDETRNano", withExtension: "mlpackage")
            ]

            do {
                let modelURL: URL
                if let compiled = compiledURLs.compactMap({ $0 }).first {
                    modelURL = compiled
                } else if let package = packageURLs.compactMap({ $0 }).first {
                    modelURL = try self.compileAndCacheModelPackage(at: package)
                } else {
                    self.isModelLoaded = false
                    self.statusDescription = "未偵測到 RF-DETR Core ML 模型（以模擬/Demo 模式運作）"
                    DispatchQueue.main.async { completion(false, self.statusDescription) }
                    return
                }

                let config = MLModelConfiguration()
                config.computeUnits = .cpuAndNeuralEngine
                let loaded = try MLModel(contentsOf: modelURL, configuration: config)
                self.model = loaded

                let desc = loaded.modelDescription
                if let firstIn = desc.inputDescriptionsByName.keys.sorted().first {
                    self.inputName = desc.inputDescriptionsByName["input"] != nil ? "input" : firstIn
                }
                let outKeys = Array(desc.outputDescriptionsByName.keys)
                if desc.outputDescriptionsByName["dets"] != nil && desc.outputDescriptionsByName["labels"] != nil {
                    self.detsOutputName = "dets"
                    self.labelsOutputName = "labels"
                } else if outKeys.count >= 2 {
                    // Match shapes heuristically: [..., 4] -> dets, [..., C] -> labels
                    for key in outKeys {
                        if let shape = desc.outputDescriptionsByName[key]?.multiArrayConstraint?.shape.map(\.intValue),
                           shape.last == 4 {
                            self.detsOutputName = key
                        } else {
                            self.labelsOutputName = key
                        }
                    }
                }

                // Read embedded class names written by scripts/export_rfdetr_coreml.py
                if let metadata = desc.metadata[.creatorDefinedKey] as? [String: String],
                   let jsonStr = metadata["rfdetr_class_names"],
                   let data = jsonStr.data(using: .utf8),
                   let names = try? JSONDecoder().decode([String].self, from: data) {
                    self.postProcessor = RFDETRPostProcessor(classNamesFromMetadata: names)
                }

                self.isModelLoaded = true
                self.statusDescription = "RF-DETR Nano FP16 (ANE) 已就緒"
                DispatchQueue.main.async { completion(true, self.statusDescription) }
            } catch {
                self.isModelLoaded = false
                self.statusDescription = "Core ML 模型載入失敗：\(error.localizedDescription)"
                DispatchQueue.main.async { completion(false, self.statusDescription) }
            }
        }
    }

    private func compileAndCacheModelPackage(at packageURL: URL) throws -> URL {
        let fm = FileManager.default
        let appSupport = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let cacheDir = appSupport.appendingPathComponent("OmniDashCoreMLCache", isDirectory: true)
        try fm.createDirectory(at: cacheDir, withIntermediateDirectories: true)

        let baseName = packageURL.deletingPathExtension().lastPathComponent
        let cachedURL = cacheDir.appendingPathComponent("\(baseName).mlmodelc", isDirectory: true)
        if fm.fileExists(atPath: cachedURL.path) {
            return cachedURL
        }

        let tempCompiledURL = try MLModel.compileModel(at: packageURL)
        try? fm.removeItem(at: cachedURL)
        try fm.copyItem(at: tempCompiledURL, to: cachedURL)
        return cachedURL
    }

    func processFrame(
        _ pixelBuffer: CVPixelBuffer,
        completion: @escaping ([ObjectDetectionCandidate], Double) -> Void
    ) {
        guard isModelLoaded, let model, targetFps > 0, !isProcessing else { return }
        let now = CFAbsoluteTimeGetCurrent()
        guard now - lastInferenceTime >= (1.0 / Double(targetFps)) else { return }

        isProcessing = true
        lastInferenceTime = now
        let start = now

        inferenceQueue.async { [weak self] in
            guard let self else { return }
            defer { self.isProcessing = false }

            do {
                guard let inputArray = self.preprocess(pixelBuffer: pixelBuffer) else { return }
                let provider = try MLDictionaryFeatureProvider(dictionary: [
                    self.inputName: MLFeatureValue(multiArray: inputArray)
                ])
                let prediction = try model.prediction(from: provider)

                guard
                    let detsArray = prediction.featureValue(for: self.detsOutputName)?.multiArrayValue,
                    let labelsArray = prediction.featureValue(for: self.labelsOutputName)?.multiArrayValue
                else { return }

                let detShape = detsArray.shape.map(\.intValue)
                let lblShape = labelsArray.shape.map(\.intValue)
                let numQueries = detShape.count >= 2 ? detShape[detShape.count - 2] : (detShape.first ?? 0)
                let numClasses = lblShape.last ?? 0

                let detFloats = self.toFloatArray(detsArray)
                let lblFloats = self.toFloatArray(labelsArray)
                let rawDets = self.postProcessor.decode(
                    boxesCxCyWH: detFloats,
                    labelLogits: lblFloats,
                    numQueries: numQueries,
                    numClasses: numClasses
                )

                let candidates: [ObjectDetectionCandidate] = rawDets.map { raw in
                    let pos = self.distanceEstimator.estimate(box: raw.box, objectClass: raw.objectClass)
                    let lightColor: TrafficLightColor = (raw.objectClass == .trafficLight)
                        ? self.classifyTrafficLightColor(in: pixelBuffer, normalizedBox: raw.box)
                        : .unknown
                    return ObjectDetectionCandidate(
                        objectClass: raw.objectClass,
                        confidence: raw.confidence,
                        box: raw.box,
                        xMeters: pos.xMeters,
                        zMeters: pos.zMeters,
                        trafficLightColor: lightColor
                    )
                }

                let latencyMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
                self.lastLatencyMs = latencyMs
                completion(candidates, latencyMs)
            } catch {
                // Swallow transient frame failure to avoid stalling pipeline
            }
        }
    }

    private func preprocess(pixelBuffer: CVPixelBuffer) -> MLMultiArray? {
        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        let extent = ciImage.extent
        let scaleX = CGFloat(inputSize) / max(1.0, extent.width)
        let scaleY = CGFloat(inputSize) / max(1.0, extent.height)
        let resized = ciImage.transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))

        let width = inputSize
        let height = inputSize
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        ciContext.render(
            resized,
            toBitmap: &rgba,
            rowBytes: width * 4,
            bounds: CGRect(x: 0, y: 0, width: width, height: height),
            format: .RGBA8,
            colorSpace: colorSpace
        )

        guard let array = try? MLMultiArray(shape: [1, 3, NSNumber(value: height), NSNumber(value: width)], dataType: .float32) else {
            return nil
        }

        let ptr = array.dataPointer.assumingMemoryBound(to: Float32.self)
        let planeSize = width * height
        for idx in 0..<planeSize {
            let base = idx * 4
            let r = Float(rgba[base]) / 255.0
            let g = Float(rgba[base + 1]) / 255.0
            let b = Float(rgba[base + 2]) / 255.0
            ptr[idx] = (r - mean[0]) / std[0]
            ptr[planeSize + idx] = (g - mean[1]) / std[1]
            ptr[planeSize * 2 + idx] = (b - mean[2]) / std[2]
        }
        return array
    }

    private func toFloatArray(_ array: MLMultiArray) -> [Float] {
        let count = array.count
        var result = [Float](repeating: 0, count: count)
        if array.dataType == .float32 {
            let ptr = array.dataPointer.assumingMemoryBound(to: Float32.self)
            for i in 0..<count { result[i] = ptr[i] }
        } else if array.dataType == .float16 {
            let ptr = array.dataPointer.assumingMemoryBound(to: Float16.self)
            for i in 0..<count { result[i] = Float(ptr[i]) }
        } else {
            for i in 0..<count { result[i] = array[i].floatValue }
        }
        return result
    }

    /// Lightweight RGB/HSV heuristic over detected traffic-light bounding box ROI.
    private func classifyTrafficLightColor(in pixelBuffer: CVPixelBuffer, normalizedBox: NormalizedRect) -> TrafficLightColor {
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer) else { return .unknown }
        let ptr = base.assumingMemoryBound(to: UInt8.self)

        let x0 = max(0, min(width - 1, Int(normalizedBox.minX * Double(width))))
        let x1 = max(x0 + 1, min(width, Int(normalizedBox.maxX * Double(width))))
        let y0 = max(0, min(height - 1, Int(normalizedBox.minY * Double(height))))
        let y1 = max(y0 + 1, min(height, Int(normalizedBox.maxY * Double(height))))

        var redScore = 0
        var yellowScore = 0
        var greenScore = 0

        let stepX = max(1, (x1 - x0) / 10)
        let stepY = max(1, (y1 - y0) / 16)

        for y in stride(from: y0, to: y1, by: stepY) {
            for x in stride(from: x0, to: x1, by: stepX) {
                let offset = y * bytesPerRow + x * 4
                // BGRA pixel format
                let b = Double(ptr[offset]) / 255.0
                let g = Double(ptr[offset + 1]) / 255.0
                let r = Double(ptr[offset + 2]) / 255.0
                let maxC = max(r, max(g, b))
                let minC = min(r, min(g, b))
                let delta = maxC - minC
                guard maxC > 0.55 && delta > 0.25 else { continue }

                if r >= g && r >= b {
                    if g > 0.52 { yellowScore += 1 } else { redScore += 1 }
                } else if g > r && g >= b * 0.85 {
                    greenScore += 1
                }
            }
        }

        let best = max(redScore, max(yellowScore, greenScore))
        guard best >= 2 else { return .unknown }
        if best == greenScore { return .green }
        if best == redScore { return .red }
        return .yellow
    }
}
