import SwiftUI
import OmniDashCore

struct PerformanceTripsView: View {
    @ObservedObject var coordinator: AppCoordinator
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("加速計時與 G-Meter") {
                    HStack {
                        VStack(alignment: .leading) {
                            Text("0–100 km/h")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(String(format: "%.2f s", coordinator.locationManager.accelState.elapsedSeconds))
                                .font(.system(size: 32, weight: .bold, design: .rounded))
                                .monospacedDigit()
                            if let best = coordinator.locationManager.accelState.bestSeconds {
                                Text(String(format: "最佳紀錄：%.2f s", best))
                                    .font(.caption2)
                                    .foregroundStyle(.cyan)
                            }
                        }
                        Spacer()
                        GMeterPad(latG: coordinator.packet.lateralG, lonG: coordinator.packet.longitudinalG)
                            .frame(width: 110, height: 110)
                    }
                    Button("重新歸零並待命起步") {
                        coordinator.locationManager.armAccelerationTimer()
                    }
                }

                Section("雙行程電腦與保養提醒") {
                    TripRow(trip: coordinator.locationManager.tripA) { coordinator.locationManager.resetTripA() }
                    TripRow(trip: coordinator.locationManager.tripB) { coordinator.locationManager.resetTripB() }
                    Text(String(format: "總里程：%.1f km", coordinator.locationManager.odometerKm))
                        .font(.subheadline.bold())

                    ForEach(coordinator.locationManager.maintenanceItems) { item in
                        let rem = item.remainingKm(currentOdometerKm: coordinator.locationManager.odometerKm)
                        HStack {
                            VStack(alignment: .leading) {
                                Text(item.titleZH)
                                Text(String(format: "剩餘 %.0f km", rem))
                                    .font(.caption)
                                    .foregroundStyle(rem <= 500 ? .red : .secondary)
                            }
                            Spacer()
                            Button("已完成") {
                                coordinator.locationManager.markServiced(itemId: item.id)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }

                Section("OBD-II 引擎數據（選用，預設關閉）") {
                    Toggle("啟用藍牙 BLE ELM327 連線", isOn: Binding(
                        get: { coordinator.obdManager.isEnabled },
                        set: { coordinator.obdManager.isEnabled = $0 }
                    ))
                    Toggle("啟用 OBD 模擬數據（免硬體測試）", isOn: Binding(
                        get: { coordinator.obdManager.isSimulationEnabled },
                        set: { coordinator.obdManager.isSimulationEnabled = $0 }
                    ))
                    Text(coordinator.obdManager.statusText)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if coordinator.obdManager.telemetry.isConnected {
                        HStack {
                            GaugeTile(title: "轉速", value: String(format: "%.0f rpm", coordinator.obdManager.telemetry.rpm))
                            GaugeTile(title: "水溫", value: String(format: "%.0f °C", coordinator.obdManager.telemetry.coolantTempC))
                            GaugeTile(title: "電壓", value: String(format: "%.1f V", coordinator.obdManager.telemetry.batteryVoltage))
                        }
                        Button("讀取並診斷故障碼 (DTC)") {
                            coordinator.obdManager.requestDTCCodes()
                        }
                        ForEach(coordinator.obdManager.telemetry.dtcCodes, id: \.self) { code in
                            let info = DTCKnowledgeBaseTW.lookup(code)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("\(info.code) — \(info.titleZH)")
                                    .font(.subheadline.bold())
                                    .foregroundStyle(info.severity == .critical ? .red : .orange)
                                Text(info.adviceZH)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("性能、行程與 OBD-II")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

private struct GMeterPad: View {
    let latG: Double
    let lonG: Double

    var body: some View {
        ZStack {
            Circle().stroke(Color.cyan.opacity(0.35), lineWidth: 1.5)
            Circle().stroke(Color.cyan.opacity(0.20), lineWidth: 1).scaleEffect(0.5)
            Circle()
                .fill(Color.cyan)
                .frame(width: 14, height: 14)
                .offset(
                    x: CGFloat(max(-1.0, min(1.0, latG))) * 44,
                    y: CGFloat(max(-1.0, min(1.0, -lonG))) * 44
                )
        }
    }
}

private struct TripRow: View {
    let trip: TripRecord
    let onReset: () -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(trip.label).font(.subheadline.bold())
                Text(String(format: "%.2f km • 均速 %.0f • 極速 %.0f", trip.distanceKm, trip.avgSpeedKmh, trip.maxSpeedKmh))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("歸零", action: onReset).buttonStyle(.bordered)
        }
    }
}

private struct GaugeTile: View {
    let title: String
    let value: String

    var body: some View {
        VStack {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.subheadline.bold().monospacedDigit())
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
    }
}
