/**
 * Sensor & Demo Drive manager for iPhone Safari (Geolocation, DeviceMotion, WakeLock).
 * Includes 3 authentic Taiwan Demo Drive routes referencing real coordinates from taiwan_enforcement_seed.json.
 */

import { bearingDeg, haversineMeters } from "./taiwan_enforcement.js";

export const DEMO_SCENARIOS = {
  xinhai: {
    id: "xinhai",
    label: "辛亥隧道 區間測速 (限速 50)",
    city: "台北市",
    baseSpeedKmh: 58,
    waypoints: [
      { lat: 25.0038, lon: 121.5542, speed: 56 }, // 進入辛亥隧道北向起點 (距起點 ~22m)
      { lat: 25.0044, lon: 121.5543, speed: 62 }, // 進入隧道加速 -> 觸發均速警告與建議車速
      { lat: 25.0066, lon: 121.5548, speed: 64 }, // 中段略超速
      { lat: 25.0086, lon: 121.5553, speed: 44 }, // 減速拉回安全均速
      { lat: 25.0098, lon: 121.5558, speed: 48 }, // 隧道口固定測速
      { lat: 25.0124, lon: 121.5565, speed: 50 },
    ],
  },
  civic: {
    id: "civic",
    label: "市民高架 固定測速 + 忠孝基隆科技執法",
    city: "台北市",
    baseSpeedKmh: 66,
    waypoints: [
      { lat: 25.0454, lon: 121.5390, speed: 64 },
      { lat: 25.0454, lon: 121.5442, speed: 68 }, // 市民大道高架固定測速 60
      { lat: 25.0454, lon: 121.5525, speed: 56 },
      { lat: 25.0410, lon: 121.5608, speed: 52 },
      { lat: 25.0410, lon: 121.5653, speed: 46 }, // 忠孝東路基隆路科技執法
      { lat: 25.0410, lon: 121.5705, speed: 50 },
    ],
  },
  t61: {
    id: "t61",
    label: "台61西濱 新屋觀音段 區間測速 (限速 90)",
    city: "桃園市",
    baseSpeedKmh: 96,
    waypoints: [
      { lat: 25.0455, lon: 121.0545, speed: 88 },
      { lat: 25.0422, lon: 121.0528, speed: 98 }, // 進入台61南下區間起點
      { lat: 25.0285, lon: 121.0454, speed: 102 },
      { lat: 25.0145, lon: 121.0378, speed: 82 },
      { lat: 25.0020, lon: 121.0310, speed: 86 }, // 終點
    ],
  },
};

export class SensorController {
  constructor() {
    this.mode = "idle"; // idle | live | demo
    this.scenarioId = "xinhai";
    this.demoOverrideSpeedKmh = null;
    this.demoProgressM = 0;
    this.demoLaunchPhase = null; // null | "running"
    this.demoLaunchStartMs = 0;

    this.watchId = null;
    this.wakeLock = null;
    this.wakeLockActive = false;
    this.motionHandler = null;
    this.hasMotionPermission = false;
    this.hasGpsLock = false;
    this.lastGpsFix = null;

    this.state = {
      lat: 25.0040,
      lon: 121.5542,
      speedKmh: 0,
      prevSpeedKmh: 0,
      courseDeg: 12,
      accuracyM: null,
      longG: 0,
      latG: 0,
      peakG: 0,
      curveHint: 0,
      isBraking: false,
      gpsStatusText: "尚未啟動感測器",
    };

    document.addEventListener("visibilitychange", () => {
      if (document.visibilityState === "visible" && this.mode !== "idle") {
        this.requestWakeLock();
      }
    });
  }

  async requestWakeLock() {
    if (!("wakeLock" in navigator) || !navigator.wakeLock) {
      this.wakeLockActive = false;
      return false;
    }
    try {
      this.wakeLock = await navigator.wakeLock.request("screen");
      this.wakeLockActive = true;
      this.wakeLock.addEventListener("release", () => {
        this.wakeLockActive = false;
      });
      return true;
    } catch {
      this.wakeLockActive = false;
      return false;
    }
  }

  releaseWakeLock() {
    if (this.wakeLock) {
      this.wakeLock.release().catch(() => {});
      this.wakeLock = null;
    }
    this.wakeLockActive = false;
  }

  async requestMotionPermission() {
    if (
      typeof DeviceMotionEvent !== "undefined" &&
      typeof DeviceMotionEvent.requestPermission === "function"
    ) {
      try {
        const res = await DeviceMotionEvent.requestPermission();
        this.hasMotionPermission = res === "granted";
      } catch {
        this.hasMotionPermission = false;
      }
    } else if (typeof DeviceMotionEvent !== "undefined") {
      this.hasMotionPermission = true;
    }

    if (this.hasMotionPermission && !this.motionHandler) {
      this.motionHandler = (event) => {
        const acc = event.accelerationIncludingGravity || event.acceleration;
        if (!acc) return;
        // Portrait-friendly phone mount approximation, heavily smoothed
        const rawLat = (acc.x || 0) / 9.81;
        const rawLong = (acc.z || 0) / 9.81;
        this.state.latG = this.state.latG * 0.8 + Math.max(-1.8, Math.min(1.8, rawLat)) * 0.2;
        this.state.longG = this.state.longG * 0.8 + Math.max(-1.8, Math.min(1.8, rawLong)) * 0.2;
        const total = Math.hypot(this.state.latG, this.state.longG);
        if (total > this.state.peakG) this.state.peakG = total;
      };
      window.addEventListener("devicemotion", this.motionHandler, { passive: true });
    }
    return this.hasMotionPermission;
  }

  async startLiveSensors() {
    this.stopDemo();
    this.mode = "live";
    await this.requestMotionPermission();
    await this.requestWakeLock();

    if (!("geolocation" in navigator)) {
      this.state.gpsStatusText = "瀏覽器不支援 GPS";
      return false;
    }

    this.state.gpsStatusText = "定位中...";
    if (this.watchId !== null) {
      navigator.geolocation.clearWatch(this.watchId);
    }

    this.watchId = navigator.geolocation.watchPosition(
      (pos) => {
        const { latitude, longitude, speed, heading, accuracy } = pos.coords;
        const now = pos.timestamp || Date.now();
        let computedSpeedKmh = typeof speed === "number" && speed >= 0 ? speed * 3.6 : 0;
        let computedHeading = typeof heading === "number" && !Number.isNaN(heading) ? heading : this.state.courseDeg;

        if (this.lastGpsFix) {
          const dtSec = Math.max(0.1, (now - this.lastGpsFix.ts) / 1000.0);
          const distM = haversineMeters(this.lastGpsFix.lat, this.lastGpsFix.lon, latitude, longitude);
          if ((speed === null || speed < 0) && distM > 1.0 && dtSec < 10.0) {
            computedSpeedKmh = (distM / dtSec) * 3.6;
          }
          if ((heading === null || Number.isNaN(heading)) && distM > 2.5) {
            computedHeading = bearingDeg(this.lastGpsFix.lat, this.lastGpsFix.lon, latitude, longitude);
          }
          // Derive longitudinal G fallback if device motion unavailable
          if (!this.hasMotionPermission && dtSec > 0.2) {
            const accelMps2 = (computedSpeedKmh - this.state.prevSpeedKmh) / 3.6 / dtSec;
            const gVal = Math.max(-1.4, Math.min(1.4, accelMps2 / 9.81));
            this.state.longG = this.state.longG * 0.7 + gVal * 0.3;
            const total = Math.hypot(this.state.latG, this.state.longG);
            if (total > this.state.peakG) this.state.peakG = total;
          }
        }

        const headingDelta = computedHeading - this.state.courseDeg;
        this.state.curveHint = Math.max(-0.5, Math.min(0.5, ((headingDelta + 540) % 360 - 180) * 0.025));
        this.state.prevSpeedKmh = this.state.speedKmh;
        this.state.speedKmh = computedSpeedKmh < 1.2 ? 0 : computedSpeedKmh;
        this.state.isBraking = this.state.speedKmh < this.state.prevSpeedKmh - 2.0;
        this.state.lat = latitude;
        this.state.lon = longitude;
        this.state.courseDeg = computedHeading;
        this.state.accuracyM = accuracy;
        this.hasGpsLock = true;
        this.state.gpsStatusText = `GPS 已鎖定 (±${Math.round(accuracy || 0)}m)`;
        this.lastGpsFix = { lat: latitude, lon: longitude, ts: now };
      },
      (err) => {
        this.hasGpsLock = false;
        this.state.gpsStatusText =
          err.code === 1 ? "未授權定位權限" : "GPS 訊號弱，可切換 Demo 試駕";
      },
      { enableHighAccuracy: true, maximumAge: 500, timeout: 10000 }
    );
    return true;
  }

  stopLiveSensors() {
    if (this.watchId !== null) {
      navigator.geolocation.clearWatch(this.watchId);
      this.watchId = null;
    }
    this.hasGpsLock = false;
  }

  startDemo(scenarioId = this.scenarioId) {
    this.stopLiveSensors();
    this.scenarioId = DEMO_SCENARIOS[scenarioId] ? scenarioId : "xinhai";
    this.mode = "demo";
    this.demoProgressM = 0;
    this.demoLaunchPhase = null;
    this.requestWakeLock();

    const first = DEMO_SCENARIOS[this.scenarioId].waypoints[0];
    this.state.lat = first.lat;
    this.state.lon = first.lon;
    this.state.speedKmh = this.demoOverrideSpeedKmh ?? first.speed;
    this.state.prevSpeedKmh = this.state.speedKmh;
    this.state.gpsStatusText = `DEMO：${DEMO_SCENARIOS[this.scenarioId].label}`;
  }

  stopDemo() {
    this.demoLaunchPhase = null;
    if (this.mode === "demo") {
      this.mode = "idle";
      this.state.speedKmh = 0;
      this.state.longG = 0;
      this.state.latG = 0;
      this.state.curveHint = 0;
      this.state.isBraking = false;
      this.state.gpsStatusText = "已停止模擬試駕";
      this.releaseWakeLock();
    }
  }

  setDemoScenario(scenarioId) {
    if (!DEMO_SCENARIOS[scenarioId]) return;
    this.scenarioId = scenarioId;
    if (this.mode === "demo") {
      this.startDemo(scenarioId);
    }
  }

  setDemoSpeedOverride(speedKmhOrNull) {
    this.demoOverrideSpeedKmh =
      typeof speedKmhOrNull === "number" ? Math.max(0, Math.min(160, speedKmhOrNull)) : null;
  }

  triggerDemoLaunch() {
    if (this.mode !== "demo") {
      this.startDemo(this.scenarioId);
    }
    this.demoLaunchPhase = "running";
    this.demoLaunchStartMs = performance.now();
    this.state.prevSpeedKmh = 0;
    this.state.speedKmh = 0;
  }

  resetPeakG() {
    this.state.peakG = 0;
  }

  step(dt) {
    if (this.mode !== "demo") return;

    const scenario = DEMO_SCENARIOS[this.scenarioId];
    const pts = scenario.waypoints;
    const segLengths = [];
    let totalLen = 0;
    for (let i = 0; i < pts.length - 1; i++) {
      const len = haversineMeters(pts[i].lat, pts[i].lon, pts[i + 1].lat, pts[i + 1].lon);
      segLengths.push(len);
      totalLen += len;
    }

    // Determine target speed (simulated 0–100 launch overrides temporarily)
    let targetSpeed = this.demoOverrideSpeedKmh ?? scenario.baseSpeedKmh;
    if (this.demoLaunchPhase === "running") {
      const tSec = (performance.now() - this.demoLaunchStartMs) / 1000.0;
      // Smooth ~6.2s 0–100 km/h electric/turbo curve
      const launchKmh = Math.min(112, 118 * (1 - Math.exp(-tSec * 0.34)));
      targetSpeed = launchKmh;
      if (launchKmh >= 104) {
        this.demoLaunchPhase = null;
      }
    }

    // Locate segment along real Taiwan coordinates
    let remain = this.demoProgressM;
    let segIdx = 0;
    while (segIdx < segLengths.length - 1 && remain > segLengths[segIdx]) {
      remain -= segLengths[segIdx];
      segIdx++;
    }
    const segLen = Math.max(1, segLengths[segIdx]);
    const frac = Math.min(1, Math.max(0, remain / segLen));
    const a = pts[segIdx];
    const b = pts[segIdx + 1];

    if (this.demoOverrideSpeedKmh === null && this.demoLaunchPhase === null) {
      targetSpeed = a.speed + (b.speed - a.speed) * frac;
    }

    this.state.prevSpeedKmh = this.state.speedKmh;
    const accelRate = this.demoLaunchPhase === "running" ? 18.0 : 4.5;
    this.state.speedKmh += (targetSpeed - this.state.speedKmh) * Math.min(1, dt * accelRate);

    // Advance coordinate position
    this.demoProgressM += (this.state.speedKmh / 3.6) * dt;
    let looped = false;
    if (this.demoProgressM >= totalLen) {
      this.demoProgressM = 0;
      looped = true;
    }

    const lat = a.lat + (b.lat - a.lat) * frac;
    const lon = a.lon + (b.lon - a.lon) * frac;
    const course = bearingDeg(a.lat, a.lon, b.lat, b.lon);

    const accelMps2 = dt > 0.001 ? (this.state.speedKmh - this.state.prevSpeedKmh) / 3.6 / dt : 0;
    this.state.longG = this.state.longG * 0.8 + Math.max(-1.2, Math.min(1.2, accelMps2 / 9.81)) * 0.2;
    const swayCurve = Math.sin(this.demoProgressM * 0.014) * 0.16;
    this.state.latG = this.state.latG * 0.85 + swayCurve * 1.6 * 0.15;
    const totalG = Math.hypot(this.state.latG, this.state.longG);
    if (totalG > this.state.peakG) this.state.peakG = totalG;

    this.state.lat = lat;
    this.state.lon = lon;
    this.state.courseDeg = course;
    this.state.curveHint = swayCurve;
    this.state.isBraking = this.state.speedKmh < this.state.prevSpeedKmh - 1.2 || this.state.longG < -0.18;
    return { looped };
  }
}
