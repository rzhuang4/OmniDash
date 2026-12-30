import SwiftUI
import SceneKit
import MapKit
import OmniDashCore

struct CockpitRootView: View {
    @ObservedObject var coordinator: AppCoordinator
    @State private var showPerformanceSheet = false
    @State private var showSettingsSheet = false
    @State private var showMapSearchSheet = false

    var body: some View {
        ZStack {
            switch coordinator.displayMode {
            case .oledBlackScreen:
                OLEDBlackScreenOverlay(coordinator: coordinator)
            case .mirrorHUD:
                MirrorHUDView(coordinator: coordinator)
            case .parkedEntertainment:
                ParkedEntertainmentView(coordinator: coordinator)
            case .fullMap:
                FullMapNavigationView(coordinator: coordinator)
            case .sentryMode:
                SentryModeView(coordinator: coordinator)
            case .standard3D:
                CockpitDashboardView(
                    coordinator: coordinator,
                    showPerformanceSheet: $showPerformanceSheet,
                    showSettingsSheet: $showSettingsSheet,
                    showMapSearchSheet: $showMapSearchSheet
                )
            }
        }
        .sheet(isPresented: $showPerformanceSheet) {
            PerformanceTripsView(coordinator: coordinator)
        }
        .sheet(isPresented: $showSettingsSheet) {
            CalibrationAndSettingsView(coordinator: coordinator)
        }
        .sheet(isPresented: $showMapSearchSheet) {
            NavigationSearchSheet(coordinator: coordinator)
        }
    }
}

struct CockpitDashboardView: View {
    @ObservedObject var coordinator: AppCoordinator
    @Binding var showPerformanceSheet: Bool
    @Binding var showSettingsSheet: Bool
    @Binding var showMapSearchSheet: Bool

    var body: some View {
        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height
            ZStack {
                Color(red: 0.03, green: 0.05, blue: 0.09).ignoresSafeArea()

                if isLandscape {
                    HStack(spacing: 0) {
                        leftDrivingCluster
                            .frame(width: geo.size.width * 0.44)
                        rightMapAndControlsPane
                            .frame(width: geo.size.width * 0.56)
                    }
                } else {
                    VStack(spacing: 0) {
                        leftDrivingCluster
                            .frame(height: geo.size.height * 0.58)
                        rightMapAndControlsPane
                            .frame(height: geo.size.height * 0.42)
                    }
                }

                // Air Gesture feedback toast
                if let gestureText = coordinator.lastGestureBannerZH {
                    VStack {
                        Label(gestureText, systemImage: "hand.wave.fill")
                            .font(.headline)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                            .background(.ultraThinMaterial, in: Capsule())
                            .foregroundStyle(.cyan)
                            .padding(.top, 18)
                        Spacer()
                    }
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
        }
        .ignoresSafeArea(edges: .bottom)
    }

    private var leftDrivingCluster: some View {
        ZStack(alignment: .topLeading) {
            SceneView(
                scene: coordinator.sceneController.scene,
                pointOfView: coordinator.sceneController.scene.rootNode.childNode(withName: "chase_camera", recursively: false),
                options: [.allowsCameraControl, .autoenablesDefaultLighting]
            )
            .ignoresSafeArea(edges: .top)

            VStack(alignment: .leading, spacing: 8) {
                // Top speed + speed limit + DEMO badge
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: -4) {
                        Text("\(Int(coordinator.packet.speedKmh.rounded()))")
                            .font(.system(size: 58, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(isOverspeed ? .red : .white)
                        Text("km/h  •  \(coordinator.elevationClass.displayNameZH)")
                            .font(.caption.bold())
                            .foregroundStyle(.white.opacity(0.72))
                    }

                    LimitSignBadge(limit: activeSpeedLimit, overspeed: isOverspeed)

                    Spacer()

                    if coordinator.isDemoDriveActive {
                        Text("DEMO")
                            .font(.caption2.weight(.heavy))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.orange, in: Capsule())
                            .foregroundStyle(.black)
                    }
                }

                // Taiwan Interval Speed / Fixed Camera Alert Card
                if let alert = coordinator.packet.enforcementAlert {
                    if let interval = alert.activeInterval {
                        IntervalSpeedCard(status: interval)
                    } else if let cam = alert.nearestCamera, let dist = alert.distanceToNearestMeters {
                        HStack(spacing: 8) {
                            Image(systemName: "camera.metering.center.weighted")
                                .foregroundStyle(alert.severity == .critical ? .red : .orange)
                            Text("前方 \(Int(dist))m \(cam.kind.displayNameZH)")
                                .font(.subheadline.bold())
                                .foregroundStyle(.white)
                            Spacer()
                            Text("限速 \(cam.speedLimitKmh)")
                                .font(.caption.bold())
                                .foregroundStyle(.orange)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(alert.severity == .critical ? Color.red.opacity(0.45) : Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
                    }
                }

                Spacer()

                // Safety & AI telemetry pills
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        StatusPill(
                            icon: "eye.fill",
                            text: "AI \(coordinator.thermalManager.currentTier.targetRFDETRFps)fps",
                            color: coordinator.rfdetrDetector.isModelLoaded ? .cyan : .gray
                        )
                        StatusPill(
                            icon: "face.dashed",
                            text: dmsBadgeText,
                            color: coordinator.packet.dmsState.fatigueLevel == .alert ? .green : .red
                        )
                        StatusPill(
                            icon: "road.lanes",
                            text: ldwBadgeText,
                            color: coordinator.packet.laneState.departureStatus == .centered ? .green : .orange
                        )
                        StatusPill(
                            icon: "thermometer.medium",
                            text: coordinator.thermalManager.currentTier.displayNameZH,
                            color: coordinator.thermalManager.currentTier.recommendsBlackScreen ? .red : .blue
                        )
                    }
                }
                .padding(.bottom, 10)
            }
            .padding(14)
        }
    }

    private var rightMapAndControlsPane: some View {
        VStack(spacing: 10) {
            // Live Apple Map preview
            ZStack(alignment: .bottomTrailing) {
                MapPreviewBridge(coordinator: coordinator)
                    .clipShape(RoundedRectangle(cornerRadius: 18))

                VStack(alignment: .leading, spacing: 2) {
                    Text(coordinator.navManager.isNavigating ? coordinator.navManager.nextInstructionText : coordinator.packet.roadGeometry.roadName)
                        .font(.subheadline.bold())
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if let weather = coordinator.weatherService.current {
                        Label("\(Int(weather.temperatureC.rounded()))°C \(weather.descriptionZH)", systemImage: weather.symbolName)
                            .font(.caption2)
                            .foregroundStyle(.cyan)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                .padding(8)
            }
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 6) {
                    Button { showMapSearchSheet = true } label: {
                        Image(systemName: "magnifyingglass")
                            .padding(9)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    Button { coordinator.setDisplayMode(.fullMap) } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .padding(9)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                }
                .padding(10)
                .foregroundStyle(.white)
            }

            // Media & Voice Copilot bar
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(coordinator.mediaManager.trackTitle)
                        .font(.subheadline.bold())
                        .lineLimit(1)
                        .foregroundStyle(.white)
                    Text(coordinator.mediaManager.artistName)
                        .font(.caption2)
                        .lineLimit(1)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button { coordinator.mediaManager.previousTrack() } label: { Image(systemName: "backward.fill") }
                Button { coordinator.mediaManager.togglePlayPause() } label: {
                    Image(systemName: coordinator.mediaManager.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title3)
                }
                Button { coordinator.mediaManager.nextTrack() } label: { Image(systemName: "forward.fill") }
                Divider().frame(height: 22)
                Button { coordinator.voiceCopilot.toggleListening() } label: {
                    Image(systemName: coordinator.voiceCopilot.isListening ? "waveform.circle.fill" : "mic.circle.fill")
                        .font(.title2)
                        .foregroundStyle(coordinator.voiceCopilot.isListening ? .red : .cyan)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
            .foregroundStyle(.white)

            // Quick Cockpit Action Dock
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    DockButton(title: "HUD", icon: "rectangle.on.rectangle.angled", tint: .cyan) {
                        coordinator.setDisplayMode(.mirrorHUD)
                    }
                    DockButton(title: "黑屏省電", icon: "moon.fill", tint: .indigo) {
                        coordinator.setDisplayMode(.oledBlackScreen)
                    }
                    DockButton(title: coordinator.isExportingVideo ? "合成中" : "存影片", icon: "video.badge.plus", tint: .orange) {
                        coordinator.exportCurrentDriveVideo()
                    }
                    DockButton(title: "哨兵", icon: "shield.lefthalf.filled", tint: .red) {
                        coordinator.setDisplayMode(.sentryMode)
                    }
                    DockButton(title: "性能/OBD", icon: "gauge.with.dots.needle.67percent", tint: .green) {
                        showPerformanceSheet = true
                    }
                    DockButton(title: "停車娛樂", icon: coordinator.isParkedLockActive ? "lock.fill" : "play.tv", tint: coordinator.isParkedLockActive ? .gray : .pink) {
                        coordinator.setDisplayMode(.parkedEntertainment)
                    }
                    DockButton(title: "設定", icon: "gearshape.fill", tint: .white) {
                        showSettingsSheet = true
                    }
                }
            }

            if !coordinator.statusBannerZH.isEmpty {
                Text(coordinator.statusBannerZH)
                    .font(.caption2)
                    .foregroundStyle(.cyan.opacity(0.9))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .lineLimit(1)
            }
        }
        .padding(12)
    }

    private var activeSpeedLimit: Int {
        coordinator.packet.enforcementAlert?.activeInterval?.speedLimitKmh
            ?? coordinator.packet.enforcementAlert?.nearestCamera?.speedLimitKmh
            ?? coordinator.packet.roadGeometry.speedLimitKmh
    }

    private var isOverspeed: Bool {
        coordinator.packet.speedKmh > Double(activeSpeedLimit) + 3.0
    }

    private var dmsBadgeText: String {
        switch coordinator.packet.dmsState.fatigueLevel {
        case .alert: return "DMS 清醒"
        case .mildFatigue: return "打哈欠"
        case .drowsyWarning: return "疲勞警告"
        case .distractedWarning: return "注意分心"
        case .criticalAlert: return "閉眼警報"
        }
    }

    private var ldwBadgeText: String {
        switch coordinator.packet.laneState.departureStatus {
        case .centered: return "車道置中"
        case .leftWarning: return "偏左警告"
        case .rightWarning: return "偏右警告"
        case .unavailable: return "車道搜尋"
        }
    }
}

private struct IntervalSpeedCard: View {
    let status: IntervalZoneStatus

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Label(status.zoneName, systemImage: "timer")
                    .font(.caption.bold())
                    .foregroundStyle(.orange)
                Spacer()
                Text("剩 \(Int(status.remainingMeters)) m")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.85))
            }
            HStack(spacing: 14) {
                VStack(alignment: .leading) {
                    Text("目前均速")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text("\(Int(status.currentAvgSpeedKmh.rounded())) km/h")
                        .font(.title3.bold().monospacedDigit())
                        .foregroundStyle(status.isOverAverageLimit ? .red : .green)
                }
                VStack(alignment: .leading) {
                    Text("安全建議")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text("≤ \(Int(status.suggestedMaxSpeedKmh.rounded())) km/h")
                        .font(.title3.bold().monospacedDigit())
                        .foregroundStyle(.cyan)
                }
                Spacer()
                Text("限 \(status.speedLimitKmh)")
                    .font(.caption.bold())
                    .padding(6)
                    .background(Circle().stroke(.red, lineWidth: 2.5))
                    .foregroundStyle(.white)
            }
            ProgressView(value: status.progressFraction)
                .tint(status.isOverAverageLimit ? .red : .cyan)
        }
        .padding(10)
        .background(Color.black.opacity(0.70), in: RoundedRectangle(cornerRadius: 14))
    }
}

private struct LimitSignBadge: View {
    let limit: Int
    let overspeed: Bool

    var body: some View {
        ZStack {
            Circle()
                .fill(Color.white)
                .frame(width: 48, height: 48)
            Circle()
                .stroke(overspeed ? Color.red : Color(red: 0.85, green: 0.14, blue: 0.14), lineWidth: 4.5)
                .frame(width: 48, height: 48)
            Text("\(limit)")
                .font(.system(size: 19, weight: .black, design: .rounded))
                .foregroundStyle(.black)
        }
    }
}

private struct StatusPill: View {
    let icon: String
    let text: String
    let color: Color

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
            Text(text)
        }
        .font(.caption2.bold())
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(color.opacity(0.22), in: Capsule())
        .overlay(Capsule().stroke(color.opacity(0.55), lineWidth: 1))
        .foregroundStyle(.white)
    }
}

private struct DockButton: View {
    let title: String
    let icon: String
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.white)
            }
            .frame(width: 64, height: 50)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        }
    }
}

struct MapPreviewBridge: UIViewRepresentable {
    @ObservedObject var coordinator: AppCoordinator

    func makeCoordinator() -> MapDelegate {
        MapDelegate()
    }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.showsUserLocation = true
        map.showsTraffic = true
        map.pointOfInterestFilter = .excludingAll
        return map
    }

    func updateUIView(_ uiView: MKMapView, context: Context) {
        let coord = CLLocationCoordinate2D(latitude: coordinator.packet.latitude, longitude: coordinator.packet.longitude)
        let region = MKCoordinateRegion(center: coord, latitudinalMeters: 900, longitudinalMeters: 900)
        uiView.setRegion(region, animated: true)
        uiView.overrideUserInterfaceStyle = coordinator.solarPeriod == .day ? .light : .dark

        uiView.removeOverlays(uiView.overlays)
        if let poly = coordinator.navManager.activeRoute?.polyline {
            uiView.addOverlay(poly)
        }
    }

    final class MapDelegate: NSObject, MKMapViewDelegate {
        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let polyline = overlay as? MKPolyline {
                let renderer = MKPolylineRenderer(polyline: polyline)
                renderer.strokeColor = UIColor.systemCyan
                renderer.lineWidth = 5.0
                return renderer
            }
            return MKOverlayRenderer(overlay: overlay)
        }
    }
}

struct FullMapNavigationView: View {
    @ObservedObject var coordinator: AppCoordinator

    var body: some View {
        ZStack(alignment: .topLeading) {
            MapPreviewBridge(coordinator: coordinator)
                .ignoresSafeArea()
            HStack {
                Button {
                    coordinator.setDisplayMode(.standard3D)
                } label: {
                    Label("返回 3D 座艙", systemImage: "chevron.left")
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(.ultraThinMaterial, in: Capsule())
                        .foregroundStyle(.white)
                }
                Spacer()
                Text("\(Int(coordinator.packet.speedKmh.rounded())) km/h")
                    .font(.title2.bold().monospacedDigit())
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                    .foregroundStyle(.cyan)
            }
            .padding()
        }
    }
}

struct NavigationSearchSheet: View {
    @ObservedObject var coordinator: AppCoordinator
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("快速目的地") {
                    if !coordinator.navManager.homeAddress.isEmpty {
                        Button("回家：\(coordinator.navManager.homeAddress)") {
                            let origin = CLLocationCoordinate2D(latitude: coordinator.packet.latitude, longitude: coordinator.packet.longitude)
                            coordinator.navManager.navigateToQuery(coordinator.navManager.homeAddress, from: origin)
                            dismiss()
                        }
                    }
                    if !coordinator.navManager.workAddress.isEmpty {
                        Button("公司：\(coordinator.navManager.workAddress)") {
                            let origin = CLLocationCoordinate2D(latitude: coordinator.packet.latitude, longitude: coordinator.packet.longitude)
                            coordinator.navManager.navigateToQuery(coordinator.navManager.workAddress, from: origin)
                            dismiss()
                        }
                    }
                    if coordinator.navManager.isNavigating {
                        Button("取消目前導航", role: .destructive) {
                            coordinator.navManager.cancelNavigation()
                            dismiss()
                        }
                    }
                }
                Section("搜尋結果") {
                    ForEach(coordinator.navManager.searchResults, id: \.self) { item in
                        Button {
                            let origin = CLLocationCoordinate2D(latitude: coordinator.packet.latitude, longitude: coordinator.packet.longitude)
                            coordinator.navManager.startRoute(to: item, from: origin)
                            dismiss()
                        } label: {
                            VStack(alignment: .leading) {
                                Text(item.name ?? "未知地點")
                                Text(item.placemark.title ?? "")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("導航搜尋")
            .searchable(text: $coordinator.navManager.searchQuery, prompt: "輸入目的地或地標")
            .onSubmit(of: .search) {
                let origin = CLLocationCoordinate2D(latitude: coordinator.packet.latitude, longitude: coordinator.packet.longitude)
                coordinator.navManager.search(query: coordinator.navManager.searchQuery, near: origin)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("關閉") { dismiss() }
                }
            }
        }
    }
}

struct SentryModeView: View {
    @ObservedObject var coordinator: AppCoordinator

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 22) {
                Image(systemName: "eye.trianglebadge.exclamationmark.fill")
                    .font(.system(size: 72))
                    .foregroundStyle(.red)
                Text("哨兵模式警戒中")
                    .font(.largeTitle.bold())
                    .foregroundStyle(.white)
                Text("IMU 震動感測 + 前方人形靠近自動抓拍存檔")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.7))

                List(coordinator.sentryManager.eventLog, id: \.self) { entry in
                    Text(entry)
                        .font(.caption.monospaced())
                        .listRowBackground(Color.white.opacity(0.06))
                        .foregroundStyle(.white)
                }
                .scrollContentBackground(.hidden)
                .frame(maxHeight: 200)

                Button {
                    coordinator.setDisplayMode(.standard3D)
                } label: {
                    Text("解除哨兵並返回座艙")
                        .font(.headline)
                        .padding(.horizontal, 28)
                        .padding(.vertical, 14)
                        .background(Color.cyan, in: Capsule())
                        .foregroundStyle(.black)
                }
            }
            .padding()
        }
    }
}
