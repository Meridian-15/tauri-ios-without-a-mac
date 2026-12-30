#!/bin/bash
# Archives, signs, and exports ios-build/App.ipa and ios-build/dSYMs.zip. Run ci/sign-in.sh first.
# Applies manual signing strictly to the *_iOS application target in project.pbxproj so any
# Swift Package or CocoaPods targets are untouched.
set -euo pipefail
# shellcheck source=ci/common.sh
. "$(dirname "$0")/common.sh"
: "${SIGN_IDENTITY:?Run ci/sign-in.sh first}" "${SIGN_TEAM:?}" "${SIGN_PROFILE:?}" "${SIGN_BUNDLE_ID:?}" "${SIGN_METHOD:?}"

detect_tauri_xcode
pbxproj="$TAURI_PBXPROJ"

# Apple requires CFBundleVersion to be 1 to 3 dot-separated non-negative integers (never 4 parts like 0.1.0.42).
build_number="${CI_BUILD_NUMBER:-${GITHUB_RUN_NUMBER:-1}}"
if [[ ! "$build_number" =~ ^[0-9]+(\.[0-9]+){0,2}$ ]]; then
  stop "Invalid build number: $build_number" "CI_BUILD_NUMBER must be 1 to 3 dot-separated non-negative integers (for example 42 or 1.0.42)."
fi

work="$(mktemp -d "$TEMP/tauri-archive-$RUN.XXXXXX")"
cp "$pbxproj" "$work/project.pbxproj.bak"
restore() {
  if [ -f "$work/project.pbxproj.bak" ]; then
    cp "$work/project.pbxproj.bak" "$pbxproj"
  fi
  rm -rf "${work:?}"
}
trap restore EXIT

# Patch manual signing settings strictly onto the iOS application target's build configurations.
python3 - "$pbxproj" "$SIGN_IDENTITY" "$SIGN_TEAM" "$SIGN_PROFILE" "$SIGN_BUNDLE_ID" "$build_number" <<'PY'
import json, re, subprocess, sys

pbx_path, identity, team, profile, bundle_id, build_num = sys.argv[1:7]
proj = json.loads(subprocess.check_output(["plutil", "-convert", "json", "-o", "-", pbx_path]).decode())
objs = proj["objects"]

target = None
for obj in objs.values():
    if obj.get("isa") == "PBXNativeTarget" and str(obj.get("name", "")).endswith("_iOS"):
        target = obj
        break
if target is None:
    for obj in objs.values():
        if obj.get("isa") == "PBXNativeTarget" and obj.get("productType") == "com.apple.product-type.application":
            target = obj
            break
if target is None:
    sys.exit(f"Could not find iOS application target in {pbx_path}")

cfg_ids = objs[target["buildConfigurationList"]]["buildConfigurations"]
settings = {
    "CODE_SIGN_STYLE": "Manual",
    "CODE_SIGN_IDENTITY": f'"{identity}"',
    '"CODE_SIGN_IDENTITY[sdk=iphoneos*]"': f'"{identity}"',
    "DEVELOPMENT_TEAM": f'"{team}"',
    '"DEVELOPMENT_TEAM[sdk=iphoneos*]"': f'"{team}"',
    "PROVISIONING_PROFILE_SPECIFIER": f'"{profile}"',
    '"PROVISIONING_PROFILE_SPECIFIER[sdk=iphoneos*]"': f'"{profile}"',
    "PRODUCT_BUNDLE_IDENTIFIER": f'"{bundle_id}"',
    "CURRENT_PROJECT_VERSION": build_num,
}

text = open(pbx_path, "r", encoding="utf-8").read()
for cid in cfg_ids:
    pat = re.compile(rf'({re.escape(cid)}(?:\s*/\*[^*]*\*/)?\s*=\s*\{{.*?buildSettings\s*=\s*\{{)(.*?)(\n\s*\}};)', re.S)
    m = pat.search(text)
    if not m:
        sys.exit(f"Could not locate buildSettings block for configuration {cid}")
    body = m.group(2)
    for k, v in settings.items():
        line_pat = re.compile(rf'(^[ \t]*){re.escape(k)}\s*=\s*[^;]*;', re.M)
        if line_pat.search(body):
            body = line_pat.sub(lambda match, key=k, val=v: f"{match.group(1)}{key} = {val};", body, count=1)
        else:
            body += f"\n\t\t\t\t{k} = {v};"
    text = text[:m.start(2)] + body + text[m.end(2):]

open(pbx_path, "w", encoding="utf-8").write(text)
subprocess.check_call(["plutil", "-lint", pbx_path], stdout=subprocess.DEVNULL)
PY

if [ "${CI_PATCH_ONLY:-}" = 1 ]; then
  trap 'rm -rf "${work:?}"' EXIT
  exit 0
fi

mkdir -p "$OUT_DIR"

# Pass bundle.iOS.bundleVersion via --config instead of --build-number: Tauri's --build-number
# appends ".N" to version ("0.1.0" -> "0.1.0.N"), which App Store Connect rejects (ITMS-90060).
echo "Archiving signed Release Tauri iOS app (CFBundleVersion $build_number)"
APPLE_DEVELOPMENT_TEAM="$SIGN_TEAM" \
  run_tauri ios build --ci --target aarch64 --archive-only \
    --config "{\"bundle\":{\"iOS\":{\"bundleVersion\":\"$build_number\"}}}"

archive_path="$(find "$TAURI_IOS_DIR/build" -maxdepth 2 -name '*_iOS.xcarchive' -type d 2>/dev/null | head -1)"
if [ -z "$archive_path" ]; then
  archive_path="$(find "$TAURI_IOS_DIR/build" -maxdepth 2 -name '*.xcarchive' -type d 2>/dev/null | head -1)"
fi
if [ -z "$archive_path" ]; then
  stop "Archive step produced no .xcarchive" "Expected an .xcarchive under $TAURI_IOS_DIR/build."
fi

options="$work/export.plist"
plutil -create xml1 "$options"
plutil -insert method -string "$SIGN_METHOD" "$options"
plutil -insert teamID -string "$SIGN_TEAM" "$options"
plutil -insert signingStyle -string manual "$options"
plutil -insert signingCertificate -string "$SIGN_IDENTITY" "$options"
plutil -insert provisioningProfiles -dictionary "$options"
plutil -insert "provisioningProfiles.${SIGN_BUNDLE_ID//./\\.}" -string "$SIGN_PROFILE" "$options"

xcodebuild -exportArchive \
  -archivePath "$archive_path" \
  -exportPath "$work/out" \
  -exportOptionsPlist "$options"

ipa="$(find "$work/out" -maxdepth 1 -name '*.ipa' -type f | head -1)"
if [ -z "$ipa" ] || [ ! -s "$ipa" ]; then
  stop "Export produced no .ipa" "xcodebuild -exportArchive succeeded but wrote no .ipa to $work/out."
fi

mv -f "$ipa" "$OUT_DIR/App.ipa"
if [ -d "$archive_path/dSYMs" ]; then
  ditto -c -k --keepParent "$archive_path/dSYMs" "$OUT_DIR/dSYMs.zip"
fi

ls -lh "$OUT_DIR/App.ipa"
if [ -f "$OUT_DIR/dSYMs.zip" ]; then ls -lh "$OUT_DIR/dSYMs.zip"; fi
