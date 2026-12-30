import SwiftUI

/// Ultra-low-power pure black OLED screen for hot summer windshields.
/// Keeps Road Vision, dashcam recording, Taiwan speed alerts, and Dynamic Island running silently.
struct OLEDBlackScreenOverlay: View {
    @ObservedObject var coordinator: AppCoordinator

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack {
                HStack {
                    Spacer()
                    Text("\(Int(coordinator.packet.speedKmh.rounded())) km/h")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.18))
                        .padding(14)
                }
                Spacer()
                Text("OLED 黑屏省電模式（點擊任意處喚醒）")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.16))
                    .padding(.bottom, 22)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            coordinator.setDisplayMode(.standard3D)
        }
    }
}
