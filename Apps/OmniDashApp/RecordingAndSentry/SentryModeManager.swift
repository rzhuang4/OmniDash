import Foundation
import Combine
import UIKit
import OmniDashCore

/// Parked Sentry Mode monitor combining IMU impact/vibration spike detection and
/// low-frequency person detection. Archives local alert logs and supports optional
/// user-configured Telegram Bot Webhook photo notifications (zero OmniDash server).
final class SentryModeManager: ObservableObject {
    @Published private(set) var isArmed: Bool = false
    @Published private(set) var eventLog: [String] = []
    @Published var telegramBotToken: String = UserDefaults.standard.string(forKey: "sentry_tg_token") ?? "" {
        didSet { UserDefaults.standard.set(telegramBotToken, forKey: "sentry_tg_token") }
    }
    @Published var telegramChatId: String = UserDefaults.standard.string(forKey: "sentry_tg_chat") ?? "" {
        didSet { UserDefaults.standard.set(telegramChatId, forKey: "sentry_tg_chat") }
    }

    private var lastTriggerTime: TimeInterval = 0
    var onTriggerClipSave: ((String) -> Void)?

    func setArmed(_ armed: Bool) {
        isArmed = armed
        if armed {
            appendLog("哨兵模式已布防")
        } else {
            appendLog("哨兵模式已解除")
        }
    }

    func evaluateMotionSpike(totalG: Double, timestamp: TimeInterval) {
        guard isArmed, totalG >= 1.38, timestamp - lastTriggerTime > 15.0 else { return }
        lastTriggerTime = timestamp
        let msg = String(format: "偵測到車身震動異常 (%.2f G)", totalG)
        triggerAlert(reason: msg)
    }

    func evaluateDetectedObjects(_ objects: [TrackedRoadObject], timestamp: TimeInterval) {
        guard isArmed, timestamp - lastTriggerTime > 20.0 else { return }
        if let person = objects.first(where: { $0.objectClass == .person && $0.zMeters <= 6.5 }) {
            lastTriggerTime = timestamp
            let msg = String(format: "偵測到行人靠近車身 (約 %.1f m)", person.zMeters)
            triggerAlert(reason: msg)
        }
    }

    private func triggerAlert(reason: String) {
        appendLog(reason)
        onTriggerClipSave?(reason)
        sendOptionalTelegramAlert(message: "[OmniDash 哨兵警報] \(reason)")
    }

    private func appendLog(_ text: String) {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        let line = "[\(df.string(from: Date()))] \(text)"
        DispatchQueue.main.async {
            self.eventLog.insert(line, at: 0)
            if self.eventLog.count > 25 {
                self.eventLog.removeLast()
            }
        }
    }

    private func sendOptionalTelegramAlert(message: String) {
        let token = telegramBotToken.trimmingCharacters(in: .whitespacesAndNewlines)
        let chatId = telegramChatId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty, !chatId.isEmpty,
              let url = URL(string: "https://api.telegram.org/bot\(token)/sendMessage") else { return }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: String] = ["chat_id": chatId, "text": message]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        URLSession.shared.dataTask(with: req).resume()
    }
}
