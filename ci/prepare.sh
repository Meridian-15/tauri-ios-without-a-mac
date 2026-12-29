#!/bin/bash
# Installs Rust iOS targets, installs npm dependencies, and generates src-tauri/gen/apple if missing.
set -euo pipefail
# shellcheck source=ci/common.sh
. "$(dirname "$0")/common.sh"

for tool in node npm rustc cargo rustup; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    stop "Missing required tool: $tool" "Install $tool before running ci/prepare.sh."
  fi
done

echo "Node $(node -v), npm $(npm -v), $(rustc --version), $(cargo --version)"

host_arch="$(uname -m)"
if [ "$host_arch" = "x86_64" ]; then
  rust_targets=(aarch64-apple-ios x86_64-apple-ios)
else
  rust_targets=(aarch64-apple-ios aarch64-apple-ios-sim)
fi
echo "Ensuring Rust iOS targets: ${rust_targets[*]}"
rustup target add "${rust_targets[@]}"

if [ -f package-lock.json ]; then
  npm ci
else
  npm install --no-audit --no-fund
fi

# Keep a committed src-tauri/gen/apple if the project customized it; otherwise generate it in CI.
existing_xcodeproj="$(find "$TAURI_IOS_DIR" -maxdepth 1 -name '*.xcodeproj' -type d 2>/dev/null | head -1 || true)"
if [ -z "$existing_xcodeproj" ]; then
  echo "Generating Xcode project with tauri ios init"
  HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALL_CLEANUP=1 \
    npm run tauri -- ios init --ci --skip-targets-install
else
  echo "Using existing Xcode project: $existing_xcodeproj"
fi

detect_tauri_xcode

# Tauri skips pod install when no CocoaPods dependencies are declared.
if [ -f "$TAURI_IOS_DIR/Podfile" ] && grep -Eq '^[[:space:]]*pod[[:space:]]+' "$TAURI_IOS_DIR/Podfile"; then
  if [ ! -d "$TAURI_IOS_DIR/Pods" ]; then
    echo "Installing CocoaPods dependencies declared in $TAURI_IOS_DIR/Podfile"
    pod install --project-directory="$TAURI_IOS_DIR"
  fi
else
  echo "No CocoaPods dependencies declared; skipping pod install"
fi

# Warn clearly if UIApplicationSceneManifest is missing for Xcode 27 / iOS 27 SDK.
has_scene_manifest=0
for plist in "$TAURI_DIR/Info.ios.plist" "$TAURI_DIR/Info.plist"; do
  if [ -f "$plist" ] && grep -q 'UIApplicationSceneManifest' "$plist"; then
    has_scene_manifest=1
    break
  fi
done
if [ "$has_scene_manifest" = 0 ]; then
  echo "::warning::No UIApplicationSceneManifest found in $TAURI_DIR/Info.ios.plist. Apps built with Xcode 27 crash on launch on iOS 27 unless UIApplicationSceneManifest points to TaoSceneDelegate (tauri-apps/tauri#15719)."
fi
