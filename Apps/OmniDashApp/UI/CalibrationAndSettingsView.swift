import SwiftUI
import OmniDashCore

struct CalibrationAndSettingsView: View {
    @ObservedObject var coordinator: AppCoordinator
    @Environment(\.dismiss) private var dismiss
    @State private var calibrationFeedback = ""
    @State private var dbFeedback = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("免開車測試與系統狀態") {
                    Button(coordinator.isDemoDriveActive ? "停止 Demo Drive 模擬行駛" : "啟動 Demo Drive（辛亥隧道區間測速示範）") {
                        coordinator.toggleDemoDrive()
                    }
                    LabeledContent("AI 模型狀態", value: coordinator.aiStatusText)
                    LabeledContent("RF-DETR 推論延遲", value: String(format: "%.1f ms", coordinator.rfdetrLatencyMs))
                    LabeledContent("溫控等級", value: coordinator.thermalManager.currentTier.displayNameZH)
                    Stepper("最高 AI FPS 上限：\(coordinator.manualRFDETRFpsCap)", value: $coordinator.manualRFDETRFpsCap, in: 5...15, step: 5)
                }

                Section("前擋風玻璃鏡頭與 LiDAR 測距校準") {
                    Button("一鍵 LiDAR 自動校準（iPhone 14 Pro Max）") {
                        calibrationFeedback = "LiDAR 掃描量測中（約 3 秒）..."
                        coordinator.runLiDARAutoCalibration { msg in
                            calibrationFeedback = msg
                        }
                    }
                    if !calibrationFeedback.isEmpty {
                        Text(calibrationFeedback).font(.caption).foregroundStyle(.cyan)
                    }

                    VStack(alignment: .leading) {
                        Text(String(format: "架設高度：%.2f m", coordinator.calibration.heightMeters))
                        Slider(value: Binding(
                            get: { coordinator.calibration.heightMeters },
                            set: { var c = coordinator.calibration; c.heightMeters = $0; coordinator.saveCalibration(c) }
                        ), in: 0.9...2.2, step: 0.05)
                    }

                    VStack(alignment: .leading) {
                        Text(String(format: "引擎蓋基準線 Y：%.2f", coordinator.calibration.bonnetLineNormalizedY))
                        Slider(value: Binding(
                            get: { coordinator.calibration.bonnetLineNormalizedY },
                            set: { var c = coordinator.calibration; c.bonnetLineNormalizedY = $0; coordinator.saveCalibration(c) }
                        ), in: 0.60...0.96, step: 0.02)
                    }

                    // Visual bonnet horizon preview box
                    GeometryReader { geo in
                        ZStack {
                            RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.85))
                            Path { p in
                                let y = geo.size.height * coordinator.calibration.bonnetLineNormalizedY
                                p.move(to: CGPoint(x: 0, y: y))
                                p.addLine(to: CGPoint(x: geo.size.width, y: y))
                            }
                            .stroke(Color.orange, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                            Text("引擎蓋基準線預覽")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                                .position(x: geo.size.width * 0.5, y: max(12, geo.size.height * coordinator.calibration.bonnetLineNormalizedY - 12))
                        }
                    }
                    .frame(height: 110)
                }

                Section("台灣測速與區間測速資料庫") {
                    LabeledContent("已載入點位", value: coordinator.enforcementDatabaseCountText)
                    Button("連線檢查警政署開放資料") {
                        dbFeedback = "檢查中..."
                        coordinator.refreshTaiwanCamerasFromNetwork { msg in
                            dbFeedback = msg
                        }
                    }
                    if !dbFeedback.isEmpty {
                        Text(dbFeedback).font(.caption).foregroundStyle(.secondary)
                    }
                }

                Section("雙機連動預留（未來可加舊平板）") {
                    Picker("裝置角色", selection: Binding(
                        get: { coordinator.dualSync.role },
                        set: { coordinator.dualSync.role = $0 }
                    )) {
                        ForEach(DeviceRole.allCases, id: \.self) { role in
                            Text(role.displayNameZH).tag(role)
                        }
                    }
                    Text(coordinator.dualSync.statusText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("導航常用地址") {
                    TextField("住家地址（供語音「導航回家」）", text: $coordinator.navManager.homeAddress)
                    TextField("公司地址（供語音「導航去公司」）", text: $coordinator.navManager.workAddress)
                }

                Section("選用：遠端哨兵通知 & 進階 AI 副駕") {
                    SecureField("Telegram Bot Token (選填)", text: $coordinator.sentryManager.telegramBotToken)
                    TextField("Telegram Chat ID (選填)", text: $coordinator.sentryManager.telegramChatId)
                    SecureField("Gemini API Key (選填，未填仍支援離線指令)", text: $coordinator.voiceCopilot.optionalLLMAPIKey)
                }
            }
            .navigationTitle("校準與系統設定")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
