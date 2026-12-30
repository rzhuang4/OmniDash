/**
 * OmniDash Lite (Safari PWA) main coordinator.
 * Connects 3D Cockpit, Taiwan Enforcement Engine, Night Mirror HUD,
 * 0-100 km/h Launch Timer, G-Meter, Dual Trips, Maintenance, Copilot & DTC Encyclopedia.
 */

import { Cockpit3DRenderer } from "./cockpit3d.js";
import { DTC_ENTRIES, lookupDTC } from "./dtc_tw.js";
import { DEMO_SCENARIOS, SensorController } from "./sensors.js";
import { TaiwanSpeedEnforcementEngine, kindDisplayNameZH } from "./taiwan_enforcement.js";
import { VoiceAudioEngine } from "./voice_audio.js";
import { fetchWeather } from "./weather.js";

const STORAGE_KEY = "omnidash_pwa_state_v1";

const DEFAULT_STATE = {
  tripA: { distKm: 0, elapsedSec: 0, maxSpeedKmh: 0 },
  tripB: { distKm: 0, elapsedSec: 0, maxSpeedKmh: 0 },
  best0to60Sec: null,
  best0to100Sec: null,
  maintenance: [
    { id: "oil", name: "機油與機油芯", remainKm: 5000 },
    { id: "tire", name: "輪胎前後調位", remainKm: 8000 },
    { id: "air", name: "冷氣濾網", remainKm: 10000 },
    { id: "brake", name: "煞車油更換", remainKm: 20000 },
  ],
  settings: {
    voice: true,
    chime: true,
    toleranceKmh: 3,
    alertRadiusM: 650,
    geminiApiKey: "",
    hudMirrored: false,
    hudDimmer: 92,
  },
};

function loadPersisted() {
  try {
    const raw = localStorage.getItem(STORAGE_KEY);
    if (!raw) return structuredClone(DEFAULT_STATE);
    const parsed = JSON.parse(raw);
    return {
      ...structuredClone(DEFAULT_STATE),
      ...parsed,
      tripA: { ...DEFAULT_STATE.tripA, ...(parsed.tripA || {}) },
      tripB: { ...DEFAULT_STATE.tripB, ...(parsed.tripB || {}) },
      settings: { ...DEFAULT_STATE.settings, ...(parsed.settings || {}) },
      maintenance: Array.isArray(parsed.maintenance) ? parsed.maintenance : structuredClone(DEFAULT_STATE.maintenance),
    };
  } catch {
    return structuredClone(DEFAULT_STATE);
  }
}

class OmniDashApp {
  constructor() {
    this.store = loadPersisted();
    this.engine = new TaiwanSpeedEnforcementEngine();
    this.sensors = new SensorController();
    this.audio = new VoiceAudioEngine();
    this.cockpit = new Cockpit3DRenderer(document.getElementById("cockpit-canvas"));
    this.gmeterCtx = document.getElementById("gmeter-canvas")?.getContext("2d") || null;

    this.activeTab = "view-cockpit";
    this.currentAlert = null;
    this.currentWeather = null;
    this.lastPersistMs = 0;
    this.lastWeatherCheckMs = 0;
    this.lastFrameMs = performance.now();
    this.lastReplyText = "";
    this.dtcCategory = "ALL";
    this.dtcQuery = "";

    // Launch timer state
    this.launchState = "armed"; // armed | running | done
    this.launchStartMs = 0;
    this.run0to60 = null;
    this.run0to100 = null;

    this._applySettingsToEngines();
    this._bindUI();
    this._renderMaintenance();
    this._renderDTCList();
    this._initDataAndSW();

    requestAnimationFrame((ts) => this._tick(ts));
  }

  _savePersisted() {
    try {
      localStorage.setItem(STORAGE_KEY, JSON.stringify(this.store));
    } catch {
      // Ignore storage quota errors
    }
  }

  _applySettingsToEngines() {
    const s = this.store.settings;
    this.audio.voiceEnabled = Boolean(s.voice);
    this.audio.chimeEnabled = Boolean(s.chime);
    this.engine.speedToleranceKmh = Number(s.toleranceKmh ?? 3);
    this.engine.alertRadiusMeters = Number(s.alertRadiusM ?? 650);

    document.getElementById("opt-voice").checked = Boolean(s.voice);
    document.getElementById("opt-chime").checked = Boolean(s.chime);
    document.getElementById("opt-tolerance").value = String(s.toleranceKmh ?? 3);
    document.getElementById("opt-radius").value = String(s.alertRadiusM ?? 650);
    document.getElementById("opt-gemini-key").value = s.geminiApiKey || "";
    document.getElementById("hud-dimmer").value = String(s.hudDimmer ?? 92);

    this._syncVoiceButton();
    this._syncHudAppearance();
  }

  async _initDataAndSW() {
    // Load Taiwan enforcement camera database
    try {
      const res = await fetch("./data/taiwan_enforcement_seed.json");
      if (!res.ok) throw new Error(`HTTP ${res.status}`);
      const db = await res.json();
      this.engine.load(db);
      const summary = `固定測速 ${db.fixedCameras.length} 支、區間測速 ${db.intervalZones.length} 段、科技執法 ${db.techEnforcement.length} 處（更新：${String(
        db.updatedAt || ""
      ).slice(0, 10)}）`;
      document.getElementById("db-summary").textContent = summary;
    } catch (err) {
      document.getElementById("db-summary").textContent = `圖資載入失敗：${err.message}`;
    }

    // Initial weather fetch (Taipei default until GPS updates)
    this._refreshWeather(25.033, 121.565);

    // Register Service Worker using relative path for GitHub Pages subpath compatibility
    const swStatus = document.getElementById("sw-status");
    if ("serviceWorker" in navigator) {
      try {
        await navigator.serviceWorker.register("./sw.js");
        swStatus.textContent = "已啟用（支援隧道離線）";
      } catch {
        swStatus.textContent = "未啟用（需 HTTPS）";
      }
    } else {
      swStatus.textContent = "瀏覽器不支援";
    }
  }

  async _refreshWeather(lat, lon) {
    this.lastWeatherCheckMs = Date.now();
    this.currentWeather = await fetchWeather(lat, lon);
    const chip = document.getElementById("weather-chip");
    if (this.currentWeather && this.currentWeather.tempC !== "--") {
      chip.textContent = `${this.currentWeather.labelZH} ${this.currentWeather.tempC}°C`;
    } else {
      chip.textContent = "天氣 離線";
    }
  }

  _bindUI() {
    // Bottom navigation tabs
    document.querySelectorAll(".nav-btn").forEach((btn) => {
      btn.addEventListener("click", () => this.switchTab(btn.dataset.target));
    });

    // Cockpit actions
    document.getElementById("btn-start-live").addEventListener("click", async () => {
      this.audio.unlockAudio();
      if (this.sensors.mode === "live") {
        this.sensors.stopLiveSensors();
        this.sensors.mode = "idle";
        this.sensors.releaseWakeLock();
        document.getElementById("btn-start-live").textContent = "開始行車 / 啟用感測器";
        return;
      }
      this.engine.resetActiveInterval();
      await this.sensors.startLiveSensors();
      document.getElementById("btn-start-live").textContent = "停止 GPS 行車";
      document.getElementById("btn-toggle-demo").classList.remove("demo-active");
      document.getElementById("btn-toggle-demo").textContent = "Demo 實境試駕";
      this.audio.speak("OmniDash 感測器已啟動，祝行車平安", { force: true });
    });

    document.getElementById("btn-toggle-demo").addEventListener("click", () => {
      this.audio.unlockAudio();
      if (this.sensors.mode === "demo") {
        this.sensors.stopDemo();
        this.engine.resetActiveInterval();
        this.currentAlert = null;
        document.getElementById("btn-toggle-demo").classList.remove("demo-active");
        document.getElementById("btn-toggle-demo").textContent = "Demo 實境試駕";
      } else {
        this.startDemoMode();
      }
    });

    document.getElementById("btn-quick-hud").addEventListener("click", () => {
      this.audio.unlockAudio();
      this.switchTab("view-hud");
    });

    document.getElementById("btn-quick-voice").addEventListener("click", () => {
      this.audio.unlockAudio();
      this.store.settings.voice = !this.store.settings.voice;
      this.audio.voiceEnabled = this.store.settings.voice;
      this._syncVoiceButton();
      document.getElementById("opt-voice").checked = this.store.settings.voice;
      this._savePersisted();
    });

    // HUD controls
    document.getElementById("btn-hud-mirror").addEventListener("click", () => {
      this.store.settings.hudMirrored = !this.store.settings.hudMirrored;
      this._syncHudAppearance();
      this._savePersisted();
    });

    document.getElementById("hud-dimmer").addEventListener("input", (e) => {
      this.store.settings.hudDimmer = Number(e.target.value);
      this._syncHudAppearance();
      this._savePersisted();
    });

    document.getElementById("btn-hud-blackout").addEventListener("click", () => {
      document.getElementById("oled-blackout").classList.remove("hidden");
    });

    const blackout = document.getElementById("oled-blackout");
    blackout.addEventListener("click", () => blackout.classList.add("hidden"));
    blackout.addEventListener("keydown", (e) => {
      if (e.key === "Enter" || e.key === " ") blackout.classList.add("hidden");
    });

    // Performance controls
    document.getElementById("btn-demo-launch").addEventListener("click", () => {
      this.audio.unlockAudio();
      this._resetLaunchTimer();
      this.sensors.triggerDemoLaunch();
      document.getElementById("btn-toggle-demo").classList.add("demo-active");
      document.getElementById("btn-toggle-demo").textContent = "停止 Demo";
      this.launchState = "running";
      this.launchStartMs = performance.now();
    });

    document.getElementById("btn-reset-launch").addEventListener("click", () => this._resetLaunchTimer());
    document.getElementById("btn-reset-g").addEventListener("click", () => this.sensors.resetPeakG());
    document.getElementById("btn-reset-trip-a").addEventListener("click", () => {
      this.store.tripA = { distKm: 0, elapsedSec: 0, maxSpeedKmh: 0 };
      this._savePersisted();
    });
    document.getElementById("btn-reset-trip-b").addEventListener("click", () => {
      this.store.tripB = { distKm: 0, elapsedSec: 0, maxSpeedKmh: 0 };
      this._savePersisted();
    });
    document.getElementById("btn-save-maint").addEventListener("click", () => {
      this.store.maintenance.forEach((m) => {
        const input = document.getElementById(`maint-${m.id}`);
        if (input) m.remainKm = Math.max(0, Number(input.value) || 0);
      });
      this._savePersisted();
      const btn = document.getElementById("btn-save-maint");
      btn.textContent = "已儲存";
      setTimeout(() => (btn.textContent = "儲存"), 1400);
    });

    // Voice Copilot & DTC Lookup
    document.querySelectorAll("#voice-quick-chips .quick-chip").forEach((chip) => {
      chip.addEventListener("click", () => this._handleCopilotQuery(chip.dataset.query));
    });
    document.getElementById("copilot-form").addEventListener("submit", (e) => {
      e.preventDefault();
      const input = document.getElementById("copilot-input");
      this._handleCopilotQuery(input.value);
    });
    document.getElementById("btn-speak-reply").addEventListener("click", () => {
      this.audio.unlockAudio();
      this.audio.speak(this.lastReplyText || document.getElementById("copilot-reply").textContent, { force: true });
    });

    document.getElementById("dtc-search").addEventListener("input", (e) => {
      this.dtcQuery = e.target.value.trim().toLowerCase();
      this._renderDTCList();
    });
    document.querySelectorAll("#dtc-filters .filter-btn").forEach((btn) => {
      btn.addEventListener("click", () => {
        document.querySelectorAll("#dtc-filters .filter-btn").forEach((b) => b.classList.remove("active"));
        btn.classList.add("active");
        this.dtcCategory = btn.dataset.cat;
        this._renderDTCList();
      });
    });

    // Settings & Demo controls
    document.getElementById("scenario-select").addEventListener("change", (e) => {
      this.engine.resetActiveInterval();
      this.sensors.setDemoScenario(e.target.value);
    });
    document.getElementById("demo-speed-slider").addEventListener("input", (e) => {
      const val = Number(e.target.value);
      this.sensors.setDemoSpeedOverride(val);
      document.getElementById("demo-speed-label").textContent = `${val} km/h`;
    });
    document.getElementById("btn-demo-speed-auto").addEventListener("click", () => {
      this.sensors.setDemoSpeedOverride(null);
      document.getElementById("demo-speed-label").textContent = "自動劇本";
    });
    document.getElementById("btn-settings-start-demo").addEventListener("click", () => {
      this.audio.unlockAudio();
      this.startDemoMode(document.getElementById("scenario-select").value);
      this.switchTab("view-cockpit");
    });

    document.getElementById("opt-voice").addEventListener("change", (e) => {
      this.store.settings.voice = e.target.checked;
      this.audio.voiceEnabled = e.target.checked;
      this._syncVoiceButton();
      this._savePersisted();
    });
    document.getElementById("opt-chime").addEventListener("change", (e) => {
      this.store.settings.chime = e.target.checked;
      this.audio.chimeEnabled = e.target.checked;
      this._savePersisted();
    });
    document.getElementById("opt-tolerance").addEventListener("change", (e) => {
      this.store.settings.toleranceKmh = Number(e.target.value);
      this.engine.speedToleranceKmh = this.store.settings.toleranceKmh;
      this._savePersisted();
    });
    document.getElementById("opt-radius").addEventListener("change", (e) => {
      this.store.settings.alertRadiusM = Number(e.target.value);
      this.engine.alertRadiusMeters = this.store.settings.alertRadiusM;
      this._savePersisted();
    });
    document.getElementById("opt-gemini-key").addEventListener("input", (e) => {
      this.store.settings.geminiApiKey = e.target.value.trim();
      this._savePersisted();
    });
  }

  startDemoMode(scenarioId = document.getElementById("scenario-select").value) {
    this.engine.resetActiveInterval();
    this.sensors.startDemo(scenarioId);
    const demoBtn = document.getElementById("btn-toggle-demo");
    demoBtn.classList.add("demo-active");
    demoBtn.textContent = "停止 Demo";
    document.getElementById("btn-start-live").textContent = "開始行車 / 啟用感測器";
    this.audio.speak(`已啟動模擬試駕，${DEMO_SCENARIOS[this.sensors.scenarioId].label}`, { force: true });
  }

  switchTab(targetId) {
    this.activeTab = targetId;
    document.querySelectorAll(".tab-view").forEach((view) => {
      view.classList.toggle("active", view.id === targetId);
    });
    document.querySelectorAll(".nav-btn").forEach((btn) => {
      btn.classList.toggle("active", btn.dataset.target === targetId);
    });
    if (targetId === "view-cockpit") {
      this.cockpit.resize();
    }
  }

  _syncVoiceButton() {
    const btn = document.getElementById("btn-quick-voice");
    const on = Boolean(this.store.settings.voice);
    btn.textContent = on ? "語音 開" : "語音 關";
    btn.classList.toggle("active-toggle", on);
  }

  _syncHudAppearance() {
    const content = document.getElementById("hud-content");
    const mirrorBtn = document.getElementById("btn-hud-mirror");
    const mirrored = Boolean(this.store.settings.hudMirrored);
    content.classList.toggle("mirrored", mirrored);
    content.style.opacity = String((this.store.settings.hudDimmer ?? 92) / 100);
    mirrorBtn.textContent = mirrored ? "上下鏡像：開" : "上下鏡像：關";
  }

  _resetLaunchTimer() {
    this.launchState = "armed";
    this.launchStartMs = 0;
    this.run0to60 = null;
    this.run0to100 = null;
    document.getElementById("time-0-60").textContent = "--.--";
    document.getElementById("time-0-100").textContent = "--.--";
    document.getElementById("launch-state-label").textContent = "待命 (< 2 km/h)";
  }

  async _handleCopilotQuery(query) {
    this.audio.unlockAudio();
    document.getElementById("copilot-reply").textContent = "思考中...";
    const reply = await this.audio.answerQuery(
      query,
      {
        speedKmh: this.sensors.state.speedKmh,
        courseDeg: this.sensors.state.courseDeg,
        alert: this.currentAlert,
        tripA: this.store.tripA,
        tripB: this.store.tripB,
        weather: this.currentWeather,
      },
      this.store.settings.geminiApiKey
    );
    this.lastReplyText = reply;
    document.getElementById("copilot-reply").textContent = reply;
    this.audio.speak(reply.replace(/\n/g, "，"), { force: true });
  }

  _renderMaintenance() {
    const wrap = document.getElementById("maint-list");
    wrap.innerHTML = "";
    for (const item of this.store.maintenance) {
      const row = document.createElement("div");
      row.className = "maint-row";
      row.innerHTML = `<label for="maint-${item.id}">${item.name}</label><div style="display:flex;align-items:center;gap:6px"><input id="maint-${item.id}" type="number" min="0" step="100" value="${Math.round(
        item.remainKm
      )}" /><span class="micro-label" style="margin:0">km</span></div>`;
      wrap.appendChild(row);
    }
  }

  _renderDTCList() {
    const wrap = document.getElementById("dtc-list");
    const entries = Object.values(DTC_ENTRIES);
    document.getElementById("dtc-count").textContent = String(entries.length);

    let filtered = entries.filter((item) => {
      if (this.dtcCategory !== "ALL" && !item.code.startsWith(this.dtcCategory)) return false;
      if (!this.dtcQuery) return true;
      return (
        item.code.toLowerCase().includes(this.dtcQuery) ||
        item.titleZH.toLowerCase().includes(this.dtcQuery) ||
        item.adviceZH.toLowerCase().includes(this.dtcQuery)
      );
    });

    // If user typed a specific valid unknown code like U9999, display prefix fallback
    if (filtered.length === 0 && /^[pcbu][0-9a-f]{4}$/i.test(this.dtcQuery)) {
      filtered = [lookupDTC(this.dtcQuery)];
    }

    wrap.innerHTML = "";
    if (filtered.length === 0) {
      const empty = document.createElement("p");
      empty.className = "muted-note";
      empty.textContent = "找不到符合條件的故障碼。";
      wrap.appendChild(empty);
      return;
    }

    const sevLabels = { info: "一般提醒", caution: "建議檢修", critical: "高風險" };
    for (const entry of filtered) {
      const card = document.createElement("div");
      card.className = "dtc-item";
      card.innerHTML = `
        <div class="dtc-item-head">
          <span class="dtc-code">${entry.code}</span>
          <span class="sev-badge ${entry.severity}">${sevLabels[entry.severity] || "提醒"}</span>
        </div>
        <div class="dtc-title">${entry.titleZH}</div>
        <p class="dtc-advice">${entry.adviceZH}</p>
      `;
      card.addEventListener("click", () => {
        this.audio.unlockAudio();
        this.audio.speak(`${entry.code}，${entry.titleZH}。${entry.adviceZH}`, { force: true });
      });
      wrap.appendChild(card);
    }
  }

  _updateTripsAndLaunch(dt, speedKmh) {
    if (this.sensors.mode !== "idle" && speedKmh > 1.0) {
      const stepKm = (speedKmh / 3.6) * dt / 1000.0;
      for (const key of ["tripA", "tripB"]) {
        const trip = this.store[key];
        trip.distKm += stepKm;
        trip.elapsedSec += dt;
        if (speedKmh > trip.maxSpeedKmh) trip.maxSpeedKmh = speedKmh;
      }
    }

    // 0-60 / 0-100 launch timer state machine (only auto-triggers from true standstill < 2.0 km/h)
    if (this.launchState === "idle" && speedKmh < 2.0 && this.sensors.mode !== "idle") {
      this.launchState = "armed";
    }
    if (this.launchState === "armed" && speedKmh >= 2.5) {
      if (speedKmh <= 12.0) {
        this.launchState = "running";
        this.launchStartMs = performance.now();
      } else {
        // Already rolling (e.g., started Demo Drive at cruising speed) — disarm until standstill
        this.launchState = "idle";
      }
    }
    if (this.launchState === "running") {
      const elapsed = (performance.now() - this.launchStartMs) / 1000.0;
      document.getElementById("launch-state-label").textContent = "計時中...";
      if (this.run0to60 === null && speedKmh >= 60) {
        this.run0to60 = elapsed;
        if (this.store.best0to60Sec === null || elapsed < this.store.best0to60Sec) {
          this.store.best0to60Sec = elapsed;
        }
        document.getElementById("time-0-60").textContent = elapsed.toFixed(2);
      } else if (this.run0to60 === null) {
        document.getElementById("time-0-60").textContent = elapsed.toFixed(2);
      }

      if (this.run0to100 === null && speedKmh >= 100) {
        this.run0to100 = elapsed;
        if (this.store.best0to100Sec === null || elapsed < this.store.best0to100Sec) {
          this.store.best0to100Sec = elapsed;
        }
        document.getElementById("time-0-100").textContent = elapsed.toFixed(2);
        this.launchState = "done";
        document.getElementById("launch-state-label").textContent = "完成！點擊重設";
        this._savePersisted();
      } else if (this.run0to100 === null) {
        document.getElementById("time-0-100").textContent = elapsed.toFixed(2);
      }
    }

    document.getElementById("best-0-60").textContent =
      this.store.best0to60Sec !== null ? this.store.best0to60Sec.toFixed(2) : "--.--";
    document.getElementById("best-0-100").textContent =
      this.store.best0to100Sec !== null ? this.store.best0to100Sec.toFixed(2) : "--.--";

    if (Date.now() - this.lastPersistMs > 4000 && this.sensors.mode !== "idle") {
      this.lastPersistMs = Date.now();
      this._savePersisted();
    }
  }

  _drawGMeter() {
    const ctx = this.gmeterCtx;
    if (!ctx) return;
    const w = 220;
    const h = 220;
    const cx = w / 2;
    const cy = h / 2;
    const maxR = 92;

    ctx.clearRect(0, 0, w, h);
    ctx.fillStyle = "#090d13";
    ctx.beginPath();
    ctx.arc(cx, cy, maxR + 8, 0, Math.PI * 2);
    ctx.fill();

    // Concentric rings (0.5G, 1.0G, 1.5G)
    ctx.strokeStyle = "rgba(148, 163, 184, 0.22)";
    ctx.lineWidth = 1;
    [0.33, 0.66, 1.0].forEach((ratio) => {
      ctx.beginPath();
      ctx.arc(cx, cy, maxR * ratio, 0, Math.PI * 2);
      ctx.stroke();
    });
    // Crosshair
    ctx.beginPath();
    ctx.moveTo(cx - maxR, cy);
    ctx.lineTo(cx + maxR, cy);
    ctx.moveTo(cx, cy - maxR);
    ctx.lineTo(cx, cy + maxR);
    ctx.stroke();

    // Live G dot
    const latG = this.sensors.state.latG;
    const longG = this.sensors.state.longG;
    const px = cx + Math.max(-1.5, Math.min(1.5, latG)) * (maxR / 1.5);
    const py = cy - Math.max(-1.5, Math.min(1.5, longG)) * (maxR / 1.5);
    ctx.fillStyle = Math.hypot(latG, longG) > 0.7 ? "#ef4444" : "#10b981";
    ctx.beginPath();
    ctx.arc(px, py, 9, 0, Math.PI * 2);
    ctx.fill();
  }

  _updateHUDandAlerts(alert, speedKmh) {
    const modeTag = document.getElementById("mode-indicator");
    modeTag.className = `mode-tag ${this.sensors.mode}`;
    modeTag.textContent =
      this.sensors.mode === "live" ? "GPS 即時" : this.sensors.mode === "demo" ? "DEMO" : "待機";

    document.getElementById("gps-chip").textContent =
      this.sensors.mode === "demo" ? "DEMO 定位" : this.sensors.hasGpsLock ? this.sensors.state.gpsStatusText : "GPS 未啟動";
    const wlText = this.sensors.wakeLockActive ? "恆亮 開" : "恆亮 關";
    document.getElementById("wakelock-chip").textContent = wlText;
    document.getElementById("wl-status").textContent = this.sensors.wakeLockActive ? "已啟用" : "尚未啟用";

    // Cockpit Speed & Heading
    const speedRounded = Math.round(speedKmh);
    const speedEl = document.getElementById("cockpit-speed");
    speedEl.textContent = String(speedRounded);
    speedEl.classList.toggle("overspeed", alert?.severity === "critical");

    const dirs = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"];
    const dirLabel = dirs[Math.round(((this.sensors.state.courseDeg % 360) + 360) % 360 / 45) % 8];
    document.getElementById("cockpit-heading").textContent = `${dirLabel} ${String(
      Math.round(this.sensors.state.courseDeg)
    ).padStart(3, "0")}°`;
    document.getElementById("cockpit-trip-a").textContent = `${this.store.tripA.distKm.toFixed(2)} km`;
    document.getElementById("cockpit-peak-g").textContent = `${this.sensors.state.peakG.toFixed(2)} G`;

    // Alert Banner & HUD sync
    const banner = document.getElementById("alert-banner");
    const ivPanel = document.getElementById("interval-panel");
    const hudSpeed = document.getElementById("hud-speed");
    const hudSign = document.getElementById("hud-sign");
    const hudPrimary = document.getElementById("hud-alert-primary");
    const hudSecondary = document.getElementById("hud-alert-secondary");

    hudSpeed.textContent = String(speedRounded);
    hudSpeed.className = "hud-speed";
    if (alert?.severity === "caution") hudSpeed.classList.add("caution");
    if (alert?.severity === "critical") hudSpeed.classList.add("critical");

    if (alert?.activeInterval) {
      const iv = alert.activeInterval;
      banner.className = `alert-banner ${alert.severity}`;
      ivPanel.classList.remove("hidden");
      document.getElementById("alert-limit-num").textContent = String(iv.speedLimitKmh);
      document.getElementById("alert-kind-label").textContent = iv.isOverAverageLimit ? "區間測速 · 均速超速" : "區間測速進行中";
      document.getElementById("alert-dist-text").textContent = `剩餘 ${Math.round(iv.remainingMeters)} m`;
      document.getElementById("alert-title").textContent = iv.zoneName;
      document.getElementById("iv-avg-speed").textContent = iv.currentAvgSpeedKmh.toFixed(1);
      document.getElementById("iv-safe-speed").textContent = String(Math.round(iv.suggestedMaxSpeedKmh));
      document.getElementById("iv-time-budget").textContent = `${Math.max(0, Math.round(iv.remainingTimeBudgetSec))}s`;
      const pct = Math.min(100, Math.max(0, (iv.traveledMeters / Math.max(1, iv.lengthMeters)) * 100));
      document.getElementById("iv-progress-fill").style.width = `${pct.toFixed(1)}%`;

      hudSign.classList.remove("hidden");
      document.getElementById("hud-limit-num").textContent = String(iv.speedLimitKmh);
      hudPrimary.textContent = `${iv.zoneName} · 均速 ${iv.currentAvgSpeedKmh.toFixed(1)}`;
      hudSecondary.textContent = `建議安全速 ${Math.round(iv.suggestedMaxSpeedKmh)} km/h · 剩餘 ${Math.round(
        iv.remainingMeters
      )} m`;
    } else if (alert?.nearestCamera) {
      const cam = alert.nearestCamera;
      banner.className = `alert-banner ${alert.severity}`;
      ivPanel.classList.add("hidden");
      document.getElementById("alert-limit-num").textContent = cam.speedLimitKmh > 0 ? String(cam.speedLimitKmh) : "執法";
      document.getElementById("alert-kind-label").textContent = kindDisplayNameZH(cam.kind);
      document.getElementById("alert-dist-text").textContent = `${Math.round(alert.distanceToNearestMeters || 0)} m`;
      document.getElementById("alert-title").textContent = cam.address;

      hudSign.classList.remove("hidden");
      document.getElementById("hud-limit-num").textContent = cam.speedLimitKmh > 0 ? String(cam.speedLimitKmh) : "!";
      hudPrimary.textContent = `前方 ${Math.round(alert.distanceToNearestMeters || 0)} m ${kindDisplayNameZH(cam.kind)}`;
      hudSecondary.textContent = cam.address;
    } else {
      banner.className = "alert-banner hidden";
      hudSign.classList.add("hidden");
      hudPrimary.textContent = this.sensors.mode === "idle" ? "點擊「座艙」啟動行車或 Demo" : "前方無測速執法警示";
      hudSecondary.textContent = "";
    }

    // Performance tab readouts
    document.getElementById("g-long").textContent = `${this.sensors.state.longG.toFixed(2)} G`;
    document.getElementById("g-lat").textContent = `${this.sensors.state.latG.toFixed(2)} G`;
    document.getElementById("g-peak").textContent = `${this.sensors.state.peakG.toFixed(2)} G`;

    for (const [id, trip] of [["a", this.store.tripA], ["b", this.store.tripB]]) {
      document.getElementById(`trip-${id}-dist`).textContent = `${trip.distKm.toFixed(2)} km`;
      const mins = Math.floor(trip.elapsedSec / 60);
      const secs = Math.floor(trip.elapsedSec % 60);
      document.getElementById(`trip-${id}-time`).textContent = `${String(mins).padStart(2, "0")}:${String(secs).padStart(
        2,
        "0"
      )}`;
      const avg = trip.elapsedSec > 1 ? trip.distKm / (trip.elapsedSec / 3600) : 0;
      document.getElementById(`trip-${id}-avg`).textContent = `均速 ${Math.round(avg)}`;
      document.getElementById(`trip-${id}-max`).textContent = `極速 ${Math.round(trip.maxSpeedKmh)}`;
    }
  }

  _tick(ts) {
    const dt = Math.min(0.08, Math.max(0.001, (ts - this.lastFrameMs) / 1000.0));
    this.lastFrameMs = ts;

    if (this.sensors.mode === "demo") {
      const res = this.sensors.step(dt);
      if (res?.looped) {
        this.engine.resetActiveInterval();
      }
    }

    const st = this.sensors.state;
    if (this.sensors.mode !== "idle") {
      this.currentAlert = this.engine.update({
        latitude: st.lat,
        longitude: st.lon,
        speedKmh: st.speedKmh,
        courseDeg: st.courseDeg,
        elevationClass: "unknown",
        timestamp: ts / 1000.0,
      });
      this.audio.announceAlert(this.currentAlert);

      if (Date.now() - this.lastWeatherCheckMs > 10 * 60 * 1000) {
        this._refreshWeather(st.lat, st.lon);
      }
    }

    this._updateTripsAndLaunch(dt, st.speedKmh);
    this._updateHUDandAlerts(this.currentAlert, st.speedKmh);

    if (this.activeTab === "view-cockpit") {
      this.cockpit.render(dt, {
        speedKmh: st.speedKmh,
        isDemo: this.sensors.mode === "demo",
        isBraking: st.isBraking,
        isTunnel: Boolean(this.currentAlert?.activeInterval?.isTunnel),
        alertSeverity: this.currentAlert?.severity || "none",
        cameraDistM: this.currentAlert?.distanceToNearestMeters ?? null,
        activeInterval: this.currentAlert?.activeInterval ?? null,
        curveHint: st.curveHint,
        latG: st.latG,
      });
    } else if (this.activeTab === "view-performance") {
      this._drawGMeter();
    }

    requestAnimationFrame((nextTs) => this._tick(nextTs));
  }
}

window.addEventListener("DOMContentLoaded", () => {
  window.__omniDashApp = new OmniDashApp();
});
