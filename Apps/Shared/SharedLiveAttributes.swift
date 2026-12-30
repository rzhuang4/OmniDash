import Foundation
#if canImport(ActivityKit)
import ActivityKit

/// Shared ActivityKit attributes compiled into both OmniDashApp and OmniDashWidgets.
/// Updated locally from the main app (zero push entitlements / free Apple ID compatible).
public struct OmniDashLiveAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        public var speedKmh: Int
        public var speedLimitKmh: Int
        public var isOverspeed: Bool
        public var roadName: String
        public var nearestCameraDistanceM: Int?
        public var nearestCameraKindZH: String?
        public var intervalZoneName: String?
        public var intervalAvgSpeedKmh: Int?
        public var intervalSuggestedSpeedKmh: Int?
        public var intervalRemainingM: Int?
        public var intervalProgress: Double
        public var statusBadgeZH: String?
        public var isCriticalAlert: Bool

        public init(
            speedKmh: Int = 0,
            speedLimitKmh: Int = 50,
            isOverspeed: Bool = false,
            roadName: String = "OmniDash 待命中",
            nearestCameraDistanceM: Int? = nil,
            nearestCameraKindZH: String? = nil,
            intervalZoneName: String? = nil,
            intervalAvgSpeedKmh: Int? = nil,
            intervalSuggestedSpeedKmh: Int? = nil,
            intervalRemainingM: Int? = nil,
            intervalProgress: Double = 0.0,
            statusBadgeZH: String? = nil,
            isCriticalAlert: Bool = false
        ) {
            self.speedKmh = speedKmh
            self.speedLimitKmh = speedLimitKmh
            self.isOverspeed = isOverspeed
            self.roadName = roadName
            self.nearestCameraDistanceM = nearestCameraDistanceM
            self.nearestCameraKindZH = nearestCameraKindZH
            self.intervalZoneName = intervalZoneName
            self.intervalAvgSpeedKmh = intervalAvgSpeedKmh
            self.intervalSuggestedSpeedKmh = intervalSuggestedSpeedKmh
            self.intervalRemainingM = intervalRemainingM
            self.intervalProgress = intervalProgress
            self.statusBadgeZH = statusBadgeZH
            self.isCriticalAlert = isCriticalAlert
        }
    }

    public var sessionTitle: String

    public init(sessionTitle: String = "OmniDash 座艙") {
        self.sessionTitle = sessionTitle
    }
}
#endif
