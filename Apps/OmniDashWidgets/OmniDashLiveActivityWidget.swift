import SwiftUI
import WidgetKit
import ActivityKit

@main
struct OmniDashWidgetsBundle: WidgetBundle {
    var body: some Widget {
        OmniDashLiveActivityWidget()
    }
}

struct OmniDashLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: OmniDashLiveAttributes.self) { context in
            // Lock Screen / StandBy Live Activity Card
            LockScreenBannerView(state: context.state)
                .activityBackgroundTint(context.state.isCriticalAlert ? Color.red.opacity(0.28) : Color(red: 0.05, green: 0.08, blue: 0.14).opacity(0.92))
                .activitySystemActionForegroundColor(.cyan)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            Text("\(context.state.speedKmh)")
                                .font(.system(size: 32, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(context.state.isOverspeed ? .red : .white)
                            Text("km/h")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Text(context.state.roadName)
                            .font(.caption2)
                            .foregroundStyle(.cyan)
                            .lineLimit(1)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 4) {
                        SpeedLimitCircle(limit: context.state.speedLimitKmh, overspeed: context.state.isOverspeed, size: 36)
                        if let dist = context.state.nearestCameraDistanceM,
                           let kind = context.state.nearestCameraKindZH {
                            Text("\(kind) \(dist)m")
                                .font(.caption2.bold())
                                .foregroundStyle(.amberAccent)
                        }
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if let avg = context.state.intervalAvgSpeedKmh,
                       let suggested = context.state.intervalSuggestedSpeedKmh,
                       let rem = context.state.intervalRemainingM {
                        VStack(spacing: 4) {
                            HStack {
                                Label(context.state.intervalZoneName ?? "區間測速", systemImage: "timer")
                                    .font(.caption2.bold())
                                    .foregroundStyle(.amberAccent)
                                Spacer()
                                Text("均速 \(avg) · 建議 ≤\(suggested) · 剩 \(rem)m")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(avg > context.state.speedLimitKmh ? .red : .white)
                            }
                            ProgressView(value: min(1.0, max(0.0, context.state.intervalProgress)))
                                .tint(avg > context.state.speedLimitKmh ? .red : .cyan)
                        }
                        .padding(.top, 2)
                    } else if let badge = context.state.statusBadgeZH {
                        HStack {
                            Image(systemName: context.state.isCriticalAlert ? "exclamationmark.triangle.fill" : "eye.fill")
                                .foregroundStyle(context.state.isCriticalAlert ? .red : .cyan)
                            Text(badge)
                                .font(.caption.bold())
                                .foregroundStyle(context.state.isCriticalAlert ? .red : .white)
                            Spacer()
                        }
                    }
                }
            } compactLeading: {
                Text("\(context.state.speedKmh)")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(context.state.isOverspeed ? .red : .cyan)
            } compactTrailing: {
                if let avg = context.state.intervalAvgSpeedKmh {
                    Text("均\(avg)")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(avg > context.state.speedLimitKmh ? .red : .amberAccent)
                } else if let dist = context.state.nearestCameraDistanceM {
                    Text("\(dist)m")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.amberAccent)
                } else {
                    Text("\(context.state.speedLimitKmh)")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .padding(3)
                        .background(Circle().stroke(Color.red, lineWidth: 2))
                }
            } minimal: {
                Text("\(context.state.speedKmh)")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(context.state.isOverspeed ? .red : .cyan)
            }
        }
    }
}

private struct LockScreenBannerView: View {
    let state: OmniDashLiveAttributes.ContentState

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.roadName)
                        .font(.caption.bold())
                        .foregroundStyle(.cyan)
                        .lineLimit(1)
                    if let badge = state.statusBadgeZH {
                        Text(badge)
                            .font(.caption2)
                            .foregroundStyle(state.isCriticalAlert ? .red : .white.opacity(0.85))
                    } else if let dist = state.nearestCameraDistanceM, let kind = state.nearestCameraKindZH {
                        Text("前方 \(dist) 公尺 \(kind)")
                            .font(.caption2.bold())
                            .foregroundStyle(.amberAccent)
                    } else {
                        Text("Road Vision & 台灣測速防護中")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.7))
                    }
                }
                Spacer()
                HStack(spacing: 8) {
                    SpeedLimitCircle(limit: state.speedLimitKmh, overspeed: state.isOverspeed, size: 34)
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text("\(state.speedKmh)")
                            .font(.system(size: 30, weight: .heavy, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(state.isOverspeed ? .red : .white)
                        Text("km/h")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.7))
                    }
                }
            }

            if let avg = state.intervalAvgSpeedKmh,
               let suggested = state.intervalSuggestedSpeedKmh,
               let rem = state.intervalRemainingM {
                VStack(spacing: 3) {
                    HStack {
                        Text(state.intervalZoneName ?? "區間測速")
                            .font(.caption2.bold())
                            .foregroundStyle(.amberAccent)
                        Spacer()
                        Text("均速 \(avg) km/h · 建議 ≤\(suggested) · 剩 \(rem)m")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(avg > state.speedLimitKmh ? .red : .white)
                    }
                    ProgressView(value: min(1.0, max(0.0, state.intervalProgress)))
                        .tint(avg > state.speedLimitKmh ? .red : .cyan)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

private struct SpeedLimitCircle: View {
    let limit: Int
    let overspeed: Bool
    let size: CGFloat

    var body: some View {
        ZStack {
            Circle()
                .fill(Color.white)
                .frame(width: size, height: size)
            Circle()
                .stroke(overspeed ? Color.red : Color(red: 0.88, green: 0.14, blue: 0.14), lineWidth: 3.5)
                .frame(width: size, height: size)
            Text("\(limit)")
                .font(.system(size: size * 0.42, weight: .heavy, design: .rounded))
                .foregroundStyle(.black)
                .minimumScaleFactor(0.6)
        }
    }
}

private extension ShapeStyle where Self == Color {
    static var amberAccent: Color {
        Color(red: 1.0, green: 0.72, blue: 0.18)
    }
}
