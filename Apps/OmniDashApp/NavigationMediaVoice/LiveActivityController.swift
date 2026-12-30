import Foundation
#if canImport(ActivityKit)
import ActivityKit
#endif
import OmniDashCore

/// Manages Dynamic Island and Lock Screen Live Activity updates directly from the main app
/// (throttled to 1 Hz, zero push entitlements needed — SideStore/free Apple ID compatible).
final class LiveActivityController {
    #if canImport(ActivityKit)
    private var currentActivity: Activity<OmniDashLiveAttributes>?
    #endif
    private var lastUpdateTime: TimeInterval = 0

    func startIfSupported() {
        #if canImport(ActivityKit)
        guard ActivityAuthorizationInfo().areActivitiesEnabled, currentActivity == nil else { return }
        let attrs = OmniDashLiveAttributes(sessionTitle: "OmniDash 座艙")
        let initial = OmniDashLiveAttributes.ContentState()
        currentActivity = try? Activity<OmniDashLiveAttributes>.request(
            attributes: attrs,
            content: ActivityContent(state: initial, staleDate: nil),
            pushType: nil
        )
        #endif
    }

    func update(with packet: TelemetryPacket, statusBadge: String?, isCritical: Bool) {
        #if canImport(ActivityKit)
        let now = CFAbsoluteTimeGetCurrent()
        guard now - lastUpdateTime >= 1.0 else { return }
        lastUpdateTime = now

        if currentActivity == nil {
            startIfSupported()
        }
        guard let activity = currentActivity else { return }

        let limit = packet.enforcementAlert?.nearestCamera?.speedLimitKmh
            ?? packet.enforcementAlert?.activeInterval?.speedLimitKmh
            ?? packet.roadGeometry.speedLimitKmh
        let overspeed = packet.speedKmh > Double(limit) + 3.0

        let state = OmniDashLiveAttributes.ContentState(
            speedKmh: Int(packet.speedKmh.rounded()),
            speedLimitKmh: limit,
            isOverspeed: overspeed,
            roadName: packet.roadGeometry.roadName,
            nearestCameraDistanceM: packet.enforcementAlert?.distanceToNearestMeters.map { Int($0.rounded()) },
            nearestCameraKindZH: packet.enforcementAlert?.nearestCamera?.kind.displayNameZH,
            intervalZoneName: packet.enforcementAlert?.activeInterval?.zoneName,
            intervalAvgSpeedKmh: packet.enforcementAlert?.activeInterval.map { Int($0.currentAvgSpeedKmh.rounded()) },
            intervalSuggestedSpeedKmh: packet.enforcementAlert?.activeInterval.map { Int($0.suggestedMaxSpeedKmh.rounded()) },
            intervalRemainingM: packet.enforcementAlert?.activeInterval.map { Int($0.remainingMeters.rounded()) },
            intervalProgress: packet.enforcementAlert?.activeInterval?.progressFraction ?? 0.0,
            statusBadgeZH: statusBadge,
            isCriticalAlert: isCritical
        )

        Task {
            await activity.update(ActivityContent(state: state, staleDate: nil))
        }
        #endif
    }

    func stop() {
        #if canImport(ActivityKit)
        guard let activity = currentActivity else { return }
        currentActivity = nil
        Task {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        #endif
    }
}
