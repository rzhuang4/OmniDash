import Foundation

public struct RFDETRRawDetection: Equatable, Sendable {
    public let objectClass: DetectedObjectClass
    public let confidence: Float
    public let box: NormalizedRect

    public init(objectClass: DetectedObjectClass, confidence: Float, box: NormalizedRect) {
        self.objectClass = objectClass
        self.confidence = confidence
        self.box = box
    }
}

/// Decodes RF-DETR CoreML raw tensors (`dets`: [Q, 4] cx,cy,w,h normalized; `labels`: [Q, C] logits).
/// RF-DETR is an end-to-end Transformer detector and requires NO non-maximum suppression (NMS).
public struct RFDETRPostProcessor: Sendable {
    public var classMap: [Int: DetectedObjectClass]
    public var thresholdOverrides: [DetectedObjectClass: Float]

    public init(
        classNamesFromMetadata: [String]? = nil,
        thresholdOverrides: [DetectedObjectClass: Float] = [:]
    ) {
        self.thresholdOverrides = thresholdOverrides
        if let names = classNamesFromMetadata, !names.isEmpty {
            var map: [Int: DetectedObjectClass] = [:]
            for (idx, rawName) in names.enumerated() {
                if let mapped = Self.mapLabelName(rawName) {
                    map[idx] = mapped
                }
            }
            self.classMap = map.isEmpty ? Self.defaultCOCOMap : map
        } else {
            self.classMap = Self.defaultCOCOMap
        }
    }

    public func decode(
        boxesCxCyWH: [Float],
        labelLogits: [Float],
        numQueries: Int,
        numClasses: Int,
        maxDetections: Int = 32
    ) -> [RFDETRRawDetection] {
        guard numQueries > 0, numClasses > 0 else { return [] }
        guard boxesCxCyWH.count >= numQueries * 4, labelLogits.count >= numQueries * numClasses else {
            return []
        }

        var results: [RFDETRRawDetection] = []
        results.reserveCapacity(min(numQueries, maxDetections))

        for q in 0..<numQueries {
            let labelBase = q * numClasses
            var bestClass: DetectedObjectClass?
            var bestLogit: Float = -Float.greatestFiniteMagnitude

            for (classIdx, objClass) in classMap {
                guard classIdx >= 0, classIdx < numClasses else { continue }
                let logit = labelLogits[labelBase + classIdx]
                if logit > bestLogit {
                    bestLogit = logit
                    bestClass = objClass
                }
            }

            guard let objClass = bestClass else { continue }
            let score = Self.sigmoid(bestLogit)
            let threshold = thresholdOverrides[objClass] ?? objClass.defaultConfidenceThreshold
            guard score >= threshold else { continue }

            let boxBase = q * 4
            let cx = Double(boxesCxCyWH[boxBase])
            let cy = Double(boxesCxCyWH[boxBase + 1])
            let w = Double(boxesCxCyWH[boxBase + 2])
            let h = Double(boxesCxCyWH[boxBase + 3])
            guard w > 0.005, h > 0.005 else { continue }

            let x0 = max(0.0, min(1.0, cx - w * 0.5))
            let y0 = max(0.0, min(1.0, cy - h * 0.5))
            let x1 = max(0.0, min(1.0, cx + w * 0.5))
            let y1 = max(0.0, min(1.0, cy + h * 0.5))
            guard x1 > x0, y1 > y0 else { continue }

            results.append(
                RFDETRRawDetection(
                    objectClass: objClass,
                    confidence: score,
                    box: NormalizedRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
                )
            )
        }

        results.sort { $0.confidence > $1.confidence }
        if results.count > maxDetections {
            return Array(results.prefix(maxDetections))
        }
        return results
    }

    public static func sigmoid(_ x: Float) -> Float {
        if x >= 0 {
            let z = exp(-x)
            return 1.0 / (1.0 + z)
        } else {
            let z = exp(x)
            return z / (1.0 + z)
        }
    }

    public static func mapLabelName(_ raw: String) -> DetectedObjectClass? {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch lower {
        case "person", "pedestrian": return .person
        case "bicycle", "bike": return .bicycle
        case "car": return .car
        case "motorcycle", "motorbike", "scooter": return .motorcycle
        case "bus": return .bus
        case "truck": return .truck
        case "traffic light", "traffic_light", "trafficlight": return .trafficLight
        case "stop sign", "stop_sign", "stopsign": return .stopSign
        default: return nil
        }
    }

    /// Standard COCO 80-class (0-indexed) & 91-class compatibility IDs mapped for RF-DETR road objects.
    /// Note: RF-DETR COCO pretrained checkpoints commonly output 91-slot COCO category IDs
    /// (1=person, 2=bicycle, 3=car, 4=motorcycle, 6=bus, 8=truck, 10=traffic light, 13=stop sign).
    public static let defaultCOCOMap: [Int: DetectedObjectClass] = [
        1: .person,
        2: .bicycle,
        3: .car,
        4: .motorcycle,
        6: .bus,
        8: .truck,
        10: .trafficLight,
        13: .stopSign
    ]

    /// 0-indexed contiguous 80-class COCO fallback (used when metadata reports 80 classes).
    public static let coco80ZeroIndexedMap: [Int: DetectedObjectClass] = [
        0: .person,
        1: .bicycle,
        2: .car,
        3: .motorcycle,
        5: .bus,
        7: .truck,
        9: .trafficLight,
        11: .stopSign
    ]
}
