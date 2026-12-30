import Foundation
import Combine
import AVFoundation
import Speech
import OmniDashCore

/// Hands-free Traditional Chinese voice copilot using on-device `SFSpeechRecognizer (zh-TW)`,
/// `AVSpeechSynthesizer` cooldown-gated alerts, offline `DTCKnowledgeBaseTW`, and
/// optional user-provided Gemini/OpenAI API key for open-ended automotive questions.
final class VoiceCopilotManager: ObservableObject {
    @Published private(set) var isListening: Bool = false
    @Published private(set) var lastTranscript: String = ""
    @Published private(set) var lastReply: String = "點擊麥克風說「切換鏡像 HUD」或「區間均速」"
    @Published var optionalLLMAPIKey: String = UserDefaults.standard.string(forKey: "omnidash_llm_key") ?? "" {
        didSet { UserDefaults.standard.set(optionalLLMAPIKey, forKey: "omnidash_llm_key") }
    }

    var onIntent: ((VoiceCommandIntent) -> Void)?

    private let synthesizer = AVSpeechSynthesizer()
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-TW"))
    private let audioEngine = AVAudioEngine()
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var lastAlertSpokenAt: [String: TimeInterval] = [:]

    func speak(_ text: String, cooldownKey: String? = nil, cooldownSeconds: TimeInterval = 5.0) {
        let now = CFAbsoluteTimeGetCurrent()
        if let key = cooldownKey {
            if let prev = lastAlertSpokenAt[key], (now - prev) < cooldownSeconds {
                return
            }
            lastAlertSpokenAt[key] = now
        }
        DispatchQueue.main.async {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .mixWithOthers])
            try? AVAudioSession.sharedInstance().setActive(true)
            let utterance = AVSpeechUtterance(string: text)
            utterance.voice = AVSpeechSynthesisVoice(language: "zh-TW")
            utterance.rate = 0.52
            self.synthesizer.speak(utterance)
        }
    }

    func toggleListening() {
        if isListening {
            stopListening()
        } else {
            startListening()
        }
    }

    func startListening() {
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            guard let self else { return }
            guard status == .authorized else {
                DispatchQueue.main.async { self.lastReply = "請先允許語音辨識權限" }
                return
            }
            DispatchQueue.main.async { self.beginRecognitionSession() }
        }
    }

    func stopListening() {
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionRequest = nil
        recognitionTask = nil
        isListening = false
    }

    private func beginRecognitionSession() {
        stopListening()
        guard let recognizer, recognizer.isAvailable else {
            lastReply = "語音辨識服務暫時無法使用"
            return
        }

        do {
            try AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker])
            try AVAudioSession.sharedInstance().setActive(true, options: .notifyOthersOnDeactivation)

            let req = SFSpeechAudioBufferRecognitionRequest()
            req.shouldReportPartialResults = true
            self.recognitionRequest = req

            let inputNode = audioEngine.inputNode
            let fmt = inputNode.outputFormat(forBus: 0)
            inputNode.installTap(onBus: 0, bufferSize: 1024, format: fmt) { buffer, _ in
                req.append(buffer)
            }
            audioEngine.prepare()
            try audioEngine.start()
            isListening = true
            lastTranscript = "聆聽中..."

            recognitionTask = recognizer.recognitionTask(with: req) { [weak self] result, error in
                guard let self else { return }
                if let result {
                    let text = result.bestTranscription.formattedString
                    DispatchQueue.main.async {
                        self.lastTranscript = text
                    }
                    if result.isFinal {
                        let intent = VoiceCommandRouter.parse(text)
                        DispatchQueue.main.async {
                            self.stopListening()
                            self.onIntent?(intent)
                        }
                    }
                } else if error != nil {
                    DispatchQueue.main.async { self.stopListening() }
                }
            }
        } catch {
            lastReply = "無法啟動麥克風：\(error.localizedDescription)"
            stopListening()
        }
    }

    func reply(_ text: String, speakIt: Bool = true) {
        DispatchQueue.main.async {
            self.lastReply = text
        }
        if speakIt {
            speak(text)
        }
    }

    func askOptionalLLM(prompt: String, contextSummary: String) {
        let key = optionalLLMAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            reply("已收到問題：「\(prompt)」。如需開放式 AI 問答，請於設定中填入自己的 Gemini API Key。", speakIt: true)
            return
        }
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent?key=\(key)") else { return }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let fullPrompt = "你是繁體中文車載語音副駕 OmniDash，請用 2 句內簡潔回答方便駕駛聽取。目前車況：\(contextSummary)。問題：\(prompt)"
        let payload: [String: Any] = [
            "contents": [["parts": [["text": fullPrompt]]]]
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: payload)

        URLSession.shared.dataTask(with: req) { [weak self] data, _, error in
            guard error == nil, let data,
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let candidates = root["candidates"] as? [[String: Any]],
                  let content = candidates.first?["content"] as? [String: Any],
                  let parts = content["parts"] as? [[String: Any]],
                  let text = parts.first?["text"] as? String else {
                self?.reply("AI 副駕連線失敗，請稍後再試。", speakIt: true)
                return
            }
            self?.reply(text.trimmingCharacters(in: .whitespacesAndNewlines), speakIt: true)
        }.resume()
    }
}
