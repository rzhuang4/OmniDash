import Foundation

public enum AirGestureEvent: Equatable, Sendable {
    case swipeLeft
    case swipeRight
    case openPalmTogglePlay
    case pinchVolume(delta: Double)

    public var displayNameZH: String {
        switch self {
        case .swipeLeft: return "揮左：下一首"
        case .swipeRight: return "揮右：上一首"
        case .openPalmTogglePlay: return "張掌：播放/暫停"
        case .pinchVolume(let delta):
            return delta >= 0 ? "捏合：調大音量" : "捏合：調小音量"
        }
    }
}

/// Recognizes contactless driving air gestures (swipe left/right, pinch volume, open palm hold)
/// with anti-false-trigger steering-wheel deadzones and cooldowns.
public final class AirGestureClassifier {
    private struct WristSample {
        let x: Double
        let y: Double
        let timestamp: TimeInterval
    }

    public var swipeMinDisplacement: Double = 0.24
    public var swipeWindowSeconds: Double = 0.48
    public var swipeMaxVerticalDrift: Double = 0.16
    public var swipeCooldownSeconds: Double = 0.85
    public var pinchDeadzone: Double = 0.015
    public var pinchActiveMaxDistance: Double = 0.16
    public var openPalmHoldSeconds: Double = 0.70

    private var wristHistory: [WristSample] = []
    private var lastSwipeTime: TimeInterval = -1000
    private var lastPinchDistance: Double?
    private var palmHoldStart: TimeInterval?
    private var palmFiredThisHold: Bool = false

    public init() {}

    public func reset() {
        wristHistory.removeAll()
        lastPinchDistance = nil
        palmHoldStart = nil
        palmFiredThisHold = false
    }

    /// Processes normalized hand landmark coordinates (0...1, origin top-left or bottom-left consistently).
    public func update(
        palmCenter: Point2D,
        thumbTip: Point2D?,
        indexTip: Point2D?,
        areFingersExtended: Bool,
        timestamp: TimeInterval
    ) -> AirGestureEvent? {
        // Maintain sliding history window for swipe detection
        wristHistory.append(WristSample(x: palmCenter.x, y: palmCenter.y, timestamp: timestamp))
        wristHistory.removeAll { timestamp - $0.timestamp > swipeWindowSeconds }

        // 1. Check horizontal swipe gesture
        if timestamp - lastSwipeTime >= swipeCooldownSeconds, let earliest = wristHistory.first {
            let dt = timestamp - earliest.timestamp
            if dt >= 0.08 && dt <= swipeWindowSeconds {
                let dx = palmCenter.x - earliest.x
                let dy = abs(palmCenter.y - earliest.y)
                if abs(dx) >= swipeMinDisplacement && dy <= swipeMaxVerticalDrift {
                    wristHistory.removeAll()
                    lastSwipeTime = timestamp
                    palmHoldStart = nil
                    lastPinchDistance = nil
                    return dx < 0 ? .swipeLeft : .swipeRight
                }
            }
        }

        // 2. Check thumb-index pinch volume adjustment
        if let thumb = thumbTip, let index = indexTip {
            let dist = thumb.distance(to: index)
            if dist <= pinchActiveMaxDistance {
                palmHoldStart = nil
                if let prev = lastPinchDistance {
                    let delta = dist - prev
                    if abs(delta) >= pinchDeadzone {
                        lastPinchDistance = dist
                        // Scale distance delta to volume change (-0.25 ... +0.25 per step)
                        let volumeDelta = max(-0.25, min(0.25, delta * 1.8))
                        return .pinchVolume(delta: volumeDelta)
                    }
                } else {
                    lastPinchDistance = dist
                }
                return nil
            } else {
                lastPinchDistance = nil
            }
        } else {
            lastPinchDistance = nil
        }

        // 3. Check steady open palm hold for Play/Pause toggle
        if areFingersExtended, let first = wristHistory.first {
            let drift = hypot(palmCenter.x - first.x, palmCenter.y - first.y)
            if drift < 0.06 {
                if let start = palmHoldStart {
                    if !palmFiredThisHold && (timestamp - start) >= openPalmHoldSeconds {
                        palmFiredThisHold = true
                        return .openPalmTogglePlay
                    }
                } else {
                    palmHoldStart = timestamp
                    palmFiredThisHold = false
                }
            } else {
                palmHoldStart = nil
                palmFiredThisHold = false
            }
        } else {
            palmHoldStart = nil
            palmFiredThisHold = false
        }

        return nil
    }
}
