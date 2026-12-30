import Foundation

public enum VoiceCommandIntent: Equatable, Sendable {
    case switchDisplayMode(CockpitDisplayMode)
    case saveDriveVideo
    case nextTrack
    case previousTrack
    case togglePlayPause
    case volumeUp
    case volumeDown
    case queryIntervalSpeed
    case querySpeedCameraAhead
    case diagnoseDTC
    case navigateHome
    case navigateWork
    case navigateTo(query: String)
    case toggleDemoDrive
    case enableSentryMode
    case askCopilot(prompt: String)
}

/// Deterministic Traditional Chinese voice command router for safe, hands-free driving.
public enum VoiceCommandRouter {
    public static func parse(_ utterance: String) -> VoiceCommandIntent {
        let text = utterance
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: " ", with: "")

        guard !text.isEmpty else {
            return .askCopilot(prompt: "")
        }

        // Display modes
        if containsAny(text, ["鏡像", "hud", "抬頭顯示"]) {
            return .switchDisplayMode(.mirrorHUD)
        }
        if containsAny(text, ["黑屏", "關螢幕", "省電模式", "暗屏"]) {
            return .switchDisplayMode(.oledBlackScreen)
        }
        if containsAny(text, ["全螢幕地圖", "開地圖", "看地圖"]) {
            return .switchDisplayMode(.fullMap)
        }
        if containsAny(text, ["哨兵", "看車", "防盜"]) {
            return .enableSentryMode
        }
        if containsAny(text, ["3d座艙", "回主畫面", "正常模式", "結束hud", "關閉黑屏"]) {
            return .switchDisplayMode(.standard3D)
        }

        // Dashcam & video
        if containsAny(text, ["存影片", "儲存影片", "鎖定錄影", "行車影片", "保存影片"]) {
            return .saveDriveVideo
        }

        // Media & volume
        if containsAny(text, ["下一首", "切歌", "換歌", "跳過"]) {
            return .nextTrack
        }
        if containsAny(text, ["上一首", "前一首"]) {
            return .previousTrack
        }
        if containsAny(text, ["暫停", "停播", "播放音樂", "繼續播"]) {
            return .togglePlayPause
        }
        if containsAny(text, ["大聲", "音量加", "調高音量", "聲音大"]) {
            return .volumeUp
        }
        if containsAny(text, ["小聲", "音量減", "調低音量", "聲音小"]) {
            return .volumeDown
        }

        // Taiwan enforcement queries
        if containsAny(text, ["區間均速", "平均車速", "區間測速", "區間還有"]) {
            return .queryIntervalSpeed
        }
        if containsAny(text, ["前面有測速", "測速照相", "科技執法", "照相機"]) {
            return .querySpeedCameraAhead
        }

        // OBD diagnostics
        if containsAny(text, ["故障碼", "引擎燈", "檢查車況", "診斷", "dtc"]) {
            return .diagnoseDTC
        }

        // Demo drive
        if containsAny(text, ["模擬行駛", "demo", "演示模式"]) {
            return .toggleDemoDrive
        }

        // Navigation
        if containsAny(text, ["導航回家", "我要回家", "帶我回家"]) {
            return .navigateHome
        }
        if containsAny(text, ["導航去公司", "導航公司", "帶我去公司"]) {
            return .navigateWork
        }
        for prefix in ["導航到", "導航去", "我要去", "帶我去"] {
            if let range = text.range(of: prefix) {
                let dest = String(text[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !dest.isEmpty {
                    return .navigateTo(query: dest)
                }
            }
        }

        return .askCopilot(prompt: utterance.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func containsAny(_ text: String, _ keywords: [String]) -> Bool {
        keywords.contains { text.contains($0) }
    }
}
