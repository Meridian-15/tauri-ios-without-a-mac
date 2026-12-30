# shellcheck shell=bash disable=SC2034
# Shared helpers for the scripts in ci/. Works with the bash every Mac ships (3.2).

OUT_DIR="${CI_OUT_DIR:-ios-build}"
KEEP="${CI_KEEP:-${RUNNER_WORKSPACE:-$PWD/$OUT_DIR}/tauri-ios}"
TEMP="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"
TEMP="${TEMP%/}"
# Unique per run, attempt, and job so parallel runners on one Mac never collide.
RUN="${GITHUB_RUN_ID:-local}-${GITHUB_RUN_ATTEMPT:-1}-${GITHUB_JOB:-job}"
KEYCHAIN="$TEMP/ios-build-$RUN.keychain-db"
PROFILES="${CI_PROFILES:-$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles}"
TAURI_DIR="${CI_TAURI_DIR:-src-tauri}"
TAURI_IOS_DIR="${CI_TAURI_IOS_DIR:-$TAURI_DIR/gen/apple}"

stop() {
  local title="$1" text="$2"
  echo "::error title=$title::${text%%$'\n'*}"
  printf '\n%s\n\n%s\n' "$title" "$text" >&2
  if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then printf '### %s\n\n%s\n' "$title" "$text" >> "$GITHUB_STEP_SUMMARY"; fi
  exit 1
}

tell() { if [ -n "${GITHUB_ENV:-}" ]; then echo "$1=$2" >> "$GITHUB_ENV"; else echo "$1=$2"; fi; }

listed_keychains() { security list-keychains -d user | sed -e 's/^[[:space:]]*"//' -e 's/"[[:space:]]*$//'; }

LIST_LOCK="${TMPDIR:-/tmp}/ios-build-list.lock"
LIST_LOCKED=0
lock_list() {
  local tries=0
  until mkdir "$LIST_LOCK" 2>/dev/null || [ "$tries" -ge 100 ]; do
    tries=$((tries + 1))
    sleep 0.1
  done
  if [ "$tries" -lt 100 ]; then
    LIST_LOCKED=1
  fi
}
unlock_list() {
  if [ "${LIST_LOCKED:-0}" = 1 ]; then
    rmdir "$LIST_LOCK" 2>/dev/null || true
    LIST_LOCKED=0
  fi
}

# Detects the project's JS package manager (pnpm, yarn, bun, npm) or cargo for pure-Rust apps.
detect_pkg_manager() {
  if [ -n "${CI_PKG_MANAGER:-}" ]; then printf '%s' "$CI_PKG_MANAGER"; return; fi
  if [ -f pnpm-lock.yaml ]; then printf 'pnpm'; return; fi
  if [ -f yarn.lock ]; then printf 'yarn'; return; fi
  if [ -f bun.lock ] || [ -f bun.lockb ]; then printf 'bun'; return; fi
  if [ -f package.json ]; then
    local pm
    pm="$(python3 - package.json <<'PY' 2>/dev/null || true
import json, sys
pkg = json.load(open(sys.argv[1], encoding="utf-8"))
pm = str(pkg.get("packageManager", ""))
for name in ("pnpm", "yarn", "bun", "npm"):
    if pm.startswith(name + "@") or pm == name:
        print(name, end="")
        break
PY
)"
    if [ -n "$pm" ]; then printf '%s' "$pm"; return; fi
    printf 'npm'
    return
  fi
  printf 'cargo'
}

# Invokes the Tauri CLI using the project's package manager or cargo-tauri.
run_tauri() {
  local pm
  pm="$(detect_pkg_manager)"
  case "$pm" in
    pnpm) pnpm tauri "$@" ;;
    yarn) yarn tauri "$@" ;;
    bun) bun run tauri "$@" ;;
    npm)
      local has_script
      has_script="$(python3 - package.json <<'PY' 2>/dev/null || true
import json, sys
pkg = json.load(open(sys.argv[1], encoding="utf-8"))
if isinstance(pkg.get("scripts"), dict) and "tauri" in pkg["scripts"]:
    print("yes", end="")
PY
)"
      if [ "$has_script" = yes ]; then
        npm run tauri -- "$@"
      elif [ -x node_modules/.bin/tauri ]; then
        npx --no-install tauri "$@"
      elif command -v cargo-tauri >/dev/null 2>&1; then
        cargo tauri "$@"
      else
        stop "Tauri CLI not found" "Add @tauri-apps/cli to package.json (or install cargo-tauri) before running iOS builds."
      fi
      ;;
    cargo)
      if command -v cargo-tauri >/dev/null 2>&1; then
        cargo tauri "$@"
      else
        stop "cargo-tauri not found" "Install tauri-cli (\`cargo install tauri-cli --version ^2.13\`) or add package.json with @tauri-apps/cli."
      fi
      ;;
    *)
      stop "Unsupported package manager: $pm" "Set CI_PKG_MANAGER to npm, pnpm, yarn, bun, or cargo."
      ;;
  esac
}

# Reads the iOS bundle ID from CI_BUNDLE_ID, tauri.ios.conf.json, tauri.conf.json, Tauri.toml, or project.pbxproj.
# Tauri replaces underscores with hyphens on iOS (see tauri-cli mobile::get_app).
bundle_id() {
  if [ -n "${CI_BUNDLE_ID:-}" ]; then printf '%s' "$CI_BUNDLE_ID"; return; fi
  local ident=''
  for cfg in "$TAURI_DIR/tauri.ios.conf.json" "$TAURI_DIR/tauri.conf.json"; do
    if [ -f "$cfg" ]; then
      ident="$(python3 - "$cfg" <<'PY' 2>/dev/null || true
import json, sys
cfg = json.load(open(sys.argv[1], encoding="utf-8"))
ident = cfg.get("identifier", "")
if isinstance(ident, str) and ident:
    print(ident.replace("_", "-"), end="")
PY
)"
      if [ -n "$ident" ]; then printf '%s' "$ident"; return; fi
    fi
  done
  if [ -f "$TAURI_DIR/Tauri.toml" ]; then
    ident="$(python3 - "$TAURI_DIR/Tauri.toml" <<'PY' 2>/dev/null || true
import re, sys
text = open(sys.argv[1], encoding="utf-8").read()
try:
    import tomllib
    ident = tomllib.loads(text).get("identifier", "")
except Exception:
    m = re.search(r"^\s*identifier\s*=\s*\"([^\"]+)\"", text, re.M)
    ident = m.group(1) if m else ""
if isinstance(ident, str) and ident:
    print(ident.replace("_", "-"), end="")
PY
)"
    if [ -n "$ident" ]; then printf '%s' "$ident"; return; fi
  fi
  local pbx
  pbx="$(find "$TAURI_IOS_DIR" -maxdepth 2 -name 'project.pbxproj' 2>/dev/null | head -1)"
  if [ -n "$pbx" ] && [ -f "$pbx" ]; then
    python3 - "$pbx" <<'PY' 2>/dev/null || true
import json, subprocess, sys
proj = json.loads(subprocess.check_output(["plutil", "-convert", "json", "-o", "-", sys.argv[1]]).decode())
objs = proj.get("objects", {})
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
if target:
    cids = objs.get(target.get("buildConfigurationList", ""), {}).get("buildConfigurations", [])
    ordered = sorted(cids, key=lambda c: 0 if str(objs.get(c, {}).get("name", "")).lower() == "release" else 1)
    for cid in ordered:
        bid = objs.get(cid, {}).get("buildSettings", {}).get("PRODUCT_BUNDLE_IDENTIFIER", "")
        if isinstance(bid, str) and bid and "$(" not in bid:
            print(bid, end="")
            break
PY
  fi
}

# Finds the generated Xcode project under src-tauri/gen/apple and sets TAURI_XCODEPROJ and TAURI_PBXPROJ.
detect_tauri_xcode() {
  TAURI_XCODEPROJ="$(find "$TAURI_IOS_DIR" -maxdepth 1 -name '*.xcodeproj' -type d 2>/dev/null | head -1)"
  if [ -z "$TAURI_XCODEPROJ" ] || [ ! -f "$TAURI_XCODEPROJ/project.pbxproj" ]; then
    stop "No generated Tauri iOS Xcode project found in $TAURI_IOS_DIR" "Run ci/prepare.sh (or \`tauri ios init --ci\`) before building."
  fi
  TAURI_PBXPROJ="$TAURI_XCODEPROJ/project.pbxproj"
}
