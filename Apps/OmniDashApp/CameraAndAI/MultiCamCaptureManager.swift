import Foundation
import AVFoundation
import CoreVideo
import OmniDashCore

/// Coordinates dual-camera capture on iPhone 14 Pro Max using `AVCaptureMultiCamSession`
/// (rear wide 1080p30 for Road Vision + dashcam, front wide VGA 10fps for DMS + Air Gestures).
/// Strictly selects `isMultiCamSupported` formats and enforces `hardwareCost <= 1.0`,
/// gracefully falling back to single-camera mode on older devices or thermal throttling.
final class MultiCamCaptureManager: NSObject {
    var onRearFrame: ((CVPixelBuffer, CMTime) -> Void)?
    var onRearSampleBuffer: ((CMSampleBuffer) -> Void)?
    var onFrontFrame: ((CVPixelBuffer, TimeInterval) -> Void)?
    var onStatusMessage: ((String) -> Void)?

    private let sessionQueue = DispatchQueue(label: "com.omnidash.capture.session")
    private let rearOutputQueue = DispatchQueue(label: "com.omnidash.capture.rear", qos: .userInteractive)
    private let frontOutputQueue = DispatchQueue(label: "com.omnidash.capture.front", qos: .userInitiated)

    private var activeSession: AVCaptureSession?
    private var rearVideoOutput: AVCaptureVideoDataOutput?
    private var frontVideoOutput: AVCaptureVideoDataOutput?
    private var rearAudioOutput: AVCaptureAudioDataOutput?
    private var isMultiCamActive = false
    private var enableFrontCamera = true
    private var isRunning = false
    private var targetFrontFps = 10
    private var lastFrontEmitTime: TimeInterval = 0

    func start(enableFront: Bool, targetFrontFps: Int) {
        self.enableFrontCamera = enableFront
        self.targetFrontFps = targetFrontFps
        sessionQueue.async { [weak self] in
            self?.configureAndStart()
        }
    }

    func stop() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.activeSession?.stopRunning()
            self.activeSession = nil
            self.isRunning = false
            self.isMultiCamActive = false
        }
    }

    func updateThermalPolicy(_ tier: ThermalTier) {
        targetFrontFps = tier.targetFrontCabinFps
        let wantsFront = tier.enablesFrontCamera
        if wantsFront != enableFrontCamera && isRunning {
            enableFrontCamera = wantsFront
            sessionQueue.async { [weak self] in
                self?.activeSession?.stopRunning()
                self?.configureAndStart()
            }
        }
    }

    var previewSession: AVCaptureSession? {
        activeSession
    }

    private func configureAndStart() {
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
            onStatusMessage?("等待相機權限授權")
            return
        }

        if enableFrontCamera && AVCaptureMultiCamSession.isMultiCamSupported {
            if startMultiCamSession() {
                return
            }
        }
        startSingleRearSession()
    }

    private func startMultiCamSession() -> Bool {
        let session = AVCaptureMultiCamSession()
        session.beginConfiguration()

        guard
            let rearDevice = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
            let frontDevice = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front),
            let rearInput = try? AVCaptureDeviceInput(device: rearDevice),
            let frontInput = try? AVCaptureDeviceInput(device: frontDevice)
        else {
            session.commitConfiguration()
            return false
        }

        // Select efficient multi-cam-supported formats so hardwareCost stays comfortably <= 1.0
        selectFormat(on: rearDevice, targetWidth: 1920, maxFps: 30, requireMultiCam: true)
        selectFormat(on: frontDevice, targetWidth: 640, maxFps: 15, requireMultiCam: true)

        guard session.canAddInput(rearInput), session.canAddInput(frontInput) else {
            session.commitConfiguration()
            return false
        }
        session.addInputWithNoConnections(rearInput)
        session.addInputWithNoConnections(frontInput)

        let rearOutput = AVCaptureVideoDataOutput()
        rearOutput.alwaysDiscardsLateVideoFrames = true
        rearOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        rearOutput.setSampleBufferDelegate(self, queue: rearOutputQueue)

        let frontOutput = AVCaptureVideoDataOutput()
        frontOutput.alwaysDiscardsLateVideoFrames = true
        frontOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        frontOutput.setSampleBufferDelegate(self, queue: frontOutputQueue)

        guard session.canAddOutput(rearOutput), session.canAddOutput(frontOutput) else {
            session.commitConfiguration()
            return false
        }
        session.addOutputWithNoConnections(rearOutput)
        session.addOutputWithNoConnections(frontOutput)

        guard
            let rearPort = rearInput.ports(for: .video, sourceDeviceType: rearDevice.deviceType, sourceDevicePosition: .back).first,
            let frontPort = frontInput.ports(for: .video, sourceDeviceType: frontDevice.deviceType, sourceDevicePosition: .front).first
        else {
            session.commitConfiguration()
            return false
        }

        let rearConn = AVCaptureConnection(inputPorts: [rearPort], output: rearOutput)
        let frontConn = AVCaptureConnection(inputPorts: [frontPort], output: frontOutput)
        if rearConn.isVideoRotationAngleSupported(0) {
            rearConn.videoRotationAngle = 0
        }
        if frontConn.isVideoRotationAngleSupported(0) {
            frontConn.videoRotationAngle = 0
        }
        if frontConn.isVideoMirroringSupported {
            frontConn.isVideoMirrored = true
        }

        guard session.canAddConnection(rearConn), session.canAddConnection(frontConn) else {
            session.commitConfiguration()
            return false
        }
        session.addConnection(rearConn)
        session.addConnection(frontConn)

        // Optional audio input for dashcam recordings
        if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
           let audioDevice = AVCaptureDevice.default(for: .audio),
           let audioInput = try? AVCaptureDeviceInput(device: audioDevice),
           session.canAddInput(audioInput) {
            let audioOutput = AVCaptureAudioDataOutput()
            audioOutput.setSampleBufferDelegate(self, queue: rearOutputQueue)
            if session.canAddOutput(audioOutput) {
                session.addInputWithNoConnections(audioInput)
                session.addOutputWithNoConnections(audioOutput)
                if let audioPort = audioInput.ports.first {
                    let aConn = AVCaptureConnection(inputPorts: [audioPort], output: audioOutput)
                    if session.canAddConnection(aConn) {
                        session.addConnection(aConn)
                        self.rearAudioOutput = audioOutput
                    }
                }
            }
        }

        // Enforce hardware resource budget
        if session.hardwareCost > 1.0 || session.systemPressureCost > 1.0 {
            session.commitConfiguration()
            onStatusMessage?("雙鏡頭頻寬超限，降級為後單鏡頭")
            return false
        }

        session.commitConfiguration()
        self.rearVideoOutput = rearOutput
        self.frontVideoOutput = frontOutput
        self.activeSession = session
        self.isMultiCamActive = true
        self.isRunning = true
        session.startRunning()
        onStatusMessage?(String(format: "雙鏡頭已啟動 (硬體負載 %.0f%%)", session.hardwareCost * 100.0))
        return true
    }

    private func startSingleRearSession() {
        let session = AVCaptureSession()
        session.beginConfiguration()
        session.sessionPreset = .hd1280x720

        guard
            let rearDevice = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
            let rearInput = try? AVCaptureDeviceInput(device: rearDevice),
            session.canAddInput(rearInput)
        else {
            session.commitConfiguration()
            onStatusMessage?("找不到後置鏡頭（模擬器環境可啟用 Demo Drive）")
            return
        }
        session.addInput(rearInput)

        let rearOutput = AVCaptureVideoDataOutput()
        rearOutput.alwaysDiscardsLateVideoFrames = true
        rearOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        rearOutput.setSampleBufferDelegate(self, queue: rearOutputQueue)
        if session.canAddOutput(rearOutput) {
            session.addOutput(rearOutput)
            if let conn = rearOutput.connection(with: .video), conn.isVideoOrientationSupported {
                conn.videoOrientation = .landscapeRight
            }
        }

        session.commitConfiguration()
        self.rearVideoOutput = rearOutput
        self.frontVideoOutput = nil
        self.activeSession = session
        self.isMultiCamActive = false
        self.isRunning = true
        session.startRunning()
        onStatusMessage?(enableFrontCamera ? "單鏡頭模式運行中" : "溫控保護：僅啟用後鏡頭")
    }

    private func selectFormat(on device: AVCaptureDevice, targetWidth: Int32, maxFps: Double, requireMultiCam: Bool) {
        let candidates = device.formats.filter { fmt in
            if requireMultiCam && !fmt.isMultiCamSupported { return false }
            let dims = CMVideoFormatDescriptionGetDimensions(fmt.formatDescription)
            let supportsFps = fmt.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= maxFps && $0.minFrameRate <= maxFps }
            return dims.width <= targetWidth && dims.width >= 480 && supportsFps
        }
        guard let best = candidates.sorted(by: {
            let d0 = CMVideoFormatDescriptionGetDimensions($0.formatDescription)
            let d1 = CMVideoFormatDescriptionGetDimensions($1.formatDescription)
            return d0.width > d1.width
        }).first else { return }

        do {
            try device.lockForConfiguration()
            device.activeFormat = best
            let duration = CMTime(value: 1, timescale: CMTimeScale(maxFps))
            device.activeVideoMinFrameDuration = duration
            device.activeVideoMaxFrameDuration = duration
            device.unlockForConfiguration()
        } catch {
            // Keep default active format if lock fails
        }
    }
}

extension MultiCamCaptureManager: AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        if output === rearAudioOutput {
            onRearSampleBuffer?(sampleBuffer)
            return
        }

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)

        if output === rearVideoOutput {
            onRearSampleBuffer?(sampleBuffer)
            onRearFrame?(pixelBuffer, pts)
        } else if output === frontVideoOutput {
            guard targetFrontFps > 0 else { return }
            let now = CFAbsoluteTimeGetCurrent()
            let minInterval = 1.0 / Double(targetFrontFps)
            if now - lastFrontEmitTime >= minInterval {
                lastFrontEmitTime = now
                onFrontFrame?(pixelBuffer, now)
            }
        }
    }
}
