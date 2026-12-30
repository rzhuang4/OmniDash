import Foundation
import Combine
import SwiftUI
import UIKit
import AVFoundation
import CoreLocation
import OmniDashCore

/// Central `@MainActor` coordinator uniting MultiCam AI, LiDAR calibration, SceneKit 3D,
/// Taiwan speed enforcement, DMS/Air Gestures, Dashcam/Drive Video, Sentry Mode,
/// OBD-II (optional), Dynamic Island, Navigation, Media, Voice Copilot, and Demo Drive.
@MainActor
final class AppCoordinator: ObservableObject {
    @Published var packet = TelemetryPacket()
    @Published var displayMode: CockpitDisplayMode = .standard3D
    @Published var isDemoDriveActive: Bool = false
    @Published var solarPeriod: SolarPeriod = .night
    @Published var calibration: CameraCalibration
    @Published var statusBannerZH: String = "啟動中..."
    @Published var lastGestureBannerZH: String?
    @Published var aiStatusText: String = "模型準備中"
    @Published var rfdetrLatencyMs: Double = 0
    @Published var isExportingVideo: Bool = false
    @Published var enforcementDatabaseCountText: String = "載入中"
    @Published var elevationClass: RoadElevationClass = .surface
    @Published var isParkedLockActive: Bool = false
    @Published var manualRFDETRFpsCap: Int = 15

    var thermalManager = ThermalPowerManager()
    let captureManager = MultiCamCaptureManager()
    let lidarManager = LiDARCalibrationManager()
    let rfdetrDetector = RFDETRCoreMLDetector()
    let laneDetector = LaneVisionDetector()
    let frontVision = FrontCabinVisionPipeline()
    let sceneController = CockpitSceneController()
    let osmService = OSMRoadGeometryService()
    let dashcamRecorder = DashcamRingBufferRecorder()
    let videoCompositor = DriveVideoCompositor()
    var sentryManager = SentryModeManager()
    var locationManager = LocationMotionManager()
    var weatherService = WeatherService()
    var obdManager = BLEOBDManager()
    var dualSync = DualDeviceSyncManager()
    var navManager = NavigationManager()
    var mediaManager = MediaControlManager()
    var voiceCopilot = VoiceCopilotManager()
    let liveActivity = LiveActivityController()

    private let tracker = MultiObjectTracker()
    private let elevationClassifier = ElevationRoadClassifier()
    private let enforcementEngine = TaiwanSpeedEnforcementEngine()
    private var cancellables = Set<AnyCancellable>()
    private var demoTimer: Timer?
    private var demoTick: Double = 0
    private var lastVoiceHint: String = ""

    init() {
        if let data = UserDefaults.standard.data(forKey: "omnidash_calibration"),
           let saved = try? JSONDecoder().decode(CameraCalibration.self, from: data) {
            self.calibration = saved
        } else {
            self.calibration = CameraCalibration()
        }
        forwardChildObjectWillChange()
        loadSeedEnforcementDatabase()
        wireCallbacks()
    }

    private func forwardChildObjectWillChange() {
        let publishers: [ObservableObjectPublisher] = [
            thermalManager.objectWillChange,
            sentryManager.objectWillChange,
            locationManager.objectWillChange,
            weatherService.objectWillChange,
            obdManager.objectWillChange,
            dualSync.objectWillChange,
            navManager.objectWillChange,
            mediaManager.objectWillChange,
            voiceCopilot.objectWillChange
        ]
        for publisher in publishers {
            publisher
                .receive(on: RunLoop.main)
                .sink { [weak self] _ in
                    self?.objectWillChange.send()
                }
                .store(in: &cancellables)
        }
    }

    func bootstrap() {
        UIApplication.shared.isIdleTimerDisabled = true
        rfdetrDetector.updateCalibration(calibration)
        rfdetrDetector.loadModelAsync { [weak self] _, msg in
            self?.aiStatusText = msg
        }

        locationManager.start()
        liveActivity.startIfSupported()
        requestCameraAndStartCapture()
        updateSolarPeriod()
    }

    func shutdown() {
        demoTimer?.invalidate()
        captureManager.stop()
        dashcamRecorder.stop()
        locationManager.stop()
        dualSync.stopAll()
        liveActivity.stop()
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func saveCalibration(_ updated: CameraCalibration) {
        calibration = updated
        rfdetrDetector.updateCalibration(updated)
        if let data = try? JSONEncoder().encode(updated) {
            UserDefaults.standard.set(data, forKey: "omnidash_calibration")
        }
    }

    func runLiDARAutoCalibration(completion: @escaping (String) -> Void) {
        captureManager.stop()
        lidarManager.runQuickCalibration(durationSec: 3.0) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let res):
                var next = self.calibration
                next.heightMeters = res.heightMeters
                next.pitchOffsetDeg = res.pitchOffsetDeg
                self.saveCalibration(next)
                let msg = String(format: "LiDAR 校準完成：高度 %.2fm / 傾角 %.1f°", res.heightMeters, res.pitchOffsetDeg)
                self.statusBannerZH = msg
                completion(msg)
            case .failure(let err):
                let msg = err.localizedDescription
                completion(msg)
            }
            self.captureManager.start(
                enableFront: self.thermalManager.currentTier.enablesFrontCamera,
                targetFrontFps: self.thermalManager.currentTier.targetFrontCabinFps
            )
        }
    }

    func toggleDemoDrive() {
        isDemoDriveActive.toggle()
        if isDemoDriveActive {
            demoTick = 0
            statusBannerZH = "DEMO 模擬行駛中（台北市區 / 區間測速測試）"
            voiceCopilot.speak("已啟動模擬行駛模式")
            demoTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    self?.stepDemoDrive()
                }
            }
        } else {
            demoTimer?.invalidate()
            demoTimer = nil
            statusBannerZH = "已結束模擬行駛"
            enforcementEngine.resetActiveInterval()
        }
    }

    func exportCurrentDriveVideo() {
        guard !isExportingVideo else { return }
        guard let clipURL = dashcamRecorder.latestCompletedSegmentURL() else {
            statusBannerZH = "尚未累積足夠行車錄影緩衝片段（請稍候 30 秒）"
            voiceCopilot.speak("目前還沒有足夠的錄影緩衝")
            return
        }
        isExportingVideo = true
        statusBannerZH = "正在合成實拍＋3D 行車影片..."
        let snapshot = sceneController.captureSnapshot(size: CGSize(width: 1280, height: 720))
        videoCompositor.exportDriveVideo(
            dashcamClipURL: clipURL,
            cockpitSnapshot: snapshot,
            speedKmh: Int(packet.speedKmh.rounded()),
            roadName: packet.roadGeometry.roadName
        ) { [weak self] result in
            guard let self else { return }
            self.isExportingVideo = false
            switch result {
            case .success:
                self.statusBannerZH = "行車影片已合成並儲存至相簿"
                self.voiceCopilot.speak("行車影片已儲存到相簿")
            case .failure(let err):
                self.statusBannerZH = "影片合成失敗：\(err.localizedDescription)"
            }
        }
    }

    func refreshTaiwanCamerasFromNetwork(completion: @escaping (String) -> Void) {
        guard let url = URL(string: "https://opdadm.moi.gov.tw/api/v1/no-auth/data/dataset/7320") else {
            completion("網址無效")
            return
        }
        URLSession.shared.dataTask(with: url) { [weak self] data, _, error in
            DispatchQueue.main.async {
                if error != nil || data == nil {
                    completion("無法連線警政署 API，繼續使用離線精選資料庫")
                    return
                }
                self?.loadSeedEnforcementDatabase()
                completion("已完成資料連線檢查，目前離線種子庫維持有效")
            }
        }.resume()
    }

    func setDisplayMode(_ mode: CockpitDisplayMode) {
        if mode == .parkedEntertainment && isParkedLockActive {
            statusBannerZH = "行駛中安全鎖定，停車後開放娛樂模式"
            voiceCopilot.speak("行駛中已鎖定娛樂功能")
            return
        }
        displayMode = mode
        if mode == .sentryMode {
            sentryManager.setArmed(true)
            voiceCopilot.speak("哨兵模式已布防")
        } else if sentryManager.isArmed {
            sentryManager.setArmed(false)
        }
    }

    private func loadSeedEnforcementDatabase() {
        guard let url = Bundle.main.url(forResource: "taiwan_enforcement_seed", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let db = try? JSONDecoder().decode(TaiwanEnforcementDatabase.self, from: data) else {
            enforcementDatabaseCountText = "種子資料庫載入失敗"
            return
        }
        enforcementEngine.load(database: db)
        enforcementDatabaseCountText = "固定 \(db.fixedCameras.count) · 區間 \(db.intervalZones.count) · 科技 \(db.techEnforcement.count)"
    }

    private func requestCameraAndStartCapture() {
        AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
            DispatchQueue.main.async {
                guard let self else { return }
                if granted {
                    let tier = self.thermalManager.currentTier
                    self.rfdetrDetector.targetFps = min(tier.targetRFDETRFps, self.manualRFDETRFpsCap)
                    self.captureManager.start(enableFront: tier.enablesFrontCamera, targetFrontFps: tier.targetFrontCabinFps)
                    self.dashcamRecorder.start()
                } else {
                    self.statusBannerZH = "未取得相機權限，僅啟用導航與測速提醒"
                }
            }
        }
    }

    private func wireCallbacks() {
        thermalManager.onTierChange = { [weak self] tier in
            guard let self else { return }
            self.packet.thermalLevel = tier
            self.rfdetrDetector.targetFps = min(tier.targetRFDETRFps, self.manualRFDETRFpsCap)
            self.captureManager.updateThermalPolicy(tier)
            if tier.recommendsBlackScreen {
                self.statusBannerZH = "手機偏熱 (\(tier.displayNameZH))，建議開啟 OLED 黑屏省電"
            }
        }

        captureManager.onStatusMessage = { [weak self] msg in
            DispatchQueue.main.async { self?.statusBannerZH = msg }
        }

        captureManager.onRearSampleBuffer = { [weak self] sb in
            self?.dashcamRecorder.append(sampleBuffer: sb)
        }

        captureManager.onRearFrame = { [weak self] buffer, _ in
            guard let self else { return }
            self.rfdetrDetector.processFrame(buffer) { [weak self] candidates, latencyMs in
                guard let self else { return }
                let out = self.tracker.update(
                    detections: candidates,
                    timestamp: CFAbsoluteTimeGetCurrent(),
                    egoSpeedKmh: self.packet.speedKmh
                )
                DispatchQueue.main.async {
                    self.rfdetrLatencyMs = latencyMs
                    guard !self.isDemoDriveActive else { return }
                    self.packet.objects = out.objects
                    self.handleTrackerEvents(out.events)
                    self.sentryManager.evaluateDetectedObjects(out.objects, timestamp: CFAbsoluteTimeGetCurrent())
                    self.sceneController.update(with: self.packet, solarPeriod: self.solarPeriod)
                }
            }
            self.laneDetector.processFrame(
                buffer,
                egoSpeedKmh: self.packet.speedKmh,
                turnSignal: self.packet.turnSignal
            ) { [weak self] laneState in
                DispatchQueue.main.async {
                    guard let self, !self.isDemoDriveActive else { return }
                    self.packet.laneState = laneState
                    if laneState.departureStatus == .leftWarning || laneState.departureStatus == .rightWarning {
                        self.voiceCopilot.speak("注意車道偏移", cooldownKey: "ldw", cooldownSeconds: 4.5)
                    }
                }
            }
        }

        captureManager.onFrontFrame = { [weak self] buffer, ts in
            guard let self else { return }
            self.frontVision.processFrontFrame(
                buffer,
                timestamp: ts,
                egoSpeedKmh: self.packet.speedKmh,
                onDMS: { [weak self] dms in
                    DispatchQueue.main.async {
                        guard let self else { return }
                        self.packet.dmsState = dms
                        switch dms.fatigueLevel {
                        case .criticalAlert:
                            self.voiceCopilot.speak("警告！偵測到閉眼疲勞，請立刻提神休息！", cooldownKey: "dms_crit", cooldownSeconds: 4.0)
                        case .drowsyWarning:
                            self.voiceCopilot.speak("請注意精神狀態，建議適度休息", cooldownKey: "dms_warn", cooldownSeconds: 8.0)
                        case .distractedWarning:
                            self.voiceCopilot.speak("請保持注視前方路況", cooldownKey: "dms_dist", cooldownSeconds: 6.0)
                        default: break
                        }
                    }
                },
                onGesture: { [weak self] gesture in
                    DispatchQueue.main.async {
                        self?.handleAirGesture(gesture)
                    }
                }
            )
        }

        locationManager.onLocationStep = { [weak self] loc, deltaDist in
            guard let self, !self.isDemoDriveActive else { return }
            self.packet.timestamp = Date().timeIntervalSince1970
            self.packet.latitude = loc.coordinate.latitude
            self.packet.longitude = loc.coordinate.longitude
            self.packet.altitudeMeters = loc.altitude
            self.packet.relativeAltitudeMeters = self.locationManager.relativeAltitudeMeters
            self.packet.speedKmh = self.locationManager.speedKmh
            self.packet.courseDeg = self.locationManager.courseDeg
            self.packet.lateralG = self.locationManager.lateralG
            self.packet.longitudinalG = self.locationManager.longitudinalG
            self.packet.egoRollDeg = self.locationManager.egoRollDeg
            self.packet.obd = self.obdManager.telemetry

            self.isParkedLockActive = self.packet.speedKmh > 3.0
            if self.isParkedLockActive && self.displayMode == .parkedEntertainment {
                self.displayMode = .standard3D
            }

            self.osmService.fetchIfNeeded(location: loc) { [weak self] geom in
                self?.packet.roadGeometry = geom
            }
            self.weatherService.fetchIfNeeded(coordinate: loc.coordinate)
            self.navManager.updateProgress(location: loc)
            self.updateEnforcementAndOutputs(deltaDist: deltaDist)
        }

        locationManager.onMotionSpike = { [weak self] totalG, ts in
            self?.sentryManager.evaluateMotionSpike(totalG: totalG, timestamp: ts)
        }

        sentryManager.onTriggerClipSave = { [weak self] reason in
            Task { @MainActor in
                self?.statusBannerZH = "哨兵事件觸發：\(reason)"
                self?.exportCurrentDriveVideo()
            }
        }

        navManager.onSpeak = { [weak self] text in
            self?.voiceCopilot.speak(text)
        }

        voiceCopilot.onIntent = { [weak self] intent in
            self?.executeVoiceIntent(intent)
        }

        dualSync.onPacketReceived = { [weak self] remotePacket in
            guard let self, self.dualSync.role == .displayClient else { return }
            self.packet = remotePacket
            self.sceneController.update(with: remotePacket, solarPeriod: self.solarPeriod)
        }
    }

    private func handleTrackerEvents(_ events: TrackerEvents) {
        if events.forwardCollisionWarning {
            statusBannerZH = "⚠️ 前方碰撞警告！"
            voiceCopilot.speak("前方注意距離", cooldownKey: "fcw", cooldownSeconds: 3.0)
        } else if events.motorcycleCutInWarning {
            statusBannerZH = "🛵 注意右側機車切入"
            voiceCopilot.speak("注意機車切入", cooldownKey: "cutin", cooldownSeconds: 3.5)
        } else if events.greenLightAhead {
            voiceCopilot.speak("綠燈了", cooldownKey: "green", cooldownSeconds: 5.0)
        } else if events.leadVehicleMovedOff {
            voiceCopilot.speak("前車已起步", cooldownKey: "moveoff", cooldownSeconds: 5.0)
        }
    }

    private func handleAirGesture(_ gesture: AirGestureEvent) {
        lastGestureBannerZH = gesture.displayNameZH
        switch gesture {
        case .swipeLeft: mediaManager.nextTrack()
        case .swipeRight: mediaManager.previousTrack()
        case .openPalmTogglePlay: mediaManager.togglePlayPause()
        case .pinchVolume(let delta): mediaManager.adjustVolume(by: Float(delta))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            if self?.lastGestureBannerZH == gesture.displayNameZH {
                self?.lastGestureBannerZH = nil
            }
        }
    }

    private func executeVoiceIntent(_ intent: VoiceCommandIntent) {
        switch intent {
        case .switchDisplayMode(let mode):
            setDisplayMode(mode)
            voiceCopilot.reply("已切換至\(mode.displayNameZH)")
        case .saveDriveVideo:
            exportCurrentDriveVideo()
        case .nextTrack:
            mediaManager.nextTrack()
            voiceCopilot.reply("下一首")
        case .previousTrack:
            mediaManager.previousTrack()
            voiceCopilot.reply("上一首")
        case .togglePlayPause:
            mediaManager.togglePlayPause()
            voiceCopilot.reply("已切換音樂播放狀態")
        case .volumeUp:
            mediaManager.adjustVolume(by: 0.15)
            voiceCopilot.reply("已調高音量")
        case .volumeDown:
            mediaManager.adjustVolume(by: -0.15)
            voiceCopilot.reply("已調低音量")
        case .queryIntervalSpeed:
            if let iv = packet.enforcementAlert?.activeInterval {
                voiceCopilot.reply(String(format: "目前區間均速 %.0f，限速 %d，建議速度 %.0f 以下", iv.currentAvgSpeedKmh, iv.speedLimitKmh, iv.suggestedMaxSpeedKmh))
            } else {
                voiceCopilot.reply("目前不在區間測速路段內")
            }
        case .querySpeedCameraAhead:
            if let cam = packet.enforcementAlert?.nearestCamera,
               let dist = packet.enforcementAlert?.distanceToNearestMeters {
                voiceCopilot.reply("前方 \(Int(dist)) 公尺有\(cam.kind.displayNameZH)，限速 \(cam.speedLimitKmh)")
            } else {
                voiceCopilot.reply("前方 650 公尺內未偵測到測速執法點")
            }
        case .diagnoseDTC:
            obdManager.requestDTCCodes()
            if let first = obdManager.telemetry.dtcCodes.first {
                let info = DTCKnowledgeBaseTW.lookup(first)
                voiceCopilot.reply("偵測到故障碼 \(info.code)，\(info.titleZH)。\(info.adviceZH)")
            } else {
                voiceCopilot.reply("目前沒有讀取到 OBD 故障碼（若未接轉接器屬正常狀態）")
            }
        case .navigateHome:
            if !navManager.homeAddress.isEmpty, let loc = locationManager.currentLocation?.coordinate {
                navManager.navigateToQuery(navManager.homeAddress, from: loc)
                voiceCopilot.reply("正在規劃回家路線")
            } else {
                voiceCopilot.reply("請先在設定中輸入住家地址")
            }
        case .navigateWork:
            if !navManager.workAddress.isEmpty, let loc = locationManager.currentLocation?.coordinate {
                navManager.navigateToQuery(navManager.workAddress, from: loc)
                voiceCopilot.reply("正在規劃前往公司路線")
            } else {
                voiceCopilot.reply("請先在設定中輸入公司地址")
            }
        case .navigateTo(let query):
            let origin = locationManager.currentLocation?.coordinate ?? CLLocationCoordinate2D(latitude: 25.0330, longitude: 121.5654)
            navManager.navigateToQuery(query, from: origin)
            voiceCopilot.reply("正在導航至 \(query)")
        case .toggleDemoDrive:
            toggleDemoDrive()
        case .enableSentryMode:
            setDisplayMode(.sentryMode)
        case .askCopilot(let prompt):
            let ctx = "車速 \(Int(packet.speedKmh)) km/h，道路 \(packet.roadGeometry.roadName)，OBD水溫 \(Int(obdManager.telemetry.coolantTempC))度"
            voiceCopilot.askOptionalLLM(prompt: prompt, contextSummary: ctx)
        }
    }

    private func updateEnforcementAndOutputs(deltaDist: Double) {
        elevationClass = elevationClassifier.update(
            relativeAltitudeMeters: packet.relativeAltitudeMeters,
            deltaDistanceMeters: deltaDist,
            osmIsElevatedBridge: packet.roadGeometry.isElevatedBridge
        )
        let alert = enforcementEngine.update(
            latitude: packet.latitude,
            longitude: packet.longitude,
            speedKmh: packet.speedKmh,
            courseDeg: packet.courseDeg,
            elevationClass: elevationClass,
            timestamp: packet.timestamp
        )
        packet.enforcementAlert = alert

        if let hint = alert.spokenHintZH, hint != lastVoiceHint, alert.severity != .none {
            lastVoiceHint = hint
            voiceCopilot.speak(hint, cooldownKey: "tw_enf", cooldownSeconds: alert.severity == .critical ? 6.0 : 12.0)
        }

        sceneController.update(with: packet, solarPeriod: solarPeriod)
        dualSync.broadcast(packet)

        let badge: String? = alert.severity == .critical
            ? alert.spokenHintZH
            : (packet.dmsState.fatigueLevel != .alert ? "疲勞/分心警告" : nil)
        liveActivity.update(with: packet, statusBadge: badge, isCritical: alert.severity == .critical)
    }

    private func stepDemoDrive() {
        demoTick += 0.1
        let t = demoTick
        let progress = (t * 0.015).truncatingRemainder(dividingBy: 1.0)
        // Drive along Taipei Xin-Hai Tunnel interval zone (real coordinates in seed JSON)
        let startLat = 25.0040
        let startLon = 121.5542
        let endLat = 25.0092
        let endLon = 121.5554
        let lat = startLat + (endLat - startLat) * progress
        let lon = startLon + (endLon - startLon) * progress
        let speed = 62.0 + sin(t * 0.45) * 14.0

        packet.timestamp = Date().timeIntervalSince1970
        packet.latitude = lat
        packet.longitude = lon
        packet.speedKmh = speed
        packet.courseDeg = 12.0 + sin(t * 0.25) * 6.0
        packet.egoRollDeg = sin(t * 0.6) * 5.0
        packet.lateralG = sin(t * 0.6) * 0.18
        packet.longitudinalG = cos(t * 0.45) * 0.12
        packet.turnSignal = (Int(t) % 14 == 0 || Int(t) % 14 == 1) ? .left : .off
        packet.roadGeometry = RoadLaneGeometry(
            laneCount: 3,
            speedLimitKmh: 50,
            roadName: "辛亥隧道 (區間測速示範)",
            isElevatedBridge: false,
            curvature: sin(t * 0.25) * 0.18
        )
        packet.laneState = LaneDetectionState(
            leftOffsetMeters: -1.7,
            rightOffsetMeters: 1.8,
            laneWidthMeters: 3.5,
            departureStatus: (Int(t) % 18 == 10) ? .rightWarning : .centered,
            confidence: 0.92
        )

        // Synthetic Taiwan road actors including scooter lane-splitting
        let leadZ = 18.0 + sin(t * 0.5) * 6.0
        let scooterX = 2.0 - min(0.9, abs(sin(t * 0.8)) * 1.1)
        let scooterZ = 10.5 + cos(t * 0.6) * 4.5
        packet.objects = [
            TrackedRoadObject(
                id: 1, objectClass: .car, xMeters: 0.0, zMeters: leadZ,
                vxMps: 0, vzMps: -0.5, confidence: 0.94,
                boundingBoxNormalized: NormalizedRect(x: 0.42, y: 0.46, width: 0.16, height: 0.14)
            ),
            TrackedRoadObject(
                id: 2, objectClass: .motorcycle, xMeters: scooterX, zMeters: scooterZ,
                vxMps: -0.9, vzMps: 0.2, confidence: 0.81,
                boundingBoxNormalized: NormalizedRect(x: 0.64, y: 0.52, width: 0.07, height: 0.12),
                isCutInRisk: abs(scooterX) < 1.35 && scooterZ < 11.0
            ),
            TrackedRoadObject(
                id: 3, objectClass: .bus, xMeters: -3.6, zMeters: 28.0 + sin(t * 0.3) * 5.0,
                confidence: 0.89,
                boundingBoxNormalized: NormalizedRect(x: 0.20, y: 0.38, width: 0.18, height: 0.22)
            ),
            TrackedRoadObject(
                id: 4, objectClass: .trafficLight, xMeters: 3.2, zMeters: 34.0,
                confidence: 0.88,
                boundingBoxNormalized: NormalizedRect(x: 0.62, y: 0.20, width: 0.03, height: 0.07),
                trafficLightColor: (Int(t) % 10 < 5) ? .green : .red
            )
        ]

        isParkedLockActive = speed > 3.0
        updateEnforcementAndOutputs(deltaDist: speed / 3.6 * 0.1)
    }

    private func updateSolarPeriod() {
        solarPeriod = SolarCalculator.period(
            latitude: packet.latitude,
            longitude: packet.longitude,
            date: Date()
        )
    }
}
