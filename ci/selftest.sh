#!/bin/bash
# Offline self-test for the scripts in ci/. Needs no Apple account, no Xcode, and no Cargo/npm build.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."

box="$(mktemp -d "${TMPDIR:-/tmp}/tauri-ios-selftest.XXXXXX")"
trap 'rm -rf "${box:?}"' EXIT
before="$(security list-keychains -d user)"

ok() { printf 'ok   %s\n' "$1"; }
no() { printf 'FAIL %s\n' "$1" >&2; if [ -n "${2:-}" ]; then cat "$2" >&2; fi; touch "$box/failed"; }

cert() {
  local name="$1"
  printf '[req]\ndistinguished_name=d\nx509_extensions=x\nprompt=no\n[d]\nCN=Apple Distribution: %s (TESTTEAM12)\n[x]\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=critical,codeSigning\nbasicConstraints=CA:false\n' "$name" > "$box/$name.cnf"
  /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 30 -config "$box/$name.cnf" \
    -keyout "$box/$name.key" -out "$box/$name.pem" 2>/dev/null
  /usr/bin/openssl x509 -in "$box/$name.pem" -outform der -out "$box/$name.der"
  /usr/bin/openssl pkcs12 -export -inkey "$box/$name.key" -in "$box/$name.pem" -passout pass:right -out "$box/$name.p12"
}
cert ours
cert stranger
/usr/bin/openssl pkcs12 -export -nokeys -in "$box/ours.pem" -passout pass:right -out "$box/nokey.p12"

profile() {
  local name="$1" uuid="$2" when="$3" app="$4" who="$5" managed="${6:-}" plist="$box/$1.plist"
  plutil -create xml1 "$plist"
  plutil -insert UUID -string "$uuid" "$plist"
  plutil -insert Name -string "Test $name" "$plist"
  plutil -insert TeamIdentifier -array "$plist"
  plutil -insert TeamIdentifier.0 -string TESTTEAM12 "$plist"
  plutil -insert ExpirationDate -date "$when" "$plist"
  plutil -insert Entitlements -dictionary "$plist"
  plutil -insert Entitlements.application-identifier -string "TESTTEAM12.$app" "$plist"
  plutil -insert DeveloperCertificates -array "$plist"
  plutil -insert DeveloperCertificates.0 -data "$(base64 < "$box/$who.der")" "$plist"
  if [ -n "$managed" ]; then plutil -insert IsXcodeManaged -bool true "$plist"; fi
  /usr/bin/openssl smime -sign -nodetach -in "$plist" -out "$box/$name.mobileprovision" -outform der \
    -signer "$box/ours.pem" -inkey "$box/ours.key" 2>/dev/null
}
profile good 11111111-1111-1111-1111-111111111111 2099-01-01T00:00:00Z com.example.tauriios ours
profile old 22222222-2222-2222-2222-222222222222 2020-01-01T00:00:00Z com.example.tauriios ours
profile elsewhere 33333333-3333-3333-3333-333333333333 2099-01-01T00:00:00Z com.example.other ours
profile managed 44444444-4444-4444-4444-444444444444 2099-01-01T00:00:00Z com.example.tauriios ours yes
profile stranger 55555555-5555-5555-5555-555555555555 2099-01-01T00:00:00Z com.example.tauriios stranger

run() {
  local name="$1"; shift
  mkdir -p "$box/$name/profiles" "$box/$name/temp" "$box/$name/keep"
  GITHUB_RUN_ID="test-$name" GITHUB_RUN_ATTEMPT=1 GITHUB_JOB="signjob" GITHUB_ENV="$box/$name/env" GITHUB_STEP_SUMMARY="$box/$name/summary" \
    RUNNER_TEMP="$box/$name/temp" CI_PROFILES="$box/$name/profiles" CI_KEEP="$box/$name/keep" \
    "$@" >"$box/$name/log" 2>&1
}

refuses() {
  local label="$1" name="$2" cert_file="$3" pass="$4" prof_file="$5" expect="$6"
  if CERTIFICATE_P12="${cert_file:+$(base64 < "$box/$cert_file")}" CERTIFICATE_PASSWORD="$pass" \
    PROVISIONING_PROFILE="${prof_file:+$(base64 < "$box/$prof_file")}" run "$name" ci/sign-in.sh; then
    no "$label (it didn't stop)" "$box/$name/log"
  elif grep -q "$expect" "$box/$name/log"; then ok "$label"
  else no "$label (expected: $expect)" "$box/$name/log"; fi
  run "$name" ci/clean.sh after >/dev/null 2>&1 || true
}

works() {
  local at="$box/works" said wrapped_p12 wrapped_prof
  mkdir -p "$at/profiles" "$at/temp" "$at/keep"
  printf 'keep me\n' > "$at/profiles/existing.mobileprovision"
  # Wrap base64 at 64 chars (like GNU base64 on Windows Git Bash / Linux) to test whitespace stripping.
  wrapped_p12="$(base64 < "$box/ours.p12" | fold -w 64)"
  wrapped_prof="$(base64 < "$box/good.mobileprovision" | fold -w 64)"
  if ! CERTIFICATE_P12="$wrapped_p12" CERTIFICATE_PASSWORD=right \
    PROVISIONING_PROFILE="$wrapped_prof" run works ci/sign-in.sh; then
    no "a good certificate and profile: sign-in failed" "$at/log"
    run works ci/clean.sh after >/dev/null 2>&1 || true
    return
  fi
  local id keychain="$at/temp/ios-build-test-works-1-signjob.keychain-db"
  id="$(sed -n 's/^SIGN_IDENTITY=//p' "$at/env")"
  if [ -z "$(find "$at/temp" \( -name '*.p12' -o -name '*.mobileprovision' -o -name '*.plist' \))" ]; then
    ok "sign-in.sh deletes decoded secret files immediately on exit"
  else
    no "sign-in.sh left decoded temp files behind"
  fi
  cp /bin/echo "$at/bin"
  if [ -e "$at/profiles/11111111-1111-1111-1111-111111111111.mobileprovision" ] \
    && codesign --force --sign "$id" --keychain "$keychain" "$at/bin" 2>>"$at/log" \
    && codesign --verify "$at/bin" 2>>"$at/log"; then
    ok "wrapped base64 certificate and profile sign a binary with GITHUB_JOB in keychain name"
  else
    no "wrapped base64 certificate and profile sign a binary" "$at/log"
  fi
  said="$(security show-keychain-info "$keychain" 2>&1)"
  if [[ "$said" == *timeout=21600s* ]]; then
    ok "the keychain stays open for six hours"
  else
    no "the keychain stays open for six hours ($said)"
  fi
  run works ci/clean.sh after || true
  if [ ! -e "$keychain" ] && [ ! -e "$at/profiles/11111111-1111-1111-1111-111111111111.mobileprovision" ] \
    && [ -e "$at/profiles/existing.mobileprovision" ]; then
    ok "clean.sh removes ours and leaves everything else"
  else
    no "clean.sh removes ours and leaves everything else" "$at/log"
  fi
}

xcodes() {
  local at="$box/xcodes"
  for one in '27.1 Xcode_27.1.app' '27.2 Xcode_27.2.app' '27.3 Xcode_27.3_Release_Candidate.app'; do
    local name="$at/apps/${one#* }"
    mkdir -p "$name/Contents/Developer"
    plutil -create xml1 "$name/Contents/version.plist"
    plutil -insert CFBundleShortVersionString -string "${one%% *}" "$name/Contents/version.plist"
  done
  ln -s "$at/apps/Xcode_27.3_Release_Candidate.app" "$at/apps/Xcode_27.3.app"
  if CI_APPLICATIONS="$at/apps" run xcodes ci/xcode.sh 27 && grep -q 'Xcode_27.2.app/Contents/Developer' "$at/env"; then ok "it takes the newest finished Xcode 27"; else no "it takes the newest finished Xcode 27" "$at/log"; fi
  if CI_APPLICATIONS="$at/apps" run xcodes ci/xcode.sh 28; then no "no Xcode 28: it says so"; elif grep -q "There's no Xcode 28 on this Mac" "$at/log"; then ok "no Xcode 28: it says so"; else no "no Xcode 28: it says so" "$at/log"; fi
}

upload() {
  if CERTIFICATE_P12=a CERTIFICATE_PASSWORD=b PROVISIONING_PROFILE=c run upload ci/secrets.sh upload; then no 'nothing for TestFlight: it names all three' "$box/upload/log"
  elif grep -q 'missing: APP_STORE_KEY, APP_STORE_KEY_ID, APP_STORE_ISSUER_ID$' "$box/upload/log" && run upload env CERTIFICATE_P12=a CERTIFICATE_PASSWORD=b PROVISIONING_PROFILE=c ci/secrets.sh; then ok 'nothing for TestFlight: it names all three'
  else no 'nothing for TestFlight: it names all three' "$box/upload/log"; fi

  local at="$box/upload_check"
  mkdir -p "$at/work/ios-build" "$at/bin"
  printf 'fake ipa\n' > "$at/work/ios-build/App.ipa"
  local repo_ci="$PWD/ci"
  # 1. Refuse base64-encoded .p8 key in plain words.
  if (cd "$at/work" && APP_STORE_KEY="$(printf 'not-pem' | base64)" APP_STORE_KEY_ID="ABC1234567" APP_STORE_ISSUER_ID="00000000-0000-0000-0000-000000000000" run upload_b64 "$repo_ci/upload.sh"); then
    no "upload.sh refuses base64 .p8 key (it didn't stop)" "$box/upload_b64/log"
  elif grep -q "isn't a raw .p8 private key" "$box/upload_b64/log"; then
    ok "upload.sh refuses a base64 .p8 key in plain words"
  else
    no "upload.sh base64 refusal message unexpected" "$box/upload_b64/log"
  fi
  # 2. Strip CRLF from .p8 and trim whitespace from key/issuer IDs before calling xcrun.
  cat > "$at/bin/xcrun" <<'MOCK'
#!/bin/bash
printf 'ARGS=%s\n' "$*" > "$MOCK_OUT"
keyfile="$API_PRIVATE_KEYS_DIR/AuthKey_ABC1234567.p8"
if [ ! -f "$keyfile" ]; then exit 2; fi
if LC_ALL=C grep -q $'\r' "$keyfile"; then exit 3; fi
MOCK
  chmod +x "$at/bin/xcrun"
  local crlf_key
  crlf_key="$(printf -- '-----BEGIN PRIVATE KEY-----\r\nTESTDATA\r\n-----END PRIVATE KEY-----\r\n')"
  if (cd "$at/work" && PATH="$at/bin:$PATH" MOCK_OUT="$at/xcrun.out" APP_STORE_KEY="$crlf_key" APP_STORE_KEY_ID="  ABC1234567  " APP_STORE_ISSUER_ID="  11111111-2222-3333-4444-555555555555  " run upload_crlf "$repo_ci/upload.sh") \
    && grep -q -- '--upload-package ios-build/App.ipa --api-key ABC1234567 --api-issuer 11111111-2222-3333-4444-555555555555' "$at/xcrun.out"; then
    ok "upload.sh uploads ios-build/App.ipa, strips CRLF from .p8, and trims IDs"
  else
    no "upload.sh CRLF/trim handling failed" "$box/upload_crlf/log"
  fi
}

pbxpatch() {
  local at="$box/pbxpatch"
  local repo_ci="$PWD/ci"
  mkdir -p "$at/src-tauri/gen/apple/tauri-ios.xcodeproj"
  cat > "$at/src-tauri/gen/apple/tauri-ios.xcodeproj/project.pbxproj" <<'PBX'
// !$*UTF8*$!
{
	archiveVersion = 1;
	classes = {
	};
	objectVersion = 54;
	objects = {
		504EC3031FED79650016851F /* tauri-ios_iOS */ = {
			isa = PBXNativeTarget;
			buildConfigurationList = 504EC3181FED79650016851F /* Build configuration list for PBXNativeTarget "tauri-ios_iOS" */;
			name = "tauri-ios_iOS";
			productName = "tauri-ios_iOS";
			productType = "com.apple.product-type.application";
		};
		504EC3151FED79650016851F /* release */ = {
			isa = XCBuildConfiguration;
			buildSettings = {
				CODE_SIGN_IDENTITY = "iPhone Developer";
				IPHONEOS_DEPLOYMENT_TARGET = 15.0;
			};
			name = release;
		};
		504EC3171FED79650016851F = {
			isa = XCBuildConfiguration;
			buildSettings = {
				CODE_SIGN_STYLE = Automatic;
				CURRENT_PROJECT_VERSION = 1;
				IPHONEOS_DEPLOYMENT_TARGET = 15.0;
				PRODUCT_BUNDLE_IDENTIFIER = com.example.tauriios;
			};
			name = release;
		};
		504EC3181FED79650016851F /* Build configuration list for PBXNativeTarget "tauri-ios_iOS" */ = {
			isa = XCConfigurationList;
			buildConfigurations = (
				504EC3171FED79650016851F /* release */,
			);
			defaultConfigurationName = release;
		};
	};
	rootObject = 504EC2FC1FED79650016851F /* Project object */;
}
PBX
  # 1. Reject 4-part CFBundleVersion (App Store Connect ITMS-90060).
  if CI_TAURI_IOS_DIR="$at/src-tauri/gen/apple" CI_PATCH_ONLY=1 CI_BUILD_NUMBER=0.1.0.42 SIGN_IDENTITY=AABBCCDD SIGN_TEAM=TEAM123456 SIGN_PROFILE=UUID-1234 SIGN_BUNDLE_ID=com.example.my-app SIGN_METHOD=app-store-connect run pbx_badver "$repo_ci/archive.sh"; then
    no "archive.sh refuses 4-part build numbers (it didn't stop)" "$box/pbx_badver/log"
  elif grep -q 'Invalid build number: 0.1.0.42' "$box/pbx_badver/log"; then
    ok "archive.sh refuses 4-part build numbers rejected by App Store Connect"
  else
    no "archive.sh invalid build number message unexpected" "$box/pbx_badver/log"
  fi

  # 2. Target-only pbxproj patch with hyphenated bundle ID and commentless config block.
  if CI_TAURI_IOS_DIR="$at/src-tauri/gen/apple" CI_PATCH_ONLY=1 CI_BUILD_NUMBER=99 SIGN_IDENTITY=AABBCCDD SIGN_TEAM=TEAM123456 SIGN_PROFILE=UUID-1234 SIGN_BUNDLE_ID=com.example.my-app SIGN_METHOD=app-store-connect GITHUB_RUN_NUMBER=42 run pbxpatch "$repo_ci/archive.sh"; then
    local pbx="$at/src-tauri/gen/apple/tauri-ios.xcodeproj/project.pbxproj"
    if plutil -lint "$pbx" >/dev/null \
      && grep -q 'PROVISIONING_PROFILE_SPECIFIER = "UUID-1234";' "$pbx" \
      && grep -q 'PRODUCT_BUNDLE_IDENTIFIER = "com.example.my-app";' "$pbx" \
      && grep -q 'CODE_SIGN_STYLE = Manual;' "$pbx" \
      && grep -q 'CURRENT_PROJECT_VERSION = 99;' "$pbx" \
      && grep -q 'CODE_SIGN_IDENTITY = "iPhone Developer";' "$pbx"; then
      ok "archive.sh patches only the _iOS target, quotes bundle ID, and honors CI_BUILD_NUMBER"
    else
      no "archive.sh pbxproj output unexpected" "$pbx"
    fi
  else
    no "archive.sh pbxproj patcher failed" "$at/log"
  fi

  # 3. Full mocked archive + exportArchive: verifies --config bundleVersion (never --build-number),
  #    spaced .ipa filename, dSYMs.zip, export.plist, and clean project.pbxproj restoration on EXIT.
  local mock="$box/archive_full"
  mkdir -p "$mock/work/src-tauri/gen/apple/tauri-ios.xcodeproj" "$mock/bin"
  cp "$at/src-tauri/gen/apple/tauri-ios.xcodeproj/project.pbxproj" "$mock/work/src-tauri/gen/apple/tauri-ios.xcodeproj/project.pbxproj"
  cp "$mock/work/src-tauri/gen/apple/tauri-ios.xcodeproj/project.pbxproj" "$mock/orig.pbxproj"
  printf '{"scripts":{"tauri":"tauri"}}\n' > "$mock/work/package.json"
  cat > "$mock/bin/npm" <<'MOCK'
#!/bin/bash
printf '%s\n' "$*" > "$MOCK_TAURI_ARGS"
mkdir -p "$MOCK_IOS_DIR/build/tauri-ios_iOS.xcarchive/dSYMs"
printf 'sym\n' > "$MOCK_IOS_DIR/build/tauri-ios_iOS.xcarchive/dSYMs/App.dSYM"
MOCK
  cat > "$mock/bin/xcodebuild" <<'MOCK'
#!/bin/bash
export_path=""
plist_path=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    -exportPath) export_path="$2"; shift 2 ;;
    -exportOptionsPlist) plist_path="$2"; shift 2 ;;
    *) shift ;;
  esac
done
cp "$plist_path" "$MOCK_EXPORT_PLIST"
mkdir -p "$export_path"
printf 'signed ipa bytes\n' > "$export_path/My Cool App.ipa"
MOCK
  chmod +x "$mock/bin/npm" "$mock/bin/xcodebuild"
  if (cd "$mock/work" && PATH="$mock/bin:$PATH" MOCK_TAURI_ARGS="$mock/tauri.args" MOCK_IOS_DIR="$mock/work/src-tauri/gen/apple" MOCK_EXPORT_PLIST="$mock/export.plist" \
    CI_BUILD_NUMBER=77 SIGN_IDENTITY=AABBCCDD SIGN_TEAM=TEAM123456 SIGN_PROFILE=UUID-1234 SIGN_BUNDLE_ID=com.example.my-app SIGN_METHOD=app-store-connect \
    run archive_full "$repo_ci/archive.sh") \
    && grep -q -- '--config {"bundle":{"iOS":{"bundleVersion":"77"}}}' "$mock/tauri.args" \
    && ! grep -q -- '--build-number' "$mock/tauri.args" \
    && [ "$(plutil -extract 'provisioningProfiles.com\.example\.my-app' raw "$mock/export.plist")" = "UUID-1234" ] \
    && [ -s "$mock/work/ios-build/App.ipa" ] \
    && [ -s "$mock/work/ios-build/dSYMs.zip" ] \
    && cmp -s "$mock/orig.pbxproj" "$mock/work/src-tauri/gen/apple/tauri-ios.xcodeproj/project.pbxproj"; then
    ok "archive.sh sets bundleVersion via --config, handles spaced .ipa, zips dSYMs, and restores pbxproj"
  else
    no "archive.sh full mocked flow failed" "$box/archive_full/log"
  fi
}

bundleid_check() {
  local got norm_dir="$box/norm"
  got="$(. ci/common.sh && bundle_id)"
  if [ "$got" = "com.example.tauriios" ]; then
    ok "bundle_id reads src-tauri/tauri.conf.json"
  else
    no "bundle_id expected com.example.tauriios, got '$got'"
  fi
  mkdir -p "$norm_dir/ios_override" "$norm_dir/toml_only" "$norm_dir/pbx_ext/gen/apple/app.xcodeproj"
  printf '{"identifier":"com.example.my_app"}\n' > "$norm_dir/tauri.conf.json"
  got="$(CI_TAURI_DIR="$norm_dir" . ci/common.sh && bundle_id)"
  if [ "$got" = "com.example.my-app" ]; then
    ok "bundle_id normalizes underscores to hyphens like tauri-cli"
  else
    no "bundle_id underscore normalization expected com.example.my-app, got '$got'"
  fi
  printf '{"identifier":"com.example.base"}\n' > "$norm_dir/ios_override/tauri.conf.json"
  printf '{"identifier":"com.example.ios_app"}\n' > "$norm_dir/ios_override/tauri.ios.conf.json"
  got="$(CI_TAURI_DIR="$norm_dir/ios_override" . ci/common.sh && bundle_id)"
  if [ "$got" = "com.example.ios-app" ]; then
    ok "bundle_id prefers tauri.ios.conf.json over tauri.conf.json"
  else
    no "bundle_id tauri.ios.conf.json override expected com.example.ios-app, got '$got'"
  fi
  printf 'identifier = "com.example.toml_app"\n' > "$norm_dir/toml_only/Tauri.toml"
  got="$(CI_TAURI_DIR="$norm_dir/toml_only" . ci/common.sh && bundle_id)"
  if [ "$got" = "com.example.toml-app" ]; then
    ok "bundle_id reads Tauri.toml when JSON config is absent"
  else
    no "bundle_id Tauri.toml expected com.example.toml-app, got '$got'"
  fi
  cat > "$norm_dir/pbx_ext/gen/apple/app.xcodeproj/project.pbxproj" <<'PBX'
// !$*UTF8*$!
{
	archiveVersion = 1;
	objectVersion = 54;
	objects = {
		000000000000000000000001 /* WidgetExtension */ = {
			isa = PBXNativeTarget;
			buildConfigurationList = 000000000000000000000002;
			name = WidgetExtension;
			productType = "com.apple.product-type.app-extension";
		};
		000000000000000000000002 = {
			isa = XCConfigurationList;
			buildConfigurations = ( 000000000000000000000003 );
		};
		000000000000000000000003 = {
			isa = XCBuildConfiguration;
			buildSettings = { PRODUCT_BUNDLE_IDENTIFIER = "com.example.main.widget"; };
			name = release;
		};
		FFFFFFFFFFFFFFFFFFFFFF01 /* app_iOS */ = {
			isa = PBXNativeTarget;
			buildConfigurationList = FFFFFFFFFFFFFFFFFFFFFF02;
			name = "app_iOS";
			productType = "com.apple.product-type.application";
		};
		FFFFFFFFFFFFFFFFFFFFFF02 = {
			isa = XCConfigurationList;
			buildConfigurations = ( FFFFFFFFFFFFFFFFFFFFFF03 );
		};
		FFFFFFFFFFFFFFFFFFFFFF03 = {
			isa = XCBuildConfiguration;
			buildSettings = { PRODUCT_BUNDLE_IDENTIFIER = "com.example.main"; };
			name = release;
		};
	};
}
PBX
  got="$(CI_TAURI_DIR="$norm_dir/pbx_ext" CI_TAURI_IOS_DIR="$norm_dir/pbx_ext/gen/apple" . ci/common.sh && bundle_id)"
  if [ "$got" = "com.example.main" ]; then
    ok "bundle_id pbxproj fallback picks _iOS target over app extensions"
  else
    no "bundle_id pbxproj fallback expected com.example.main, got '$got'"
  fi
}

pkgmanager_check() {
  local at="$box/pm" repo_ci="$PWD/ci"
  mkdir -p "$at/pnpm" "$at/yarn" "$at/bun" "$at/npm" "$at/npm_pm_field" "$at/cargo" "$at/npx_fallback/node_modules/.bin" "$at/bin"
  touch "$at/pnpm/pnpm-lock.yaml" "$at/yarn/yarn.lock" "$at/bun/bun.lock"
  printf '{"name":"a"}\n' > "$at/npm/package.json"
  printf '{"name":"a","packageManager":"pnpm@10.0.0"}\n' > "$at/npm_pm_field/package.json"
  printf '{"name":"a"}\n' > "$at/npx_fallback/package.json"
  printf '#!/bin/bash\nexit 0\n' > "$at/npx_fallback/node_modules/.bin/tauri"
  chmod +x "$at/npx_fallback/node_modules/.bin/tauri"

  local r_pnpm r_yarn r_bun r_npm r_field r_cargo
  r_pnpm="$(cd "$at/pnpm" && . "$repo_ci/common.sh" && detect_pkg_manager)"
  r_yarn="$(cd "$at/yarn" && . "$repo_ci/common.sh" && detect_pkg_manager)"
  r_bun="$(cd "$at/bun" && . "$repo_ci/common.sh" && detect_pkg_manager)"
  r_npm="$(cd "$at/npm" && . "$repo_ci/common.sh" && detect_pkg_manager)"
  r_field="$(cd "$at/npm_pm_field" && . "$repo_ci/common.sh" && detect_pkg_manager)"
  r_cargo="$(cd "$at/cargo" && . "$repo_ci/common.sh" && detect_pkg_manager)"
  if [ "$r_pnpm" = pnpm ] && [ "$r_yarn" = yarn ] && [ "$r_bun" = bun ] && [ "$r_npm" = npm ] && [ "$r_field" = pnpm ] && [ "$r_cargo" = cargo ]; then
    ok "detect_pkg_manager recognizes pnpm, yarn, bun, npm, packageManager field, and cargo"
  else
    no "detect_pkg_manager got pnpm=$r_pnpm yarn=$r_yarn bun=$r_bun npm=$r_npm field=$r_field cargo=$r_cargo"
  fi

  cat > "$at/bin/npx" <<'MOCK'
#!/bin/bash
printf 'NPX:%s\n' "$*"
MOCK
  chmod +x "$at/bin/npx"
  local npx_out
  npx_out="$(cd "$at/npx_fallback" && export PATH="$at/bin:$PATH" && . "$repo_ci/common.sh" && run_tauri ios build --ci)"
  if [ "$npx_out" = "NPX:--no-install tauri ios build --ci" ]; then
    ok "run_tauri falls back to npx --no-install tauri when package.json omits a tauri script"
  else
    no "run_tauri npx fallback unexpected: $npx_out"
  fi

  # prepare.sh fails fast when src-tauri/Cargo.toml is missing mobile [lib] staticlib.
  local nolib="$box/nolib"
  mkdir -p "$nolib/src-tauri" "$nolib/bin"
  printf '[package]\nname = "desktop-only"\n' > "$nolib/src-tauri/Cargo.toml"
  for t in rustc cargo rustup; do
    printf '#!/bin/bash\necho "%s 1.0"\n' "$t" > "$nolib/bin/$t"
    chmod +x "$nolib/bin/$t"
  done
  if (cd "$nolib" && PATH="$nolib/bin:$PATH" run prep_nolib "$repo_ci/prepare.sh"); then
    no "prepare.sh rejects Cargo.toml without staticlib (it didn't stop)" "$box/prep_nolib/log"
  elif grep -q 'Missing mobile \[lib\] crate-type' "$box/prep_nolib/log"; then
    ok "prepare.sh catches desktop-only Cargo.toml missing [lib] staticlib up front"
  else
    no "prepare.sh missing staticlib message unexpected" "$box/prep_nolib/log"
  fi
}

plist_check() {
  local plist="src-tauri/Info.ios.plist"
  if plutil -lint "$plist" >/dev/null \
    && [ "$(plutil -extract UIApplicationSceneManifest.UIApplicationSupportsMultipleScenes raw "$plist")" = "true" ] \
    && [ "$(plutil -extract UIApplicationSceneManifest.UISceneConfigurations.UIWindowSceneSessionRoleApplication.0.UISceneDelegateClassName raw "$plist")" = "TaoSceneDelegate" ] \
    && [ "$(plutil -extract ITSAppUsesNonExemptEncryption raw "$plist")" = "false" ]; then
    ok "Info.ios.plist declares TaoSceneDelegate for iOS 27 and export compliance"
  else
    no "Info.ios.plist missing expected iOS 27 scene manifest or export compliance"
  fi
}

sim_dryrun() {
  local at="$box/simdry"
  mkdir -p "$at"
  cat > "$at/devices.txt" <<'DEV'
== Devices ==
-- iOS 27.0 --
    iPhone 17 (11111111-1111-1111-1111-111111111111) (Shutdown)
-- iOS 27.2 --
    iPhone 18 Pro (22222222-2222-2222-2222-222222222222) (Shutdown)
    iPad Pro 13-inch (M5) (33333333-3333-3333-3333-333333333333) (Shutdown)
-- watchOS 27.2 --
    Apple Watch Series 12 (44444444-4444-4444-4444-444444444444) (Shutdown)
DEV
  cat > "$at/devices_nonum.txt" <<'DEV'
== Devices ==
-- iOS 27.0 --
    iPhone 17 (11111111-1111-1111-1111-111111111111) (Shutdown)
-- iOS 27.2 --
    iPhone Air (55555555-5555-5555-5555-555555555555) (Shutdown)
-- watchOS 27.2 --
    Apple Watch Series 12 (44444444-4444-4444-4444-444444444444) (Shutdown)
DEV
  python3 - "$at/blank.png" "$at/painted.png" <<'PY'
import struct, sys, zlib
def make_png(path, painted):
    w, h = 40, 40
    rows = []
    for y in range(h):
        row = bytearray([0])
        for x in range(w):
            if painted:
                row.extend(((x * 6) % 255, (y * 6) % 255, ((x + y) * 3) % 255))
            else:
                row.extend((255, 255, 255))
        rows.append(bytes(row))
    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
    ihdr = struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)
    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(b"".join(rows))) + chunk(b"IEND", b""))
make_png(sys.argv[1], False)
make_png(sys.argv[2], True)
PY
  if CI_SIMULATOR_DRY_RUN=1 CI_SIMCTL_DEVICES_FILE="$at/devices.txt" CI_PROBE_PNG="$at/painted.png" run simdry_ok ci/simulator.sh \
    && grep -q 'PICKED=iOS 27.2|.*iPhone 18 Pro (22222222-2222-2222-2222-222222222222)' "$box/simdry_ok/log" \
    && ! CI_SIMULATOR_DRY_RUN=1 CI_SIMCTL_DEVICES_FILE="$at/devices.txt" CI_PROBE_PNG="$at/blank.png" run simdry_blank ci/simulator.sh; then
    ok "simulator.sh picks newest iPhone and distinguishes painted frames from blank"
  else
    no "simulator.sh dry-run failed" "$box/simdry_ok/log"
  fi
  if CI_SIMULATOR_DRY_RUN=1 CI_SIMCTL_DEVICES_FILE="$at/devices_nonum.txt" run simdry_nonum ci/simulator.sh \
    && grep -q 'PICKED=iOS 27.2|.*iPhone Air (55555555-5555-5555-5555-555555555555)' "$box/simdry_nonum/log"; then
    ok "simulator.sh keeps newest non-numbered iPhone when watchOS follows"
  else
    no "simulator.sh non-numbered iPhone before watchOS failed" "$box/simdry_nonum/log"
  fi
}

refuses 'no secrets: it names all three' none '' '' '' 'CERTIFICATE_P12, CERTIFICATE_PASSWORD, PROVISIONING_PROFILE' &
refuses 'one secret missing: it names that one' one ours.p12 '' good.mobileprovision 'missing: CERTIFICATE_PASSWORD$' &
refuses 'a wrong password' wrong ours.p12 wrong good.mobileprovision "can't open the certificate" &
refuses 'a certificate without its key' nokey nokey.p12 right good.mobileprovision 'private key is missing' &
refuses 'an expired profile' expired ours.p12 right old.mobileprovision 'profile has expired' &
refuses 'a profile for another app' elsewhere ours.p12 right elsewhere.mobileprovision "It's for com.example.other" &
refuses 'a profile that Xcode manages' managed ours.p12 right managed.mobileprovision 'Xcode manages this profile' &
refuses 'a profile for another certificate' stranger ours.p12 right stranger.mobileprovision "don't belong together" &
refuses 'something that is no profile' junk ours.p12 right ours.der "isn't a profile" &
upload & works & xcodes & pbxpatch & bundleid_check & pkgmanager_check & plist_check & sim_dryrun &
wait
if [ "$(security list-keychains -d user)" = "$before" ]; then ok "macOS's list of keychains is as it was"; else no "macOS's list of keychains is as it was. It was: $before"; fi
if [ -e "$box/failed" ]; then exit 1; fi
