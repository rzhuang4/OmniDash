#!/usr/bin/env python3
"""Local Python verification suite for OmniDash (zero external pip dependencies)."""

import json
import math
import plistlib
import shutil
import struct
import subprocess
import tempfile
import unittest
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


class OmniDashPipelineTests(unittest.TestCase):
    def test_taiwan_seed_json_schema_and_bounds(self) -> None:
        seed_path = ROOT / "Apps" / "OmniDashApp" / "Resources" / "taiwan_enforcement_seed.json"
        self.assertTrue(seed_path.exists(), f"Missing {seed_path}")
        data = json.loads(seed_path.read_text(encoding="utf-8"))

        for key in ("version", "updatedAt", "source", "fixedCameras", "intervalZones", "techEnforcement"):
            self.assertIn(key, data)

        self.assertGreaterEqual(len(data["fixedCameras"]), 10)
        self.assertGreaterEqual(len(data["intervalZones"]), 6)
        self.assertGreaterEqual(len(data["techEnforcement"]), 5)

        for pt in data["fixedCameras"] + data["techEnforcement"]:
            self.assertTrue(21.8 <= pt["latitude"] <= 25.4, f"Bad lat: {pt}")
            self.assertTrue(119.3 <= pt["longitude"] <= 122.1, f"Bad lon: {pt}")
            self.assertGreater(pt["speedLimitKmh"], 0)

        for zone in data["intervalZones"]:
            self.assertTrue(21.8 <= zone["startLat"] <= 25.4)
            self.assertTrue(21.8 <= zone["endLat"] <= 25.4)
            self.assertGreater(zone["lengthMeters"], 100.0)
            self.assertGreater(zone["speedLimitKmh"], 0)

    def test_interval_speed_and_monocular_math_crosscheck(self) -> None:
        # Cross-check: 1000m zone, limit 60 km/h (60s budget).
        # Traveled 500m in 20s -> avg = 90 km/h; remaining 500m in 40s -> suggested <= 45 km/h
        length_m = 1000.0
        limit_kmh = 60.0
        traveled_m = 500.0
        elapsed_s = 20.0
        avg_kmh = (traveled_m / elapsed_s) * 3.6
        total_budget_s = length_m / (limit_kmh / 3.6)
        rem_budget_s = total_budget_s - elapsed_s
        suggested_kmh = ((length_m - traveled_m) / rem_budget_s) * 3.6
        self.assertAlmostEqual(avg_kmh, 90.0, places=3)
        self.assertAlmostEqual(suggested_kmh, 45.0, places=3)

        # Cross-check monocular ground-plane projection
        height_m = 1.25
        v_fov_rad = math.radians(45.0)
        fy = 0.5 / math.tan(v_fov_rad * 0.5)
        dy_close = 0.77 - 0.5
        dy_far = 0.55 - 0.5
        z_close = height_m / math.tan(math.atan2(dy_close, fy))
        z_far = height_m / math.tan(math.atan2(dy_far, fy))
        self.assertLess(z_close, z_far)
        self.assertTrue(2.0 < z_close < 10.0)

    def test_rfdetr_export_dry_run_contract(self) -> None:
        proc = subprocess.run(
            ["python3", "scripts/export_rfdetr_coreml.py", "--dry-run"],
            cwd=ROOT,
            capture_output=True,
            text=True,
            check=True,
        )
        contract = json.loads(proc.stdout)
        self.assertEqual(contract["input_name"], "input")
        self.assertEqual(contract["outputs"], ["dets", "labels"])
        self.assertEqual(contract["precision"], "float16")
        self.assertTrue(contract["coreml_neural_engine"])
        self.assertEqual(contract["input_shape"], [1, 3, 384, 384])

    def test_app_icon_png_valid_1024_rgb(self) -> None:
        icon_path = ROOT / "Apps" / "OmniDashApp" / "Assets.xcassets" / "AppIcon.appiconset" / "AppIcon.png"
        self.assertTrue(icon_path.exists())
        raw = icon_path.read_bytes()
        self.assertEqual(raw[:8], b"\x89PNG\r\n\x1a\n")
        ihdr_len = struct.unpack(">I", raw[8:12])[0]
        self.assertEqual(raw[12:16], b"IHDR")
        self.assertEqual(ihdr_len, 13)
        width, height, bit_depth, color_type = struct.unpack(">IIBB", raw[16:26])
        self.assertEqual((width, height), (1024, 1024))
        self.assertEqual(bit_depth, 8)
        self.assertEqual(color_type, 2)  # RGB, no alpha channel

    def test_plists_entitlements_and_workflows_exist(self) -> None:
        for rel in (
            "project.yml",
            ".github/workflows/build-ios-ipa.yml",
            "docs/SIDELOAD_GUIDE.md",
            "README.md",
        ):
            path = ROOT / rel
            self.assertTrue(path.exists(), f"Missing {rel}")
            self.assertGreater(path.stat().st_size, 100)

        ci_text = (ROOT / ".github" / "workflows" / "build-ios-ipa.yml").read_text(encoding="utf-8")
        for needle in ("macos-26", "xcodegen", "swift test", "CODE_SIGNING_ALLOWED=NO", "OmniDash-unsigned.ipa", "taiwan_enforcement_seed.json", "Assets.car"):
            self.assertIn(needle, ci_text)

        proj_text = (ROOT / "project.yml").read_text(encoding="utf-8")
        self.assertIn("buildPhase: resources", proj_text)
        self.assertNotIn("\n    resources:", proj_text)

        # Free Apple ID empty entitlements check
        for ent in ("Apps/OmniDashApp/OmniDash.entitlements", "Apps/OmniDashWidgets/OmniDashWidgets.entitlements"):
            with (ROOT / ent).open("rb") as f:
                self.assertEqual(plistlib.load(f), {})

    def test_package_unsigned_ipa_mock(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            tmp = Path(td)
            mock_app = tmp / "OmniDash.app"
            mock_ext = mock_app / "PlugIns" / "OmniDashWidgets.appex"
            mock_ext.mkdir(parents=True)
            (mock_app / "OmniDash").write_bytes(b"MOCK_BINARY")
            (mock_ext / "OmniDashWidgets").write_bytes(b"MOCK_WIDGET")
            out_ipa = tmp / "out" / "OmniDash-unsigned.ipa"

            subprocess.run(
                ["bash", str(ROOT / "scripts" / "package_unsigned_ipa.sh"), str(mock_app), str(out_ipa)],
                cwd=ROOT,
                check=True,
                capture_output=True,
                text=True,
            )
            self.assertTrue(out_ipa.exists())
            self.assertTrue((tmp / "out" / "OmniDash-unsigned.ipa.sha256").exists())
            with zipfile.ZipFile(out_ipa, "r") as zf:
                names = set(zf.namelist())
            self.assertIn("Payload/OmniDash.app/OmniDash", names)
            self.assertIn("Payload/OmniDash.app/PlugIns/OmniDashWidgets.appex/OmniDashWidgets", names)


if __name__ == "__main__":
    unittest.main()
