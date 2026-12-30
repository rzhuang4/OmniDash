#!/usr/bin/env python3
"""Static verifier for the OmniDash Swift repository (runs on Linux/Windows without Xcode).

Checks:
1. Balanced braces/parens/brackets across all `.swift` files (ignoring comments & strings).
2. `Packages/OmniDashCore` imports strictly `Foundation` only (no UI/AV/CoreML/CoreLocation).
3. All `Apps/OmniDashApp/OmniDash.entitlements` and `OmniDashWidgets.entitlements` are empty `<dict/>`.
4. `Info.plist` files parse cleanly and main app declares `NSSupportsLiveActivities = true`.
5. Shared `OmniDashLiveAttributes` exists and is referenced by both app and widget extension.
6. Zero forbidden paid-only entitlements (`aps-environment`, `icloud`, `carplay`, `homekit`).
"""

import plistlib
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FORBIDDEN_CORE_IMPORTS = {
    "UIKit", "SwiftUI", "AVFoundation", "CoreLocation", "CoreMotion",
    "CoreML", "Vision", "SceneKit", "MapKit", "CoreBluetooth", "ActivityKit",
    "WidgetKit", "WebKit", "MediaPlayer", "Speech", "Photos", "Network",
}
FORBIDDEN_ENTITLEMENT_SUBSTRS = (
    "aps-environment", "icloud", "cloudkit", "carplay", "homekit", "application-groups"
)


def strip_swift_comments_and_strings(src: str) -> str:
    """Remove comments and string literals so delimiter checks avoid false positives."""
    out: list[str] = []
    i = 0
    n = len(src)
    while i < n:
        ch = src[i]
        nxt = src[i + 1] if i + 1 < n else ""
        if ch == "/" and nxt == "/":
            i += 2
            while i < n and src[i] != "\n":
                i += 1
        elif ch == "/" and nxt == "*":
            i += 2
            depth = 1
            while i < n and depth > 0:
                if src[i : i + 2] == "/*":
                    depth += 1
                    i += 2
                elif src[i : i + 2] == "*/":
                    depth -= 1
                    i += 2
                else:
                    i += 1
        elif src[i : i + 3] == '"""':
            i += 3
            while i < n and src[i : i + 3] != '"""':
                i += 1
            i += 3
        elif ch == '"':
            i += 1
            while i < n:
                if src[i] == "\\":
                    i += 2
                    continue
                if src[i] == '"':
                    i += 1
                    break
                i += 1
        else:
            out.append(ch)
            i += 1
    return "".join(out)


def check_delimiters(path: Path, src: str) -> list[str]:
    clean = strip_swift_comments_and_strings(src)
    stack: list[str] = []
    pairs = {")": "(", "]": "[", "}": "{"}
    errors: list[str] = []
    for ch in clean:
        if ch in "([{":
            stack.append(ch)
        elif ch in ")]}":
            if not stack or stack[-1] != pairs[ch]:
                errors.append(f"{path}: unmatched closing '{ch}'")
                return errors
            stack.pop()
    if stack:
        errors.append(f"{path}: unclosed delimiter(s) {''.join(stack)}")
    return errors


def main() -> int:
    errors: list[str] = []
    swift_files = sorted(ROOT.rglob("*.swift"))
    if not swift_files:
        print("[error] No Swift files found!", file=sys.stderr)
        return 1

    # 1. Check all Swift files
    core_dir = ROOT / "Packages" / "OmniDashCore" / "Sources"
    for sf in swift_files:
        text = sf.read_text(encoding="utf-8")
        errors.extend(check_delimiters(sf.relative_to(ROOT), text))

        if core_dir in sf.parents:
            imports = re.findall(r"^\s*import\s+([A-Za-z0-9_]+)", text, flags=re.MULTILINE)
            for mod in imports:
                if mod in FORBIDDEN_CORE_IMPORTS or mod != "Foundation":
                    errors.append(f"{sf.relative_to(ROOT)}: forbidden non-Foundation import '{mod}'")

    # 2. Validate entitlements are strictly empty (free Apple ID / SideStore safe)
    for ent_rel in (
        "Apps/OmniDashApp/OmniDash.entitlements",
        "Apps/OmniDashWidgets/OmniDashWidgets.entitlements",
    ):
        ent_path = ROOT / ent_rel
        raw_text = ent_path.read_text(encoding="utf-8").lower()
        for bad in FORBIDDEN_ENTITLEMENT_SUBSTRS:
            if bad in raw_text:
                errors.append(f"{ent_rel}: forbidden paid entitlement '{bad}'")
        with ent_path.open("rb") as f:
            plist = plistlib.load(f)
        if plist != {}:
            errors.append(f"{ent_rel}: expected empty dict, got {plist}")

    # 3. Validate Info.plists
    app_plist_path = ROOT / "Apps" / "OmniDashApp" / "Info.plist"
    with app_plist_path.open("rb") as f:
        app_plist = plistlib.load(f)
    if not app_plist.get("NSSupportsLiveActivities"):
        errors.append("Apps/OmniDashApp/Info.plist: missing NSSupportsLiveActivities = true")
    for req_key in (
        "NSCameraUsageDescription",
        "NSMicrophoneUsageDescription",
        "NSSpeechRecognitionUsageDescription",
        "NSLocationWhenInUseUsageDescription",
        "NSMotionUsageDescription",
        "NSPhotoLibraryAddUsageDescription",
        "NSBluetoothAlwaysUsageDescription",
    ):
        if not app_plist.get(req_key):
            errors.append(f"Apps/OmniDashApp/Info.plist: missing {req_key}")

    widget_plist_path = ROOT / "Apps" / "OmniDashWidgets" / "Info.plist"
    with widget_plist_path.open("rb") as f:
        widget_plist = plistlib.load(f)
    if widget_plist.get("NSExtension", {}).get("NSExtensionPointIdentifier") != "com.apple.widgetkit-extension":
        errors.append("Apps/OmniDashWidgets/Info.plist: invalid widgetkit extension point")

    # 4. Verify shared LiveActivity contract wired in both app & widget
    shared = (ROOT / "Apps" / "Shared" / "SharedLiveAttributes.swift").read_text(encoding="utf-8")
    app_ctrl = (ROOT / "Apps" / "OmniDashApp" / "NavigationMediaVoice" / "LiveActivityController.swift").read_text(encoding="utf-8")
    widget_ui = (ROOT / "Apps" / "OmniDashWidgets" / "OmniDashLiveActivityWidget.swift").read_text(encoding="utf-8")
    for name, txt in (("SharedLiveAttributes", shared), ("LiveActivityController", app_ctrl), ("OmniDashLiveActivityWidget", widget_ui)):
        if "OmniDashLiveAttributes" not in txt:
            errors.append(f"{name}: missing OmniDashLiveAttributes reference")

    # 5. Check project.yml key invariants
    proj_yml = (ROOT / "project.yml").read_text(encoding="utf-8")
    for marker in (
        "com.omnidash.app",
        "com.omnidash.app.widgets",
        "OmniDashCore",
        "buildPhase: resources",
        "taiwan_enforcement_seed.json",
        "Assets.xcassets",
        "postBuildScripts",
        "SWIFT_VERSION: \"5.9\"",
    ):
        if marker not in proj_yml:
            errors.append(f"project.yml: missing required marker '{marker}'")
    if re.search(r"(?m)^    resources:\s*$", proj_yml):
        errors.append("project.yml: invalid target-level 'resources:' key (use 'buildPhase: resources' under sources)")

    if errors:
        print(f"[FAIL] Found {len(errors)} error(s):", file=sys.stderr)
        for e in errors:
            print(f"  - {e}", file=sys.stderr)
        return 1

    print(f"[PASS] Verified {len(swift_files)} Swift files, Info.plists, empty entitlements, and project.yml invariants.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
