#!/bin/bash
# Builds the Tauri app for the iPhone simulator, boots it, launches it, and saves ios-build/simulator.png.
# Needs no Apple account and no secrets.
set -euo pipefail
# shellcheck source=ci/common.sh
. "$(dirname "$0")/common.sh"

# The newest iOS with a numbered iPhone. GitHub lists some runtimes twice, and the last one can hold only an iPhone Duo,
# whose two screens stop `simctl io screenshot` until one is named.
pick_simulator() {
  awk '
    /^-- / {
      runtime = $0
      sub(/^-- /, "", runtime)
      sub(/ --$/, "", runtime)
      ios = (runtime ~ /^iOS /)
      seen = 0
    }
    ios && /^ +iPhone [0-9]/ && !seen { numbered = runtime "|" $0; seen = 1 }
    ios && /^ +iPhone/ { other = runtime "|" $0 }
    END { if (numbered != "") print numbered; else if (other != "") print other }
  '
}

check_rendered_png() {
  python3 - "$1" <<'PY'
import struct, sys, zlib

with open(sys.argv[1], "rb") as f:
    data = f.read()
if data[:8] != b"\x89PNG\r\n\x1a\n":
    sys.exit(1)

pos = 8
w = h = bit_depth = color_type = 0
idat = bytearray()
while pos + 8 <= len(data):
    length, ctype = struct.unpack(">I4s", data[pos:pos+8])
    chunk = data[pos+8:pos+8+length]
    pos += 12 + length
    if ctype == b"IHDR":
        w, h, bit_depth, color_type = struct.unpack(">IIBB", chunk[:10])
    elif ctype == b"IDAT":
        idat.extend(chunk)
    elif ctype == b"IEND":
        break

if bit_depth != 8 or color_type not in (2, 6) or w < 10 or h < 10:
    sys.exit(0)

bpp = 3 if color_type == 2 else 4
stride = w * bpp
raw = zlib.decompress(bytes(idat))

prev = bytearray(stride)
colors = set()
y_start, y_end = int(h * 0.20), int(h * 0.80)
x_step = max(1, w // 40)
y_step = max(1, (y_end - y_start) // 40)

def paeth(a, b, c):
    p = a + b - c
    pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
    if pa <= pb and pa <= pc:
        return a
    return b if pb <= pc else c

offset = 0
for y in range(h):
    ftype = raw[offset]
    offset += 1
    row = bytearray(raw[offset:offset+stride])
    offset += stride
    if ftype == 1:
        for i in range(bpp, stride):
            row[i] = (row[i] + row[i - bpp]) & 0xFF
    elif ftype == 2:
        for i in range(stride):
            row[i] = (row[i] + prev[i]) & 0xFF
    elif ftype == 3:
        for i in range(stride):
            left = row[i - bpp] if i >= bpp else 0
            row[i] = (row[i] + ((left + prev[i]) >> 1)) & 0xFF
    elif ftype == 4:
        for i in range(stride):
            left = row[i - bpp] if i >= bpp else 0
            up = prev[i]
            up_left = prev[i - bpp] if i >= bpp else 0
            row[i] = (row[i] + paeth(left, up, up_left)) & 0xFF
    if y_start <= y < y_end and (y - y_start) % y_step == 0:
        for x in range(int(w * 0.1), int(w * 0.9), x_step):
            idx = x * bpp
            colors.add((row[idx], row[idx + 1], row[idx + 2]))
            if len(colors) >= 5:
                sys.exit(0)
    prev = row

sys.exit(1)
PY
}

# Offline self-test hook: verifies device picking and PNG frame detection without booting a simulator.
if [ "${CI_SIMULATOR_DRY_RUN:-}" = 1 ]; then
  picked="$(pick_simulator < "${CI_SIMCTL_DEVICES_FILE:?}")"
  printf 'PICKED=%s\n' "$picked"
  if [ -n "${CI_PROBE_PNG:-}" ]; then
    check_rendered_png "$CI_PROBE_PNG"
  fi
  exit 0
fi

detect_tauri_xcode

host_arch="$(uname -m)"
if [ "$host_arch" = "x86_64" ]; then
  sim_target="x86_64"
  sim_out_dir="$TAURI_IOS_DIR/build/x86_64"
else
  sim_target="aarch64-sim"
  sim_out_dir="$TAURI_IOS_DIR/build/arm64-sim"
fi

echo "Building Tauri iOS app for simulator target $sim_target"
run_tauri ios build --ci --debug --target "$sim_target" --no-sign

app_path="$(find "$sim_out_dir" -maxdepth 1 -name '*.app' -type d 2>/dev/null | head -1)"
if [ -z "$app_path" ]; then
  stop "Simulator build produced no .app" "Expected an .app bundle under $sim_out_dir after \`tauri ios build --debug --target $sim_target --no-sign\`."
fi

app_id="$(plutil -extract CFBundleIdentifier raw "$app_path/Info.plist" 2>/dev/null || bundle_id)"
if [ -z "$app_id" ]; then
  stop "Could not read CFBundleIdentifier" "Checked $app_path/Info.plist and $TAURI_DIR/tauri.conf.json."
fi

devices="$(xcrun simctl list devices available)"
picked="$(printf '%s\n' "$devices" | pick_simulator)"
runtime="${picked%%|*}"
device_line="${picked#*|}"
phone="$(printf '%s\n' "$device_line" | sed -n 's/.*(\([0-9A-F-]\{36\}\)).*/\1/p')"
device_name="$(printf '%s\n' "$device_line" | sed -e 's/^[[:space:]]*//' -e 's/ ([0-9A-F-]\{36\}).*//')"

if [ -z "$phone" ]; then
  echo "Available simulators on this Mac:" >&2
  printf '%s\n' "$devices" >&2
  stop "This Mac has no iPhone simulator" "Install an iOS simulator runtime from Apple: \`xcodebuild -downloadPlatform iOS\`"
fi

echo "Using simulator: $device_name ($runtime, $phone)"

probe="$TEMP/simulator-probe-$RUN.png"
cleanup() {
  rm -f "$probe"
  xcrun simctl shutdown "$phone" 2>/dev/null || true
}
trap cleanup EXIT

xcrun simctl boot "$phone" 2>/dev/null || true
xcrun simctl bootstatus "$phone" -b

xcrun simctl status_bar "$phone" override \
  --time "9:41" \
  --batteryState charged \
  --batteryLevel 100 \
  --wifiBars 3 \
  --cellularBars 4 2>/dev/null || true

echo "Installing $app_path and launching $app_id"
xcrun simctl install "$phone" "$app_path"
xcrun simctl launch "$phone" "$app_id"

mkdir -p "$OUT_DIR"
rendered=0
sleep 4
for attempt in 1 2 3 4 5 6 7 8 9 10; do
  xcrun simctl io "$phone" screenshot --type=png "$probe" >/dev/null 2>&1 || true
  if [ -s "$probe" ] && check_rendered_png "$probe"; then
    echo "First rendered WKWebView frame detected on check $attempt."
    rendered=1
    break
  fi
  echo "Waiting for WKWebView first frame (check $attempt/10)..."
  sleep 3
done

if [ "$rendered" = 1 ]; then
  sleep 2
else
  echo "Warning: screenshot still looked uniform after waiting."
fi

xcrun simctl io "$phone" screenshot --type=png "$OUT_DIR/simulator.png"

if [ ! -s "$OUT_DIR/simulator.png" ]; then
  stop "Simulator screenshot is empty" "xcrun simctl io screenshot did not write $OUT_DIR/simulator.png."
fi

ls -lh "$OUT_DIR/simulator.png"
sips -g pixelWidth -g pixelHeight "$OUT_DIR/simulator.png" 2>/dev/null || true

if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  printf '### Simulator screenshot\n\n- Device: %s (%s)\n- Bundle ID: `%s`\n- Artifact: `simulator-screenshot` (`%s/simulator.png`)\n' \
    "$device_name" "$runtime" "$app_id" "$OUT_DIR" >> "$GITHUB_STEP_SUMMARY"
fi
