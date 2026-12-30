import SwiftUI
import OmniDashCore

/// Pure-black OLED windshield-projection Mirror HUD mode.
/// Horizontally mirrors high-contrast speed, speed limit, interval average speed,
/// turn hint, and LDW bars for night reflection off the windshield.
struct MirrorHUDView: View {
    @ObservedObject var coordinator: AppCoordinator
    @State private var isMirrored = true

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 18) {
                HStack(spacing: 28) {
                    // Left LDW bar
                    RoundedRectangle(cornerRadius: 6)
                        .fill(coordinator.packet.laneState.departureStatus == .leftWarning ? Color.red : Color.cyan.opacity(0.35))
                        .frame(width: 14, height: 150)

                    VStack(spacing: 6) {
                        Text("\(Int(coordinator.packet.speedKmh.rounded()))")
                            .font(.system(size: 118, weight: .black, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(isOverspeed ? Color.red : Color.cyan)
                        Text("KM/H  •  限速 \(activeLimit)")
                            .font(.title3.bold())
                            .foregroundStyle(isOverspeed ? Color.red : Color.white)
                    }

                    // Right LDW bar
                    RoundedRectangle(cornerRadius: 6)
                        .fill(coordinator.packet.laneState.departureStatus == .rightWarning ? Color.red : Color.cyan.opacity(0.35))
                        .frame(width: 14, height: 150)
                }

                if let iv = coordinator.packet.enforcementAlert?.activeInterval {
                    Text(String(format: "區間均速 %.0f km/h  |  建議 ≤%.0f  |  剩 %.0fm", iv.currentAvgSpeedKmh, iv.suggestedMaxSpeedKmh, iv.remainingMeters))
                        .font(.title2.bold().monospacedDigit())
                        .foregroundStyle(iv.isOverAverageLimit ? .red : .orange)
                } else if let cam = coordinator.packet.enforcementAlert?.nearestCamera,
                          let dist = coordinator.packet.enforcementAlert?.distanceToNearestMeters {
                    Text("前方 \(Int(dist))m \(cam.kind.displayNameZH) (限 \(cam.speedLimitKmh))")
                        .font(.title2.bold())
                        .foregroundStyle(.orange)
                } else {
                    Text(coordinator.navManager.isNavigating ? coordinator.navManager.nextInstructionText : coordinator.packet.roadGeometry.roadName)
                        .font(.title3.bold())
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
            .scaleEffect(x: isMirrored ? -1 : 1, y: 1)

            VStack {
                Spacer()
                HStack(spacing: 16) {
                    Button(isMirrored ? "關閉鏡像" : "開啟鏡像") {
                        isMirrored.toggle()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color.white.opacity(0.14), in: Capsule())

                    Button("返回座艙") {
                        coordinator.setDisplayMode(.standard3D)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Color.cyan.opacity(0.28), in: Capsule())
                }
                .foregroundStyle(.white.opacity(0.8))
                .padding(.bottom, 18)
            }
        }
    }

    private var activeLimit: Int {
        coordinator.packet.enforcementAlert?.activeInterval?.speedLimitKmh
            ?? coordinator.packet.enforcementAlert?.nearestCamera?.speedLimitKmh
            ?? coordinator.packet.roadGeometry.speedLimitKmh
    }

    private var isOverspeed: Bool {
        coordinator.packet.speedKmh > Double(activeLimit) + 3.0
    }
}
