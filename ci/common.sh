# shellcheck shell=bash disable=SC2034
# Shared helpers for the scripts in ci/. Works with the bash every Mac ships (3.2).

KEEP="${CI_KEEP:-${RUNNER_WORKSPACE:-$PWD/build}/tauri-ios}"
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

# Reads the iOS bundle ID from CI_BUNDLE_ID, src-tauri/tauri.conf.json, or project.pbxproj.
# Tauri replaces underscores with hyphens on iOS (see tauri-cli mobile::get_app).
bundle_id() {
  if [ -n "${CI_BUNDLE_ID:-}" ]; then printf '%s' "$CI_BUNDLE_ID"; return; fi
  if [ -f "$TAURI_DIR/tauri.conf.json" ]; then
    python3 - "$TAURI_DIR/tauri.conf.json" <<'PY'
import json, sys
cfg = json.load(open(sys.argv[1], encoding="utf-8"))
ident = cfg.get("identifier", "")
if ident:
    print(ident.replace("_", "-"), end="")
PY
    return
  fi
  local pbx
  pbx="$(find "$TAURI_IOS_DIR" -maxdepth 2 -name 'project.pbxproj' 2>/dev/null | head -1)"
  if [ -n "$pbx" ] && [ -f "$pbx" ]; then
    sed -n 's/.*PRODUCT_BUNDLE_IDENTIFIER = \([^;]*\);/\1/p' "$pbx" | tr -d '"' | head -1
  fi
}

# Finds the generated Xcode project under src-tauri/gen/apple and sets TAURI_XCODEPROJ and TAURI_PBXPROJ.
detect_tauri_xcode() {
  TAURI_XCODEPROJ="$(find "$TAURI_IOS_DIR" -maxdepth 1 -name '*.xcodeproj' -type d 2>/dev/null | head -1)"
  if [ -z "$TAURI_XCODEPROJ" ] || [ ! -f "$TAURI_XCODEPROJ/project.pbxproj" ]; then
    stop "No generated Tauri iOS Xcode project found in $TAURI_IOS_DIR" "Run ci/prepare.sh (or \`npm run tauri -- ios init --ci\`) before building."
  fi
  TAURI_PBXPROJ="$TAURI_XCODEPROJ/project.pbxproj"
}
