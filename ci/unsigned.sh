#!/bin/bash
# Builds an unsigned Release iOS device .ipa using Tauri's --no-sign flag and saves ios-build/App-unsigned.ipa.
# Needs no Apple account and no secrets.
set -euo pipefail
# shellcheck source=ci/common.sh
. "$(dirname "$0")/common.sh"

detect_tauri_xcode

echo "Building unsigned Release iOS device .ipa (aarch64-apple-ios)"
run_tauri ios build --ci --target aarch64 --no-sign

ipa_path="$(find "$TAURI_IOS_DIR/build/arm64" -maxdepth 1 -name '*.ipa' -type f 2>/dev/null | head -1)"
if [ -z "$ipa_path" ] || [ ! -s "$ipa_path" ]; then
  stop "Unsigned device build produced no .ipa" "Expected an .ipa under $TAURI_IOS_DIR/build/arm64 after \`tauri ios build --target aarch64 --no-sign\`."
fi

mkdir -p "$OUT_DIR"
cp -f "$ipa_path" "$OUT_DIR/App-unsigned.ipa"

if [ ! -s "$OUT_DIR/App-unsigned.ipa" ]; then
  stop "Failed to save unsigned .ipa" "$OUT_DIR/App-unsigned.ipa is missing or empty."
fi

ls -lh "$OUT_DIR/App-unsigned.ipa"
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  printf '### Unsigned iOS device build\n\nCompiled Release `aarch64-apple-ios` binary and saved `%s/App-unsigned.ipa` without signing. An unsigned `.ipa` cannot be installed on a standard iPhone until it is signed in the `sign` job.\n' "$OUT_DIR" >> "$GITHUB_STEP_SUMMARY"
fi
