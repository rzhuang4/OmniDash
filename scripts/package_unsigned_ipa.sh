#!/usr/bin/env bash
set -euo pipefail

APP_PATH="${1:-}"
OUTPUT_IPA="${2:-dist/OmniDash-unsigned.ipa}"

if [[ -z "$APP_PATH" || ! -d "$APP_PATH" ]]; then
  echo "Usage: $0 <path/to/OmniDash.app> [output.ipa]" >&2
  exit 1
fi

if [[ ! -d "$APP_PATH/PlugIns/OmniDashWidgets.appex" ]]; then
  echo "[error] Missing embedded WidgetKit extension: $APP_PATH/PlugIns/OmniDashWidgets.appex" >&2
  exit 1
fi

OUT_DIR="$(dirname "$OUTPUT_IPA")"
mkdir -p "$OUT_DIR"

STAGE_DIR="$(mktemp -d)"
trap 'rm -rf "$STAGE_DIR"' EXIT

mkdir -p "$STAGE_DIR/Payload"
cp -R "$APP_PATH" "$STAGE_DIR/Payload/"

# Strip stray temporary/dSYM artifacts to keep sideload IPA compact
find "$STAGE_DIR/Payload" -name "*.dSYM" -exec rm -rf {} + 2>/dev/null || true
find "$STAGE_DIR/Payload" -name ".DS_Store" -delete 2>/dev/null || true

ABS_OUT="$(python3 -c 'import os,sys; print(os.path.abspath(sys.argv[1]))' "$OUTPUT_IPA")"
python3 - "$STAGE_DIR" "$ABS_OUT" <<'PY'
import os, sys, zipfile
stage_dir, out_ipa = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(out_ipa, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=6) as zf:
    for root, dirs, files in os.walk(stage_dir):
        for fn in sorted(files):
            full = os.path.join(root, fn)
            arc = os.path.relpath(full, stage_dir)
            zf.write(full, arc)
PY

if command -v sha256sum >/dev/null 2>&1; then
  sha256sum "$OUTPUT_IPA" > "${OUTPUT_IPA}.sha256"
elif command -v shasum >/dev/null 2>&1; then
  shasum -a 256 "$OUTPUT_IPA" > "${OUTPUT_IPA}.sha256"
fi

SIZE_BYTES="$(wc -c < "$OUTPUT_IPA" | tr -d ' ')"
echo "[pack] Created $OUTPUT_IPA ($SIZE_BYTES bytes)"
cat "${OUTPUT_IPA}.sha256" 2>/dev/null || true
