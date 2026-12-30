/**
 * Offline zh-TW Speech Synthesis, Web Audio automotive chimes, and Copilot router.
 * Supports optional client-side Gemini API key (stored strictly in localStorage).
 */

import { lookupDTC } from "./dtc_tw.js";

export class VoiceAudioEngine {
  constructor() {
    this.voiceEnabled = true;
    this.chimeEnabled = true;
    this.audioCtx = null;
    this.lastAlertKey = "";
    this.lastAlertMs = 0;
    this.cooldownMs = 9500;
  }

  unlockAudio() {
    try {
      if (!this.audioCtx) {
        const AudioCtx = window.AudioContext || window.webkitAudioContext;
        if (AudioCtx) this.audioCtx = new AudioCtx();
      }
      if (this.audioCtx && this.audioCtx.state === "suspended") {
        this.audioCtx.resume().catch(() => {});
      }
    } catch {
      // Safe no-op on restricted browsers
    }
  }

  playChime(severity = "caution") {
    if (!this.chimeEnabled || !this.audioCtx) return;
    try {
      const now = this.audioCtx.currentTime;
      const freqs = severity === "critical" ? [980, 740, 980] : [660, 880];
      freqs.forEach((f, idx) => {
        const osc = this.audioCtx.createOscillator();
        const gain = this.audioCtx.createGain();
        osc.type = severity === "critical" ? "triangle" : "sine";
        osc.frequency.setValueAtTime(f, now + idx * 0.14);
        gain.gain.setValueAtTime(0.001, now + idx * 0.14);
        gain.gain.exponentialRampToValueAtTime(
          severity === "critical" ? 0.16 : 0.1,
          now + idx * 0.14 + 0.02
        );
        gain.gain.exponentialRampToValueAtTime(0.001, now + idx * 0.14 + 0.12);
        osc.connect(gain);
        gain.connect(this.audioCtx.destination);
        osc.start(now + idx * 0.14);
        osc.stop(now + idx * 0.14 + 0.13);
      });
    } catch {
      // Ignore audio errors
    }
  }

  speak(text, { force = false } = {}) {
    if (!this.voiceEnabled || !text) return;
    if (!("speechSynthesis" in window)) return;
    try {
      if (force) {
        window.speechSynthesis.cancel();
      }
      const utter = new SpeechSynthesisUtterance(text);
      utter.lang = "zh-TW";
      utter.rate = 1.04;
      utter.pitch = 1.0;
      const voices = window.speechSynthesis.getVoices();
      const twVoice = voices.find((v) => /zh[-_]TW/i.test(v.lang)) || voices.find((v) => /zh/i.test(v.lang));
      if (twVoice) utter.voice = twVoice;
      window.speechSynthesis.speak(utter);
    } catch {
      // Ignore speech synthesis errors on headless browsers
    }
  }

  announceAlert(alertState) {
    if (!alertState || !alertState.spokenHintZH || alertState.severity === "none" || alertState.severity === "info") {
      return;
    }
    const key = `${alertState.activeInterval?.zoneId || alertState.nearestCamera?.id || "generic"}:${alertState.severity}`;
    const now = Date.now();
    if (key === this.lastAlertKey && now - this.lastAlertMs < this.cooldownMs) {
      return;
    }
    this.lastAlertKey = key;
    this.lastAlertMs = now;
    this.playChime(alertState.severity);
    this.speak(alertState.spokenHintZH);
  }

  async answerQuery(prompt, context, geminiApiKey = "") {
    const q = String(prompt || "").trim();
    if (!q) return "請輸入問題或點選上方快速指令。";

    // Check for OBD-II DTC code pattern (e.g. P0171, U0100, C0035)
    const dtcMatch = q.toUpperCase().match(/\b([PCBU][0-9A-F]{4})\b/);
    if (dtcMatch) {
      const entry = lookupDTC(dtcMatch[1]);
      return `【${entry.code}｜${entry.titleZH}】\n${entry.adviceZH}`;
    }

    // Fast offline deterministic answers
    if (/時速|車速|速度|多快/.test(q)) {
      return `目前車速為 ${Math.round(context.speedKmh)} 公里每小時，航向 ${Math.round(context.courseDeg)} 度。`;
    }
    if (/測速|區間|照相|執法/.test(q)) {
      if (context.alert?.activeInterval) {
        const iv = context.alert.activeInterval;
        return `目前位於「${iv.zoneName}」區間測速，限速 ${iv.speedLimitKmh}，即時均速 ${iv.currentAvgSpeedKmh.toFixed(1)}，建議安全車速 ${Math.round(iv.suggestedMaxSpeedKmh)}，剩餘 ${Math.round(iv.remainingMeters)} 公尺。`;
      }
      if (context.alert?.nearestCamera) {
        const cam = context.alert.nearestCamera;
        return `前方 ${Math.round(context.alert.distanceToNearestMeters || 0)} 公尺有${cam.kind === "techEnforcement" ? "科技執法" : "固定測速"}（${cam.address}），限速 ${cam.speedLimitKmh}。`;
      }
      return "目前偵測半徑內沒有前向測速或區間測速警示。";
    }
    if (/里程|行程|trip/i.test(q)) {
      return `Trip A 已行駛 ${context.tripA.distKm.toFixed(2)} 公里（最高 ${Math.round(context.tripA.maxSpeedKmh)} km/h）；Trip B 已行駛 ${context.tripB.distKm.toFixed(2)} 公里。`;
    }
    if (/天氣|下雨|氣溫|溫度/.test(q)) {
      if (context.weather) {
        return `目前所在地天氣：${context.weather.labelZH}，氣溫 ${context.weather.tempC}°C，風速 ${context.weather.windKmh} km/h。`;
      }
      return "尚未取得即時天氣資料（離線模式下將自動使用快取）。";
    }

    // Optional Gemini API call strictly from user's own browser key
    if (geminiApiKey && geminiApiKey.trim().length > 10) {
      try {
        const endpoint = `https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent?key=${encodeURIComponent(
          geminiApiKey.trim()
        )}`;
        const sysCtx = `你是台灣車載智慧座艙語音副駕 OmniDash。請用繁體中文、不超過 80 字簡短明確回答。目前時速 ${Math.round(
          context.speedKmh
        )} km/h，天氣 ${context.weather?.labelZH || "未知"}。`;
        const res = await fetch(endpoint, {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({
            contents: [{ role: "user", parts: [{ text: `${sysCtx}\n使用者提問：${q}` }] }],
          }),
        });
        if (!res.ok) throw new Error(`HTTP ${res.status}`);
        const data = await res.json();
        const reply = data?.candidates?.[0]?.content?.parts?.[0]?.text;
        if (reply) return reply.trim();
      } catch (err) {
        return `Gemini 連線失敗（${err.message}），已切換回離線模式。您可以查詢台灣故障碼（如 P0171）或點選快速指令。`;
      }
    }

    return "離線語音副駕已就緒。你可以問：「現在時速」、「前方測速」、「行程里程」、「目前天氣」，或直接輸入故障碼（例如 P0171、P0420、U0100）。若需自由對話，可於「設定」填入個人 Gemini API Key。";
  }
}
