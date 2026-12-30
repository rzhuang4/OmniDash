/**
 * ES module port of Packages/OmniDashCore/Sources/OmniDashCore/Taiwan/TaiwanSpeedEnforcementEngine.swift
 * Supports:
 * - Fixed speed cameras (固定測速) with heading-cone & ahead filtering
 * - Technology enforcement (科技執法)
 * - Interval speed zones (區間測速) state machine with live average & safe target speed
 */

const KIND_LABELS_ZH = {
  fixedSpeed: "固定測速照相",
  techEnforcement: "科技執法",
  intervalSpeed: "區間測速",
};

export function kindDisplayNameZH(kind) {
  return KIND_LABELS_ZH[kind] || "執法偵測點";
}

export function haversineMeters(lat1, lon1, lat2, lon2) {
  const r = 6371000.0;
  const dLat = ((lat2 - lat1) * Math.PI) / 180.0;
  const dLon = ((lon2 - lon1) * Math.PI) / 180.0;
  const p1 = (lat1 * Math.PI) / 180.0;
  const p2 = (lat2 * Math.PI) / 180.0;
  const a =
    Math.sin(dLat * 0.5) * Math.sin(dLat * 0.5) +
    Math.cos(p1) * Math.cos(p2) * Math.sin(dLon * 0.5) * Math.sin(dLon * 0.5);
  const c = 2.0 * Math.atan2(Math.sqrt(a), Math.sqrt(Math.max(0.0, 1.0 - a)));
  return r * c;
}

export function bearingDeg(lat1, lon1, lat2, lon2) {
  const p1 = (lat1 * Math.PI) / 180.0;
  const p2 = (lat2 * Math.PI) / 180.0;
  const dLon = ((lon2 - lon1) * Math.PI) / 180.0;
  const y = Math.sin(dLon) * Math.cos(p2);
  const x =
    Math.cos(p1) * Math.sin(p2) -
    Math.sin(p1) * Math.cos(p2) * Math.cos(dLon);
  let deg = (Math.atan2(y, x) * 180.0) / Math.PI;
  if (deg < 0) deg += 360.0;
  return deg;
}

export function angleDifferenceDeg(a, b) {
  let diff = (a - b) % 360.0;
  if (diff < -180.0) diff += 360.0;
  if (diff > 180.0) diff -= 360.0;
  return Math.abs(diff);
}

export class TaiwanSpeedEnforcementEngine {
  constructor(database = null) {
    this.cellSizeDeg = 0.01; // ~1.1 km spatial grid buckets
    this.cameraGrid = new Map();
    this.intervalZones = [];
    this.fixedCameras = [];
    this.techEnforcement = [];
    this.activeInterval = null;

    this.alertRadiusMeters = 650.0;
    this.headingToleranceDeg = 65.0;
    this.intervalGateRadiusMeters = 55.0;
    this.speedToleranceKmh = 3.0;

    if (database) {
      this.load(database);
    }
  }

  load(database) {
    this.cameraGrid.clear();
    this.fixedCameras = Array.isArray(database?.fixedCameras)
      ? database.fixedCameras
      : [];
    this.techEnforcement = Array.isArray(database?.techEnforcement)
      ? database.techEnforcement
      : [];
    this.intervalZones = Array.isArray(database?.intervalZones)
      ? database.intervalZones
      : [];
    this.activeInterval = null;

    const allPoints = [...this.fixedCameras, ...this.techEnforcement];
    for (const point of allPoints) {
      const key = this._gridKey(point.latitude, point.longitude);
      if (!this.cameraGrid.has(key)) {
        this.cameraGrid.set(key, []);
      }
      this.cameraGrid.get(key).push(point);
    }
  }

  resetActiveInterval() {
    this.activeInterval = null;
  }

  update({
    latitude,
    longitude,
    speedKmh,
    courseDeg,
    elevationClass = "unknown",
    timestamp,
  }) {
    const nearby = this._queryNearbyPoints(
      latitude,
      longitude,
      this.alertRadiusMeters
    );

    let bestCamera = null;
    let bestScore = Number.POSITIVE_INFINITY;
    let bestDistance = Number.POSITIVE_INFINITY;
    let elevationMismatch = false;

    for (const cam of nearby) {
      const dist = haversineMeters(
        latitude,
        longitude,
        cam.latitude,
        cam.longitude
      );
      if (dist > this.alertRadiusMeters) continue;

      // Heading alignment filter to avoid oncoming lane false alarms
      if (
        !cam.isBidirectional &&
        typeof cam.bearingDeg === "number" &&
        !Number.isNaN(cam.bearingDeg)
      ) {
        const diff = angleDifferenceDeg(courseDeg, cam.bearingDeg);
        if (diff > this.headingToleranceDeg) continue;
      }

      // Ignore cameras already passed (> 100 deg behind ego)
      if (speedKmh > 10.0) {
        const bearingToCam = bearingDeg(
          latitude,
          longitude,
          cam.latitude,
          cam.longitude
        );
        const aheadDiff = angleDifferenceDeg(courseDeg, bearingToCam);
        if (aheadDiff > 100.0 && dist > 35.0) continue;
      }

      const isMismatch =
        (elevationClass === "elevated" && !cam.isElevated) ||
        (elevationClass === "surface" && cam.isElevated);
      const score = isMismatch ? dist + 220.0 : dist;
      if (score < bestScore) {
        bestScore = score;
        bestCamera = cam;
        bestDistance = dist;
        elevationMismatch = isMismatch;
      }
    }

    const intervalStatus = this._updateIntervalZones({
      latitude,
      longitude,
      speedKmh,
      courseDeg,
      elevationClass,
      timestamp,
    });

    let severity = "none";
    let spokenHintZH = null;

    if (intervalStatus) {
      if (intervalStatus.isOverAverageLimit) {
        severity = "critical";
        const safeTarget = Math.max(
          20,
          Math.round(intervalStatus.suggestedMaxSpeedKmh)
        );
        spokenHintZH = `區間測速均速超速，目前 ${Math.round(
          intervalStatus.currentAvgSpeedKmh
        )}，建議降至 ${safeTarget} 以下`;
      } else if (speedKmh > intervalStatus.speedLimitKmh + this.speedToleranceKmh) {
        severity = "caution";
        spokenHintZH = `區間測速路段限速 ${
          intervalStatus.speedLimitKmh
        }，目前均速 ${Math.round(intervalStatus.currentAvgSpeedKmh)}`;
      } else {
        severity = "info";
      }
    } else if (bestCamera && bestDistance <= this.alertRadiusMeters) {
      const overLimit =
        bestCamera.speedLimitKmh > 0 &&
        speedKmh > bestCamera.speedLimitKmh + this.speedToleranceKmh;
      const distInt = Math.round(bestDistance);
      const label = kindDisplayNameZH(bestCamera.kind);
      if (overLimit && bestDistance <= 420.0) {
        severity = "critical";
        spokenHintZH = `前方 ${distInt} 公尺${label}，限速 ${bestCamera.speedLimitKmh}，請減速`;
      } else if (bestDistance <= 480.0 && !elevationMismatch) {
        severity = "caution";
        const limitText =
          bestCamera.speedLimitKmh > 0 ? `，限速 ${bestCamera.speedLimitKmh}` : "";
        spokenHintZH = `前方 ${distInt} 公尺${label}${limitText}`;
      } else {
        severity = "info";
      }
    }

    return {
      nearestCamera: bestCamera,
      distanceToNearestMeters: bestCamera ? bestDistance : null,
      roadElevationMatchWarning: elevationMismatch,
      activeInterval: intervalStatus,
      severity,
      spokenHintZH,
    };
  }

  _updateIntervalZones({
    latitude,
    longitude,
    speedKmh,
    courseDeg,
    elevationClass,
    timestamp,
  }) {
    if (this.activeInterval) {
      const state = this.activeInterval;
      const stepDist = haversineMeters(
        state.lastLat,
        state.lastLon,
        latitude,
        longitude
      );
      state.traveledMeters += stepDist;
      state.lastLat = latitude;
      state.lastLon = longitude;

      const distToEnd = haversineMeters(
        latitude,
        longitude,
        state.zone.endLat,
        state.zone.endLon
      );
      const elapsed = Math.max(0.1, timestamp - state.entryTime);

      if (
        distToEnd <= this.intervalGateRadiusMeters ||
        state.traveledMeters > state.zone.lengthMeters * 1.35
      ) {
        this.activeInterval = null;
        return null;
      }

      const effectiveTraveled = Math.min(
        state.zone.lengthMeters,
        Math.max(state.traveledMeters, state.zone.lengthMeters - distToEnd)
      );
      const remaining = Math.max(0.0, state.zone.lengthMeters - effectiveTraveled);
      const avgSpeedKmh = (effectiveTraveled / elapsed) * 3.6;
      const limitMps = state.zone.speedLimitKmh / 3.6;
      const totalAllowedSec = state.zone.lengthMeters / Math.max(1.0, limitMps);
      const remainingBudgetSec = totalAllowedSec - elapsed;

      let suggestedKmh;
      if (remainingBudgetSec > 1.0) {
        suggestedKmh = Math.min(
          state.zone.speedLimitKmh + 5.0,
          (remaining / remainingBudgetSec) * 3.6
        );
      } else {
        suggestedKmh = Math.max(20, state.zone.speedLimitKmh - 10);
      }

      return {
        zoneId: state.zone.id,
        zoneName: state.zone.name,
        speedLimitKmh: state.zone.speedLimitKmh,
        lengthMeters: state.zone.lengthMeters,
        traveledMeters: effectiveTraveled,
        remainingMeters: remaining,
        elapsedSeconds: elapsed,
        currentAvgSpeedKmh: avgSpeedKmh,
        suggestedMaxSpeedKmh: Math.max(0.0, suggestedKmh),
        remainingTimeBudgetSec: remainingBudgetSec,
        isOverAverageLimit: avgSpeedKmh > state.zone.speedLimitKmh,
        isTunnel: state.zone.name.includes("隧道"),
      };
    }

    for (const zone of this.intervalZones) {
      const distToStart = haversineMeters(
        latitude,
        longitude,
        zone.startLat,
        zone.startLon
      );
      if (distToStart > this.intervalGateRadiusMeters) continue;

      const headingDiff = angleDifferenceDeg(courseDeg, zone.bearingDeg);
      if (headingDiff > this.headingToleranceDeg && speedKmh >= 8.0) continue;
      if (elevationClass === "elevated" && !zone.isElevated) continue;

      this.activeInterval = {
        zone,
        entryTime: timestamp,
        traveledMeters: 0.0,
        lastLat: latitude,
        lastLon: longitude,
      };
      const limitMps = zone.speedLimitKmh / 3.6;
      return {
        zoneId: zone.id,
        zoneName: zone.name,
        speedLimitKmh: zone.speedLimitKmh,
        lengthMeters: zone.lengthMeters,
        traveledMeters: 0.0,
        remainingMeters: zone.lengthMeters,
        elapsedSeconds: 0.0,
        currentAvgSpeedKmh: speedKmh,
        suggestedMaxSpeedKmh: zone.speedLimitKmh,
        remainingTimeBudgetSec: zone.lengthMeters / Math.max(1.0, limitMps),
        isOverAverageLimit: false,
        isTunnel: zone.name.includes("隧道"),
      };
    }

    return null;
  }

  _queryNearbyPoints(latitude, longitude, radiusMeters) {
    const cellSpan = Math.max(
      1,
      Math.ceil(radiusMeters / 111000.0 / this.cellSizeDeg)
    );
    const centerLat = Math.floor(latitude / this.cellSizeDeg);
    const centerLon = Math.floor(longitude / this.cellSizeDeg);
    const results = [];
    for (let dLat = -cellSpan; dLat <= cellSpan; dLat++) {
      for (let dLon = -cellSpan; dLon <= cellSpan; dLon++) {
        const key = `${centerLat + dLat}:${centerLon + dLon}`;
        const bucket = this.cameraGrid.get(key);
        if (bucket) {
          for (const pt of bucket) results.push(pt);
        }
      }
    }
    return results;
  }

  _gridKey(lat, lon) {
    return `${Math.floor(lat / this.cellSizeDeg)}:${Math.floor(
      lon / this.cellSizeDeg
    )}`;
  }
}
