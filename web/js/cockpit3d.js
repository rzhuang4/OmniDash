/**
 * Self-contained HiDPI 60 FPS perspective 3D Cockpit renderer (zero CDN deps).
 * Renders:
 * - Curved 3-lane Taiwan highway/arterial road with depth fog & asphalt sheen
 * - Double-yellow center line, dashed lane dividers & reflective road studs
 * - Tunnel overhead ribs & dimmed ceiling lighting (auto-enabled in 隧道 zones)
 * - Roadside speed camera gantry approaching in perspective when alert < 650m
 * - Taiwan traffic actors (機車 scooter, sedan, truck) with distance badges
 * - Procedural ego vehicle with dynamic brake lights & headlight projection cone
 */

export class Cockpit3DRenderer {
  constructor(canvas) {
    this.canvas = canvas;
    this.ctx = canvas.getContext("2d", { alpha: false });
    this.width = 0;
    this.height = 0;
    this.dpr = Math.min(window.devicePixelRatio || 1, 2);
    this.scrollZ = 0;
    this.curveTarget = 0;
    this.curveCurrent = 0;
    this.tunnelBlend = 0;
    this.time = 0;
    this.demoActors = [
      { id: "m1", kind: "scooter", lane: 0.92, z: 18, speedOffset: -12 },
      { id: "c1", kind: "sedan", lane: 0.02, z: 46, speedOffset: -6 },
      { id: "m2", kind: "scooter", lane: -0.96, z: 62, speedOffset: -16 },
      { id: "t1", kind: "truck", lane: 0.98, z: 88, speedOffset: -20 },
    ];
    this.resize();
  }

  resize() {
    if (!this.canvas) return;
    const rect = this.canvas.getBoundingClientRect();
    const w = Math.max(1, Math.floor(rect.width));
    const h = Math.max(1, Math.floor(rect.height));
    this.dpr = Math.min(window.devicePixelRatio || 1, 2);
    if (w !== this.width || h !== this.height || this.canvas.width !== Math.floor(w * this.dpr)) {
      this.width = w;
      this.height = h;
      this.canvas.width = Math.floor(w * this.dpr);
      this.canvas.height = Math.floor(h * this.dpr);
    }
  }

  _project(worldX, worldY, worldZ, horizonY, fov) {
    const z = Math.max(1.0, worldZ);
    const scale = fov / z;
    const curveShift = this.curveCurrent * worldZ * worldZ * 0.011;
    const sx = this.width * 0.5 + (worldX + curveShift) * scale;
    const sy = horizonY + worldY * scale;
    return { x: sx, y: sy, scale };
  }

  render(dt, state) {
    if (!this.ctx) return;
    this.resize();

    const ctx = this.ctx;
    const w = this.width;
    const h = this.height;
    this.time += dt;

    const speedMps = Math.max(0, (state.speedKmh || 0) / 3.6);
    const isTunnel = Boolean(state.isTunnel);
    const isDemo = Boolean(state.isDemo);
    const isBraking = Boolean(state.isBraking);
    const severity = state.alertSeverity || "none";
    const steeringHint = state.curveHint || 0;

    // Smooth transitions
    this.scrollZ = (this.scrollZ + speedMps * dt * 2.2) % 10000;
    this.curveTarget = steeringHint;
    this.curveCurrent += (this.curveTarget - this.curveCurrent) * Math.min(1, dt * 2.2);
    this.tunnelBlend += ((isTunnel ? 1 : 0) - this.tunnelBlend) * Math.min(1, dt * 2.8);

    // Advance Demo traffic actors
    if (isDemo && speedMps > 0.5) {
      for (const actor of this.demoActors) {
        const relMps = Math.max(-8, Math.min(14, (speedMps * 3.6 - (state.speedKmh + actor.speedOffset)) / 3.6));
        actor.z -= (relMps + 2.5) * dt * 0.65;
        if (actor.z < 10) {
          actor.z = 92 + Math.random() * 28;
          if (actor.kind === "scooter") {
            actor.lane = Math.random() > 0.5 ? 0.88 + Math.random() * 0.14 : -0.96 - Math.random() * 0.08;
          }
        }
      }
    }

    ctx.save();
    ctx.scale(this.dpr, this.dpr);

    const horizonY = h * (w > h ? 0.43 : 0.41);
    const fov = Math.min(w, h) * 0.86;
    const roadHalfWidth = 5.4;
    const camHeight = 3.15 + Math.min(0.45, (state.speedKmh || 0) / 260);
    const maxZ = 128;

    // 1. Sky / Ambient Background (no grid clichés, pure automotive twilight-obsidian gradient)
    const skyGrad = ctx.createLinearGradient(0, 0, 0, horizonY + 24);
    if (this.tunnelBlend > 0.05) {
      skyGrad.addColorStop(0, "#030406");
      skyGrad.addColorStop(0.55, "#070A0F");
      skyGrad.addColorStop(1, "#0E131B");
    } else {
      skyGrad.addColorStop(0, "#05070A");
      skyGrad.addColorStop(0.6, "#090E16");
      skyGrad.addColorStop(1, "#121A26");
    }
    ctx.fillStyle = skyGrad;
    ctx.fillRect(0, 0, w, h);

    // Subtle horizon glow
    const glowColor =
      severity === "critical"
        ? "rgba(239, 68, 68, 0.16)"
        : severity === "caution"
        ? "rgba(245, 158, 11, 0.12)"
        : this.tunnelBlend > 0.3
        ? "rgba(251, 191, 36, 0.09)"
        : "rgba(56, 189, 248, 0.08)";
    const horizonGlow = ctx.createRadialGradient(w * 0.5, horizonY, 8, w * 0.5, horizonY, Math.max(w * 0.65, 280));
    horizonGlow.addColorStop(0, glowColor);
    horizonGlow.addColorStop(1, "rgba(0, 0, 0, 0)");
    ctx.fillStyle = horizonGlow;
    ctx.fillRect(0, 0, w, horizonY + 140);

    // Ground plane below horizon
    const groundGrad = ctx.createLinearGradient(0, horizonY, 0, h);
    groundGrad.addColorStop(0, "#0A0E14");
    groundGrad.addColorStop(0.35, "#07090D");
    groundGrad.addColorStop(1, "#040608");
    ctx.fillStyle = groundGrad;
    ctx.fillRect(0, horizonY, w, h - horizonY);

    // 2. Tunnel outer shell ribs if inside tunnel zone
    if (this.tunnelBlend > 0.02) {
      this._drawTunnelShell(ctx, horizonY, fov, roadHalfWidth, maxZ);
    }

    // 3. Road Ribbon (segmented back-to-front for smooth curvature)
    const segStep = 4.0;
    const zOffset = this.scrollZ % segStep;
    for (let z = maxZ; z >= 4; z -= segStep) {
      const z0 = Math.max(2.4, z - zOffset);
      const z1 = Math.max(2.5, z0 + segStep);
      const pL0 = this._project(-roadHalfWidth, camHeight, z0, horizonY, fov);
      const pR0 = this._project(roadHalfWidth, camHeight, z0, horizonY, fov);
      const pL1 = this._project(-roadHalfWidth, camHeight, z1, horizonY, fov);
      const pR1 = this._project(roadHalfWidth, camHeight, z1, horizonY, fov);

      const bandIdx = Math.floor((z + Math.floor(this.scrollZ / segStep) * segStep) / segStep);
      const asphaltBase = bandIdx % 2 === 0 ? 20 : 17;
      const depthFade = 1 - Math.min(0.65, z0 / maxZ);
      const r = Math.round(asphaltBase + depthFade * 10);
      const g = Math.round(asphaltBase + 3 + depthFade * 11);
      const b = Math.round(asphaltBase + 8 + depthFade * 15);

      ctx.beginPath();
      ctx.moveTo(pL1.x, pL1.y);
      ctx.lineTo(pR1.x, pR1.y);
      ctx.lineTo(pR0.x, pR0.y);
      ctx.lineTo(pL0.x, pL0.y);
      ctx.closePath();
      ctx.fillStyle = `rgb(${r},${g},${b})`;
      ctx.fill();

      // Shoulders / concrete curbs
      const curbW = 0.28;
      const pCL0 = this._project(-roadHalfWidth - curbW, camHeight, z0, horizonY, fov);
      const pCL1 = this._project(-roadHalfWidth - curbW, camHeight, z1, horizonY, fov);
      const pCR0 = this._project(roadHalfWidth + curbW, camHeight, z0, horizonY, fov);
      const pCR1 = this._project(roadHalfWidth + curbW, camHeight, z1, horizonY, fov);

      ctx.fillStyle = `rgba(148, 163, 184, ${(0.22 * depthFade).toFixed(3)})`;
      ctx.beginPath();
      ctx.moveTo(pCL1.x, pCL1.y);
      ctx.lineTo(pL1.x, pL1.y);
      ctx.lineTo(pL0.x, pL0.y);
      ctx.lineTo(pCL0.x, pCL0.y);
      ctx.closePath();
      ctx.fill();

      ctx.beginPath();
      ctx.moveTo(pR1.x, pR1.y);
      ctx.lineTo(pCR1.x, pCR1.y);
      ctx.lineTo(pCR0.x, pCR0.y);
      ctx.lineTo(pR0.x, pR0.y);
      ctx.closePath();
      ctx.fill();

      // Outer white edge lines
      ctx.fillStyle = `rgba(226, 232, 240, ${(0.42 * depthFade).toFixed(3)})`;
      this._drawRoadStripe(ctx, -roadHalfWidth + 0.24, 0.11, camHeight, z0, z1, horizonY, fov);
      this._drawRoadStripe(ctx, roadHalfWidth - 0.24, 0.11, camHeight, z0, z1, horizonY, fov);

      // Taiwan lane markers: dashed white right/left lane dividers
      if (Math.floor((z0 + this.scrollZ) / 6.0) % 2 === 0) {
        const dashAlpha = 0.56 * depthFade;
        ctx.fillStyle =
          severity === "critical"
            ? `rgba(248, 113, 113, ${dashAlpha.toFixed(3)})`
            : `rgba(241, 245, 249, ${dashAlpha.toFixed(3)})`;
        this._drawRoadStripe(ctx, -1.75, 0.08, camHeight, z0, z1, horizonY, fov);
        this._drawRoadStripe(ctx, 1.75, 0.08, camHeight, z0, z1, horizonY, fov);
      }

      // Subtle double amber-yellow left divider cue (urban Taiwan feel in tunnel/surface)
      if (this.tunnelBlend > 0.25) {
        ctx.fillStyle = `rgba(245, 158, 11, ${(0.38 * depthFade * this.tunnelBlend).toFixed(3)})`;
        this._drawRoadStripe(ctx, -roadHalfWidth + 0.55, 0.07, camHeight, z0, z1, horizonY, fov);
        this._drawRoadStripe(ctx, roadHalfWidth - 0.55, 0.07, camHeight, z0, z1, horizonY, fov);
      }

      // Reflective cat-eye studs along lane boundaries
      if (bandIdx % 3 === 0) {
        const studAlpha = 0.5 * depthFade;
        const pSL = this._project(-1.75, camHeight - 0.03, z0, horizonY, fov);
        const pSR = this._project(1.75, camHeight - 0.03, z0, horizonY, fov);
        const rStud = Math.max(0.8, pSL.scale * 0.06);
        ctx.fillStyle =
          severity === "critical"
            ? `rgba(239, 68, 68, ${studAlpha.toFixed(3)})`
            : `rgba(251, 191, 36, ${(studAlpha * 0.65).toFixed(3)})`;
        ctx.beginPath();
        ctx.arc(pSL.x, pSL.y, rStud, 0, Math.PI * 2);
        ctx.arc(pSR.x, pSR.y, rStud, 0, Math.PI * 2);
        ctx.fill();
      }
    }

    // 4. Roadside speed-camera / interval gantry approaching in perspective
    if (state.activeInterval || (typeof state.cameraDistM === "number" && state.cameraDistM <= 600)) {
      const targetDist = state.activeInterval
        ? Math.max(18, Math.min(110, (state.activeInterval.remainingMeters % 120) || 40))
        : Math.max(16, Math.min(116, state.cameraDistM * 0.19));
      this._drawGantry(ctx, targetDist, camHeight, roadHalfWidth, horizonY, fov, severity, Boolean(state.activeInterval));
    }

    // 5. Traffic Actors (Taiwan motorcycles + cars) in Demo Drive
    if (isDemo) {
      const sorted = [...this.demoActors].sort((a, b) => b.z - a.z);
      for (const actor of sorted) {
        this._drawActor(ctx, actor, camHeight, horizonY, fov);
      }
    }

    // 6. Headlight Projection Cone ahead of ego vehicle
    const egoZ = 9.2;
    const beamNearL = this._project(-0.9, camHeight, egoZ - 0.2, horizonY, fov);
    const beamNearR = this._project(0.9, camHeight, egoZ - 0.2, horizonY, fov);
    const beamFarL = this._project(-3.6, camHeight, egoZ + 38, horizonY, fov);
    const beamFarR = this._project(3.6, camHeight, egoZ + 38, horizonY, fov);
    const beamGrad = ctx.createLinearGradient(0, beamNearL.y, 0, beamFarL.y);
    beamGrad.addColorStop(0, "rgba(226, 238, 255, 0.20)");
    beamGrad.addColorStop(0.65, "rgba(186, 214, 255, 0.06)");
    beamGrad.addColorStop(1, "rgba(186, 214, 255, 0)");
    ctx.fillStyle = beamGrad;
    ctx.beginPath();
    ctx.moveTo(beamNearL.x, beamNearL.y);
    ctx.lineTo(beamNearR.x, beamNearR.y);
    ctx.lineTo(beamFarR.x, beamFarR.y);
    ctx.lineTo(beamFarL.x, beamFarL.y);
    ctx.closePath();
    ctx.fill();

    // 7. Procedural Sleek 3D Ego Vehicle (low-profile coupe silhouette)
    this._drawEgoCar(ctx, egoZ, camHeight, horizonY, fov, isBraking || severity === "critical", state.latG || 0);

    // 8. Speed radial vignette at high speed or critical alert
    const edgeGrad = ctx.createRadialGradient(w * 0.5, h * 0.5, Math.min(w, h) * 0.34, w * 0.5, h * 0.5, Math.max(w, h) * 0.72);
    edgeGrad.addColorStop(0, "rgba(0,0,0,0)");
    edgeGrad.addColorStop(
      1,
      severity === "critical" ? "rgba(185, 28, 28, 0.22)" : "rgba(3, 5, 8, 0.52)"
    );
    ctx.fillStyle = edgeGrad;
    ctx.fillRect(0, 0, w, h);

    ctx.restore();
  }

  _drawRoadStripe(ctx, centerX, halfW, camHeight, z0, z1, horizonY, fov) {
    const a = this._project(centerX - halfW, camHeight, z0, horizonY, fov);
    const b = this._project(centerX + halfW, camHeight, z0, horizonY, fov);
    const c = this._project(centerX + halfW, camHeight, z1, horizonY, fov);
    const d = this._project(centerX - halfW, camHeight, z1, horizonY, fov);
    ctx.beginPath();
    ctx.moveTo(a.x, a.y);
    ctx.lineTo(b.x, b.y);
    ctx.lineTo(c.x, c.y);
    ctx.lineTo(d.x, d.y);
    ctx.closePath();
    ctx.fill();
  }

  _drawTunnelShell(ctx, horizonY, fov, roadHalfWidth, maxZ) {
    const alpha = this.tunnelBlend;
    const spacing = 14.0;
    const offset = this.scrollZ % spacing;
    const wallX = roadHalfWidth + 1.1;
    const archH = 5.4;

    for (let z = maxZ; z >= 6; z -= spacing) {
      const zr = Math.max(4.5, z - offset);
      const fade = (1 - Math.min(0.75, zr / maxZ)) * alpha;
      const pL = this._project(-wallX, 3.15, zr, horizonY, fov);
      const pR = this._project(wallX, 3.15, zr, horizonY, fov);
      const pTopL = this._project(-wallX + 0.5, 3.15 - archH, zr, horizonY, fov);
      const pTopR = this._project(wallX - 0.5, 3.15 - archH, zr, horizonY, fov);
      const pPeak = this._project(0, 3.15 - archH - 1.2, zr, horizonY, fov);

      ctx.strokeStyle = `rgba(100, 116, 139, ${(0.28 * fade).toFixed(3)})`;
      ctx.lineWidth = Math.max(1, pL.scale * 0.14);
      ctx.beginPath();
      ctx.moveTo(pL.x, pL.y);
      ctx.lineTo(pTopL.x, pTopL.y);
      ctx.quadraticCurveTo(pPeak.x, pPeak.y, pTopR.x, pTopR.y);
      ctx.lineTo(pR.x, pR.y);
      ctx.stroke();

      // Overhead warm tunnel luminaire bar
      const pLumL = this._project(-1.6, 3.15 - archH + 0.15, zr, horizonY, fov);
      const pLumR = this._project(1.6, 3.15 - archH + 0.15, zr, horizonY, fov);
      ctx.strokeStyle = `rgba(253, 230, 138, ${(0.65 * fade).toFixed(3)})`;
      ctx.lineWidth = Math.max(1.2, pLumL.scale * 0.12);
      ctx.beginPath();
      ctx.moveTo(pLumL.x, pLumL.y);
      ctx.lineTo(pLumR.x, pLumR.y);
      ctx.stroke();
    }
  }

  _drawGantry(ctx, z, camHeight, roadHalfWidth, horizonY, fov, severity, isInterval) {
    const fade = 1 - Math.min(0.68, z / 128);
    const pBaseL = this._project(-roadHalfWidth - 0.45, camHeight, z, horizonY, fov);
    const pBaseR = this._project(roadHalfWidth + 0.45, camHeight, z, horizonY, fov);
    const pTopL = this._project(-roadHalfWidth - 0.45, camHeight - 5.2, z, horizonY, fov);
    const pTopR = this._project(roadHalfWidth + 0.45, camHeight - 5.2, z, horizonY, fov);

    const pulse = 0.55 + 0.45 * Math.sin(this.time * 7.5);
    const accent =
      severity === "critical"
        ? `rgba(239, 68, 68, ${(fade * pulse).toFixed(3)})`
        : isInterval
        ? `rgba(245, 158, 11, ${(fade * 0.85).toFixed(3)})`
        : `rgba(16, 185, 129, ${(fade * 0.8).toFixed(3)})`;

    ctx.strokeStyle = `rgba(148, 163, 184, ${(fade * 0.65).toFixed(3)})`;
    ctx.lineWidth = Math.max(1.5, pBaseL.scale * 0.16);
    ctx.beginPath();
    ctx.moveTo(pBaseL.x, pBaseL.y);
    ctx.lineTo(pTopL.x, pTopL.y);
    ctx.lineTo(pTopR.x, pTopR.y);
    ctx.lineTo(pBaseR.x, pBaseR.y);
    ctx.stroke();

    // Overhead camera beacon bar
    const pMid = this._project(0, camHeight - 5.2, z, horizonY, fov);
    const barW = Math.max(24, (pTopR.x - pTopL.x) * 0.45);
    ctx.fillStyle = accent;
    ctx.fillRect(pMid.x - barW * 0.5, pMid.y - Math.max(2, pMid.scale * 0.14), barW, Math.max(3, pMid.scale * 0.24));
  }

  _drawActor(ctx, actor, camHeight, horizonY, fov) {
    const x = actor.lane * 3.1;
    const p = this._project(x, camHeight, actor.z, horizonY, fov);
    const s = p.scale;
    if (s < 3.5) return;

    const fade = 1 - Math.min(0.6, actor.z / 120);
    if (actor.kind === "scooter") {
      const w = 0.68 * s;
      const h = 1.48 * s;
      // Soft ground shadow
      ctx.fillStyle = `rgba(0,0,0,${(0.45 * fade).toFixed(2)})`;
      ctx.beginPath();
      ctx.ellipse(p.x, p.y, w * 0.85, Math.max(2, h * 0.12), 0, 0, Math.PI * 2);
      ctx.fill();
      // Body + rider silhouette
      ctx.fillStyle = `rgba(148, 163, 184, ${(0.55 * fade).toFixed(2)})`;
      ctx.beginPath();
      ctx.roundRect(p.x - w * 0.42, p.y - h * 0.62, w * 0.84, h * 0.58, Math.max(2, w * 0.2));
      ctx.fill();
      ctx.fillStyle = `rgba(226, 232, 240, ${(0.7 * fade).toFixed(2)})`;
      ctx.beginPath();
      ctx.arc(p.x, p.y - h * 0.78, Math.max(2.5, w * 0.34), 0, Math.PI * 2);
      ctx.fill();
      // Tail light dot
      ctx.fillStyle = `rgba(239, 68, 68, ${(0.95 * fade).toFixed(2)})`;
      ctx.fillRect(p.x - w * 0.18, p.y - h * 0.35, w * 0.36, Math.max(2, h * 0.08));
    } else if (actor.kind === "truck") {
      const w = 2.3 * s;
      const h = 2.9 * s;
      ctx.fillStyle = `rgba(0,0,0,${(0.5 * fade).toFixed(2)})`;
      ctx.beginPath();
      ctx.ellipse(p.x, p.y, w * 0.55, Math.max(3, h * 0.08), 0, 0, Math.PI * 2);
      ctx.fill();
      ctx.fillStyle = `rgba(71, 85, 105, ${(0.75 * fade).toFixed(2)})`;
      ctx.beginPath();
      ctx.roundRect(p.x - w * 0.48, p.y - h * 0.92, w * 0.96, h * 0.86, Math.max(3, w * 0.06));
      ctx.fill();
      ctx.fillStyle = `rgba(239, 68, 68, ${(0.9 * fade).toFixed(2)})`;
      ctx.fillRect(p.x - w * 0.44, p.y - h * 0.18, w * 0.18, Math.max(2, h * 0.05));
      ctx.fillRect(p.x + w * 0.26, p.y - h * 0.18, w * 0.18, Math.max(2, h * 0.05));
    } else {
      const w = 1.9 * s;
      const h = 1.45 * s;
      ctx.fillStyle = `rgba(0,0,0,${(0.48 * fade).toFixed(2)})`;
      ctx.beginPath();
      ctx.ellipse(p.x, p.y, w * 0.56, Math.max(2, h * 0.14), 0, 0, Math.PI * 2);
      ctx.fill();
      ctx.fillStyle = `rgba(100, 116, 139, ${(0.78 * fade).toFixed(2)})`;
      ctx.beginPath();
      ctx.roundRect(p.x - w * 0.48, p.y - h * 0.62, w * 0.96, h * 0.52, Math.max(3, w * 0.12));
      ctx.fill();
      ctx.fillStyle = `rgba(30, 41, 59, ${(0.85 * fade).toFixed(2)})`;
      ctx.beginPath();
      ctx.roundRect(p.x - w * 0.34, p.y - h * 0.98, w * 0.68, h * 0.42, Math.max(3, w * 0.12));
      ctx.fill();
      ctx.fillStyle = `rgba(239, 68, 68, ${(0.92 * fade).toFixed(2)})`;
      ctx.fillRect(p.x - w * 0.42, p.y - h * 0.42, w * 0.22, Math.max(2, h * 0.08));
      ctx.fillRect(p.x + w * 0.20, p.y - h * 0.42, w * 0.22, Math.max(2, h * 0.08));
    }
  }

  _drawEgoCar(ctx, egoZ, camHeight, horizonY, fov, brakeOn, latG) {
    const swayX = Math.max(-0.35, Math.min(0.35, -latG * 0.45));
    const p = this._project(swayX, camHeight, egoZ, horizonY, fov);
    const s = p.scale;
    const carW = 2.02 * s;
    const carH = 1.32 * s;
    const cx = p.x;
    const cy = p.y;

    // Ground contact shadow
    ctx.fillStyle = "rgba(0, 0, 0, 0.72)";
    ctx.beginPath();
    ctx.ellipse(cx, cy + 2, carW * 0.58, carH * 0.16, 0, 0, Math.PI * 2);
    ctx.fill();

    // Tire silhouettes
    ctx.fillStyle = "#080A0D";
    ctx.fillRect(cx - carW * 0.47, cy - carH * 0.22, carW * 0.16, carH * 0.26);
    ctx.fillRect(cx + carW * 0.31, cy - carH * 0.22, carW * 0.16, carH * 0.26);

    // Lower body metallic slate
    const bodyGrad = ctx.createLinearGradient(cx, cy - carH * 0.72, cx, cy);
    bodyGrad.addColorStop(0, "#334155");
    bodyGrad.addColorStop(0.45, "#1E293B");
    bodyGrad.addColorStop(1, "#0F172A");
    ctx.fillStyle = bodyGrad;
    ctx.beginPath();
    ctx.moveTo(cx - carW * 0.49, cy - carH * 0.18);
    ctx.lineTo(cx - carW * 0.45, cy - carH * 0.6);
    ctx.quadraticCurveTo(cx, cy - carH * 0.72, cx + carW * 0.45, cy - carH * 0.6);
    ctx.lineTo(cx + carW * 0.49, cy - carH * 0.18);
    ctx.quadraticCurveTo(cx, cy - carH * 0.08, cx - carW * 0.49, cy - carH * 0.18);
    ctx.closePath();
    ctx.fill();

    // Subtle specular highlight strip across trunk
    ctx.strokeStyle = "rgba(226, 232, 240, 0.24)";
    ctx.lineWidth = Math.max(1, s * 0.025);
    ctx.beginPath();
    ctx.moveTo(cx - carW * 0.39, cy - carH * 0.56);
    ctx.quadraticCurveTo(cx, cy - carH * 0.64, cx + carW * 0.39, cy - carH * 0.56);
    ctx.stroke();

    // Greenhouse / Rear windshield
    const glassGrad = ctx.createLinearGradient(cx, cy - carH * 1.02, cx, cy - carH * 0.55);
    glassGrad.addColorStop(0, "#1E293B");
    glassGrad.addColorStop(1, "#05070A");
    ctx.fillStyle = glassGrad;
    ctx.beginPath();
    ctx.moveTo(cx - carW * 0.38, cy - carH * 0.58);
    ctx.lineTo(cx - carW * 0.27, cy - carH * 0.99);
    ctx.quadraticCurveTo(cx, cy - carH * 1.06, cx + carW * 0.27, cy - carH * 0.99);
    ctx.lineTo(cx + carW * 0.38, cy - carH * 0.58);
    ctx.closePath();
    ctx.fill();

    // Rear glass roof rim reflection
    ctx.strokeStyle = "rgba(203, 213, 225, 0.32)";
    ctx.lineWidth = Math.max(1, s * 0.02);
    ctx.beginPath();
    ctx.moveTo(cx - carW * 0.24, cy - carH * 0.98);
    ctx.quadraticCurveTo(cx, cy - carH * 1.04, cx + carW * 0.24, cy - carH * 0.98);
    ctx.stroke();

    // Full-width taillight signature bar
    const tailAlpha = brakeOn ? 1.0 : 0.72;
    ctx.strokeStyle = brakeOn
      ? `rgba(255, 68, 68, ${tailAlpha})`
      : `rgba(220, 38, 38, ${tailAlpha})`;
    ctx.lineWidth = Math.max(2.5, carH * (brakeOn ? 0.075 : 0.05));
    ctx.lineCap = "round";
    ctx.beginPath();
    ctx.moveTo(cx - carW * 0.42, cy - carH * 0.44);
    ctx.quadraticCurveTo(cx, cy - carH * 0.47, cx + carW * 0.42, cy - carH * 0.44);
    ctx.stroke();

    // Subtle brake illumination wash on asphalt
    if (brakeOn) {
      const wash = ctx.createRadialGradient(cx, cy - carH * 0.12, 4, cx, cy, carW * 0.78);
      wash.addColorStop(0, "rgba(239, 68, 68, 0.34)");
      wash.addColorStop(1, "rgba(239, 68, 68, 0)");
      ctx.fillStyle = wash;
      ctx.fillRect(cx - carW * 0.85, cy - carH * 0.55, carW * 1.7, carH * 0.75);
    }
  }
}
