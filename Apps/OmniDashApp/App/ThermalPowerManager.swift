import Foundation
import Combine
import OmniDashCore

/// Monitors `ProcessInfo.thermalState` and maps iPhone 14 Pro Max temperature into
/// the 4-tier thermal governor throttling RF-DETR FPS and front-camera MultiCam capture.
final class ThermalPowerManager: ObservableObject {
    @Published private(set) var currentTier: ThermalTier = .nominal
    var onTierChange: ((ThermalTier) -> Void)?

    private var observer: NSObjectProtocol?

    init() {
        evaluateThermalState()
        observer = NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.evaluateThermalState()
        }
    }

    deinit {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    private func evaluateThermalState() {
        let state = ProcessInfo.processInfo.thermalState
        let mapped: ThermalTier
        switch state {
        case .nominal: mapped = .nominal
        case .fair: mapped = .fair
        case .serious: mapped = .serious
        case .critical: mapped = .critical
        @unknown default: mapped = .fair
        }
        if mapped != currentTier || observer == nil {
            currentTier = mapped
            onTierChange?(mapped)
        }
    }
}
