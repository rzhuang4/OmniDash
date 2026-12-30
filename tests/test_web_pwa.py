#!/usr/bin/env python3
"""Automated verification suite for OmniDash Safari PWA Lite (web/)."""

import json
import struct
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
WEB = ROOT / "web"


class OmniDashWebPWATests(unittest.TestCase):
    def test_icons_exist_and_dimensions(self) -> None:
        expected = {
            "apple-touch-icon.png": (180, 180),
            "icon-192.png": (192, 192),
            "icon-512.png": (512, 512),
        }
        for name, (exp_w, exp_h) in expected.items():
            icon = WEB / "icons" / name
            self.assertTrue(icon.exists(), f"Missing icon {icon}")
            raw = icon.read_bytes()
            self.assertEqual(raw[:8], b"\x89PNG\r\n\x1a\n")
            w, h, bit_depth, color_type = struct.unpack(">IIBB", raw[16:26])
            self.assertEqual((w, h), (exp_w, exp_h), f"Bad size for {name}: {(w, h)}")
            self.assertEqual(bit_depth, 8)
            self.assertEqual(color_type, 2)

    def test_manifest_and_relative_paths(self) -> None:
        manifest_path = WEB / "manifest.webmanifest"
        self.assertTrue(manifest_path.exists())
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
        self.assertEqual(manifest["start_url"], "./")
        self.assertEqual(manifest["scope"], "./")
        self.assertEqual(manifest["display"], "standalone")
        for icon in manifest["icons"]:
            self.assertTrue(icon["src"].startswith("./"), f"Non-relative icon src: {icon['src']}")
            self.assertTrue((WEB / icon["src"].lstrip("./")).exists())

        html = (WEB / "index.html").read_text(encoding="utf-8")
        # Ensure zero external CDN links in app shell
        for forbidden in ("https://cdn.", "https://unpkg.com", "https://fonts.googleapis.com", 'src="/', 'href="/'):
            self.assertNotIn(forbidden, html, f"Forbidden pattern in index.html: {forbidden}")

    def test_service_worker_assets_exist(self) -> None:
        sw_text = (WEB / "sw.js").read_text(encoding="utf-8")
        self.assertIn("omnidash-pwa-v1", sw_text)
        # Verify every cached asset path exists on disk
        import re

        for match in re.findall(r'"(\./[^"]*)"', sw_text):
            rel = match[2:]
            target = WEB / (rel if rel else "index.html")
            self.assertTrue(target.exists(), f"sw.js references missing asset: {match}")

    def test_js_syntax_check_all_files(self) -> None:
        js_files = sorted((WEB / "js").glob("*.js")) + [WEB / "sw.js"]
        self.assertGreaterEqual(len(js_files), 8)
        for jf in js_files:
            proc = subprocess.run(
                ["node", "--check", str(jf)],
                capture_output=True,
                text=True,
            )
            self.assertEqual(proc.returncode, 0, f"Syntax error in {jf}: {proc.stderr}")

    def test_enforcement_engine_and_dtc_module_via_node(self) -> None:
        script = r"""
import assert from "node:assert/strict";
import fs from "node:fs";
import { TaiwanSpeedEnforcementEngine } from "./web/js/taiwan_enforcement.js";
import { DTC_ENTRIES, lookupDTC } from "./web/js/dtc_tw.js";

const db = JSON.parse(fs.readFileSync("./web/data/taiwan_enforcement_seed.json", "utf8"));
const engine = new TaiwanSpeedEnforcementEngine(db);

// 1. Xinhai Tunnel interval entry -> overspeed -> exit
const enter = engine.update({
  latitude: 25.0040,
  longitude: 121.5542,
  speedKmh: 50,
  courseDeg: 12,
  timestamp: 100.0,
});
assert.ok(enter.activeInterval, "Expected to enter Xinhai interval zone");
assert.equal(enter.activeInterval.zoneId, "TW-IV-XINHAI-N");

const mid = engine.update({
  latitude: 25.0066,
  longitude: 121.5548,
  speedKmh: 72,
  courseDeg: 12,
  timestamp: 112.0,
});
assert.ok(mid.activeInterval, "Expected active interval mid-tunnel");
assert.equal(mid.activeInterval.isOverAverageLimit, true, "Expected average speed over 50 km/h");
assert.ok(mid.activeInterval.suggestedMaxSpeedKmh < 50, "Expected safe target speed < 50 km/h");
assert.equal(mid.severity, "critical");

const exit = engine.update({
  latitude: 25.0092,
  longitude: 121.5554,
  speedKmh: 45,
  courseDeg: 12,
  timestamp: 145.0,
});
assert.equal(exit.activeInterval, null, "Expected to exit Xinhai interval zone at end gate");

// 2. Opposite heading cone rejection on directional fixed camera (TW-FX-001 bearing 90°)
engine.resetActiveInterval();
const oncoming = engine.update({
  latitude: 25.0454,
  longitude: 121.5460,
  speedKmh: 65,
  courseDeg: 270,
  timestamp: 200.0,
});
assert.equal(oncoming.nearestCamera, null, "Oncoming directional camera should be ignored");

// 3. Verify all 55 Taiwan DTC entries + lookup + prefix fallback
assert.equal(Object.keys(DTC_ENTRIES).length, 55, "Expected exactly 55 DTC entries");
assert.ok(lookupDTC("P0171").titleZH.includes("混合比過稀"));
assert.ok(lookupDTC("p0420").titleZH.includes("觸媒"));
assert.ok(lookupDTC("U9999").adviceZH.includes("CAN Bus"));

console.log("NODE_MODULE_TESTS_OK");
"""
        proc = subprocess.run(
            ["node", "--input-type=module", "-e", script],
            cwd=ROOT,
            capture_output=True,
            text=True,
        )
        self.assertEqual(proc.returncode, 0, f"Node test failed:\nSTDOUT:{proc.stdout}\nSTDERR:{proc.stderr}")
        self.assertIn("NODE_MODULE_TESTS_OK", proc.stdout)


if __name__ == "__main__":
    unittest.main()
