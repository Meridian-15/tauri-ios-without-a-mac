#!/bin/bash
# Installs Rust iOS targets, installs frontend dependencies (npm/pnpm/yarn/bun), and generates src-tauri/gen/apple if missing.
set -euo pipefail
# shellcheck source=ci/common.sh
. "$(dirname "$0")/common.sh"

for tool in rustc cargo rustup; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    stop "Missing required tool: $tool" "Install $tool before running ci/prepare.sh."
  fi
done

if [ ! -f "$TAURI_DIR/Cargo.toml" ]; then
  stop "Missing $TAURI_DIR/Cargo.toml" "Set CI_TAURI_DIR if your Tauri crate lives outside src-tauri."
fi
if ! grep -Eq 'staticlib' "$TAURI_DIR/Cargo.toml"; then
  stop "Missing mobile [lib] crate-type in $TAURI_DIR/Cargo.toml" "Tauri iOS builds require a [lib] section with crate-type = [\"staticlib\", \"cdylib\", \"rlib\"] and #[cfg_attr(mobile, tauri::mobile_entry_point)]."
fi

pm="$(detect_pkg_manager)"
echo "Package manager: $pm, $(rustc --version), $(cargo --version)"

add_global_npm_bin_to_path() {
  local bin_dir
  bin_dir="$(npm prefix -g)/bin"
  case ":$PATH:" in *":$bin_dir:"*) ;; *) PATH="$bin_dir:$PATH"; export PATH ;; esac
  if [ -n "${GITHUB_PATH:-}" ]; then echo "$bin_dir" >> "$GITHUB_PATH"; fi
}

if [ "$pm" != cargo ]; then
  for tool in node npm; do
    if ! command -v "$tool" >/dev/null 2>&1; then
      stop "Missing required tool: $tool" "Install $tool before running ci/prepare.sh."
    fi
  done
  echo "Node $(node -v), npm $(npm -v)"
fi

host_arch="$(uname -m)"
if [ "$host_arch" = "x86_64" ]; then
  rust_targets=(aarch64-apple-ios x86_64-apple-ios)
else
  rust_targets=(aarch64-apple-ios aarch64-apple-ios-sim)
fi
echo "Ensuring Rust iOS targets: ${rust_targets[*]}"
rustup target add "${rust_targets[@]}"

case "$pm" in
  pnpm)
    if ! command -v pnpm >/dev/null 2>&1; then
      if command -v corepack >/dev/null 2>&1; then
        corepack enable pnpm 2>/dev/null || npm install -g pnpm
      else
        npm install -g pnpm
      fi
      add_global_npm_bin_to_path
    fi
    if [ -f pnpm-lock.yaml ]; then
      pnpm install --frozen-lockfile
    else
      pnpm install
    fi
    ;;
  yarn)
    if [ -f .yarnrc.yml ] && command -v corepack >/dev/null 2>&1; then
      corepack enable yarn 2>/dev/null || true
    fi
    if ! command -v yarn >/dev/null 2>&1; then
      npm install -g yarn
      add_global_npm_bin_to_path
    fi
    if [ -f yarn.lock ]; then
      case "$(yarn --version)" in
        1.*) yarn install --frozen-lockfile ;;
        *) yarn install --immutable ;;
      esac
    else
      yarn install
    fi
    ;;
  bun)
    if ! command -v bun >/dev/null 2>&1; then
      npm install -g bun
      add_global_npm_bin_to_path
    fi
    if [ -f bun.lock ] || [ -f bun.lockb ]; then
      bun install --frozen-lockfile
    else
      bun install
    fi
    ;;
  npm)
    if [ -f package-lock.json ]; then
      npm ci
    else
      npm install --no-audit --no-fund
    fi
    ;;
  cargo)
    echo "No package.json found; using cargo tauri directly."
    ;;
esac

# Keep a committed src-tauri/gen/apple if the project customized it; otherwise generate it in CI.
existing_xcodeproj="$(find "$TAURI_IOS_DIR" -maxdepth 1 -name '*.xcodeproj' -type d 2>/dev/null | head -1 || true)"
if [ -z "$existing_xcodeproj" ]; then
  echo "Generating Xcode project with tauri ios init"
  HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALL_CLEANUP=1 \
    run_tauri ios init --ci --skip-targets-install
else
  echo "Using existing Xcode project: $existing_xcodeproj"
  if grep -q 'shellScript = ".*/Users/' "$existing_xcodeproj/project.pbxproj" 2>/dev/null; then
    echo "::warning::Committed $existing_xcodeproj/project.pbxproj embeds a local /Users/ path in a build script phase. If Xcode fails to invoke Tauri on CI, replace that path with a portable CLI command or delete $TAURI_IOS_DIR so CI regenerates it."
  fi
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
