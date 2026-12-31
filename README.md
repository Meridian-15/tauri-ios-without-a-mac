# How do I build a Tauri iOS app without a Mac?

Tauri disables every `tauri ios` command on Windows and Linux because iOS builds require full Xcode on macOS, so you write your frontend and Rust backend on Windows or Linux and run the iOS build on GitHub Actions' macOS runners (free on public repositories). Click **Use this template** to generate the Xcode project in CI, build for the iPhone simulator (`aarch64-apple-ios-sim`), save a screenshot artifact, and produce an unsigned device `.ipa` with no Apple account, then add your signing secrets when you're ready for TestFlight.

<img src="docs/simulator.png" width="230" alt="This template's Tauri 2 app in the iPhone simulator, captured by GitHub Actions">

That's this repository's app on December 30, 2026, from [its first green run](https://github.com/Meridian-15/tauri-ios-without-a-mac/actions/runs/52640609948): 16 minutes on GitHub's Mac, 10 of them for the simulator build with its picture and 4 for the iPhone file.

We're [Roomier](https://roomier.dev/mac/tauri-ios-on-windows), and we rent out Macs. If you need Xcode itself to inspect WKWebView, fix signing, or test in the iPhone simulator interactively, copy your Tauri project over (`npx -y roomier bring` or `git clone`) and run `tauri ios init` and `tauri ios build --open` on a whole Mac mini M6 (16 GB, no ID check) in your browser or over SSH (`npx -y roomier up` builds Tauri macOS desktop apps only). It's US$139 a month, US$59 a week, or [US$15 a day](https://roomier.dev/mac/order?for=day&from=github). A day or week ends on its own, and you can cancel a month any day: [you only pay for the days you had it](https://roomier.dev/mac/order?for=month&from=github).

## Use this template in five steps

1. Click **Use this template** at the top of this page and create a public repository (GitHub's standard macOS runners are free on public repositories).
2. Push any commit to `main`. The **iOS** workflow runs automatically with zero secrets and uploads `simulator-screenshot` (`ios-build/simulator.png`) and `unsigned-ipa` (`ios-build/App-unsigned.ipa`).
3. Edit `src-tauri/tauri.conf.json` (`productName`, `identifier`, `version`), replace `www/` with your frontend (or set `build.frontendDist` and `build.beforeBuildCommand` for Vite, SvelteKit, Next.js static export, React, or Vue), and add your Rust commands in `src-tauri/src/lib.rs`.
4. When you're ready to install on a real iPhone through TestFlight, enroll in the [Apple Developer Program](https://developer.apple.com/programs/) (US$99 a year) and add the signing secrets below.
5. Run **Actions -> iOS -> Run workflow** (with **Sign** or **Upload** checked), or push a version tag like `v1.0.0` to sign and upload to TestFlight.

## Copy-paste into an existing Tauri 2 app

Already have a Tauri 2 app on Windows or Linux (npm, pnpm, yarn, bun, or pure Rust; Vite, SvelteKit, or Next.js static export)?

1. Copy `ci/`, `.github/workflows/ios.yml`, and `src-tauri/Info.ios.plist` into your repository.
2. Stage the scripts as executable so GitHub's Mac can run them (works on Windows Git Bash, PowerShell, Linux, and macOS):

```sh
git add --chmod=+x ci/*.sh
```

3. Pin Tauri to `2.13.1` (or newer `2.12+`) in `src-tauri/Cargo.toml` and `package.json`, ensure `src-tauri/Cargo.toml` has `[lib]` with `crate-type = ["staticlib", "cdylib", "rlib"]` and `#[cfg_attr(mobile, tauri::mobile_entry_point)]`, and set `"bundle": { "iOS": { "minimumSystemVersion": "15.0" } }` in `src-tauri/tauri.conf.json`.
4. Confirm `"identifier"` in `src-tauri/tauri.conf.json` (or `src-tauri/tauri.ios.conf.json`) matches your Apple Bundle ID (note that Tauri turns underscores into hyphens on iOS).
5. Push to `main` to get your first simulator screenshot and unsigned `.ipa`. `ci/prepare.sh` detects `pnpm-lock.yaml`, `yarn.lock`, `bun.lock`/`bun.lockb`, `package.json`, or `cargo tauri`, keeps a committed `src-tauri/gen/apple` if you have one (or runs `tauri ios init --ci` if you don't), and writes CI outputs to `ios-build/` so they never collide with SvelteKit's `build/` or Vite's `dist/`.

## Secrets for signing and TestFlight (no Mac required)

Run these commands in Git Bash or WSL on Windows (or any Linux/macOS terminal). You need membership in the [Apple Developer Program](https://developer.apple.com/programs/) (US$99 a year). The `gh secret set` lines use the [GitHub CLI](https://cli.github.com/); if you don't use `gh`, paste each value in **Settings -> Secrets and variables -> Actions**.

Until the secrets exist, triggering a manual run or pushing a `v*` tag stops in a few seconds on `ubuntu-slim` and prints the exact missing names:

```text
Can't sign yet, because these secrets are missing: CERTIFICATE_P12, CERTIFICATE_PASSWORD, PROVISIONING_PROFILE
```

**1. Apple Distribution certificate (`CERTIFICATE_P12`, `CERTIFICATE_PASSWORD`).** Create a private key and Certificate Signing Request (`MSYS_NO_PATHCONV=1` keeps Git Bash on Windows from rewriting the `-subj` path):

```sh
MSYS_NO_PATHCONV=1 openssl req -new -newkey rsa:2048 -nodes \
  -keyout app.key -out app.csr \
  -subj "/emailAddress=you@example.com/CN=Your Name/C=US"
```

Upload `app.csr` under [Apple Certificates](https://developer.apple.com/account/resources/certificates/add), pick **Apple Distribution**, download `distribution.cer`, export a `.p12`, and save both secrets:

```sh
openssl x509 -inform der -in distribution.cer -out distribution.pem
openssl pkcs12 -export -legacy -inkey app.key -in distribution.pem -out certificate.p12
base64 < certificate.p12 | gh secret set CERTIFICATE_P12
gh secret set CERTIFICATE_PASSWORD
```

Keep `-legacy` on OpenSSL 3 so macOS `security import` can open the `.p12` (drop `-legacy` if `openssl version` is 1.1). Keep `app.key` out of git; Apple does not store a copy.

**2. App Store Connect provisioning profile (`PROVISIONING_PROFILE`).** Register your `identifier` under [Identifiers](https://developer.apple.com/account/resources/identifiers/add/bundleId), create an **App Store Connect** profile under [Profiles](https://developer.apple.com/account/resources/profiles/add) linked to that ID and certificate, download `profile.mobileprovision`, and save it:

```sh
base64 < profile.mobileprovision | gh secret set PROVISIONING_PROFILE
```

**3. App Store Connect API key (`APP_STORE_KEY`, `APP_STORE_KEY_ID`, `APP_STORE_ISSUER_ID`).** Create the app record in [App Store Connect](https://appstoreconnect.apple.com/apps), then create a team key under **Users and Access ->** [Integrations -> App Store Connect API](https://appstoreconnect.apple.com/access/integrations/api) with the **App Manager** role. Download the `.p8` file (Apple only lets you download it once) and pass the raw `.p8` text (not base64):

```sh
gh secret set APP_STORE_KEY < AuthKey_XXXXXXXXXX.p8
gh secret set APP_STORE_KEY_ID
gh secret set APP_STORE_ISSUER_ID
```

Note: Tauri's [iOS signing guide](https://v2.tauri.app/distribute/sign/ios/) also supports automatic signing via `APPLE_API_KEY`, `APPLE_API_ISSUER`, `APPLE_API_KEY_PATH`, and `APPLE_DEVELOPMENT_TEAM` (which requires an Admin role key). This template uses manual signing with `ci/sign-in.sh` so secrets and certificate-to-profile matches are verified before a long Rust build starts.

## What this template doesn't handle

- **App extensions** (widgets, notification service extensions, share extensions, watch apps): Signing takes one `PROVISIONING_PROFILE` for the main `*_iOS` target. Each extension needs its own Bundle ID and provisioning profile.
- **Custom Xcode capabilities and entitlements** (Push Notifications, Associated Domains, Sign in with Apple, App Groups): Generating `src-tauri/gen/apple` fresh in CI uses Tauri's default entitlements. If your app needs custom capabilities, commit `src-tauri/gen/apple` (or provide a custom `bundle.iOS.template` / `.entitlements` file); `ci/prepare.sh` keeps a committed Xcode project untouched.
- **Gitignored config files (`.env`, Firebase `GoogleService-Info.plist`, signing keys):** Not present on CI unless committed or decoded from a GitHub secret before building.
- **Frontend build environment variables, private registries, or root Cargo workspaces:** `ci/prepare.sh` installs frontend dependencies (`npm`, `pnpm`, `yarn`, or `bun`) and leaves `beforeBuildCommand` to `tauri.conf.json`. Pass any `VITE_*`, `NEXT_PUBLIC_*`, or registry tokens in `.github/workflows/ios.yml`, and change `workspaces: src-tauri -> target` in `Swatinem/rust-cache` to `. -> target` if your `Cargo.toml` workspace lives at the repository root.
- **Existing TestFlight build numbers higher than `GITHUB_RUN_NUMBER`:** `ci/archive.sh` passes `--config '{"bundle":{"iOS":{"bundleVersion":"..."}}}'` using `${CI_BUILD_NUMBER:-${GITHUB_RUN_NUMBER:-1}}` (avoiding Tauri's `--build-number`, which appends `.N` to a three-part version like `0.1.0` and creates a four-part `CFBundleVersion` that App Store Connect rejects). Set `CI_BUILD_NUMBER` (one to three dot-separated integers) if App Store Connect already has a higher build number for your version.
- **Tauri 2.11 and older iOS targets:** Tauri 2.11 (`tao 0.35.3`) fails on Xcode 27, and App Store Connect requires the iOS 27 SDK and iOS 15+ starting April 2027. CocoaPods plugins work if declared in `Podfile`, though CocoaPods trunk became read-only in December 2026.

## What comes out

Every push to `main` or pull request runs the `build` job on `xcode-27` and uploads two artifacts with no Apple account:

| Artifact | File inside | Needs Apple account? | What it proves |
| --- | --- | --- | --- |
| `simulator-screenshot` | `ios-build/simulator.png` | No | `tauri ios init` succeeded, `aarch64-apple-ios-sim` Rust code compiled, `Info.ios.plist` passed iOS 27's `UIScene` check, WKWebView rendered, and the `runtime_info` Rust IPC command responded. |
| `unsigned-ipa` | `ios-build/App-unsigned.ipa` | No | Full Release `aarch64-apple-ios` Rust and Xcode device archive compiled cleanly. Cannot be installed on a standard iPhone until signed. |
| `signed-ipa` (on `v*` tag or manual run) | `ios-build/App.ipa`, `ios-build/dSYMs.zip` | Yes (US$99/year) | Signed Release `.ipa` ready for TestFlight, plus debug symbols. |

## What is different with Tauri on CI

- **Why `src-tauri/gen/apple` is generated in CI, not committed.** Unlike Flutter or Capacitor, Tauri's [CLI reference](https://v2.tauri.app/reference/cli/) disables all `tauri ios` commands on Windows and Linux, so developers without a Mac cannot run `tauri ios init` locally. The generated `project.yml` also embeds the host's CLI invocation inside Xcode's "Build Rust Code" phase. Leaving `src-tauri/gen/apple/` out of git and running `tauri ios init --ci --skip-targets-install` inside `ci/prepare.sh` keeps Windows and Linux setups clean. If you later customize `src-tauri/gen/apple` on a Mac and commit it, `ci/prepare.sh` detects the existing `.xcodeproj` and keeps yours intact (and warns if a developer-local `/Users/` path was baked into `project.pbxproj`).
- **Rust targets and simulator build (`aarch64-apple-ios-sim`).** `ci/prepare.sh` adds `aarch64-apple-ios` and `aarch64-apple-ios-sim` (or `x86_64-apple-ios` on Intel). `ci/simulator.sh` runs `tauri ios build --ci --debug --target aarch64-sim --no-sign`, boots the newest available iPhone simulator, waits for WKWebView to paint past the white LaunchScreen, and saves `ios-build/simulator.png`.
- **CocoaPods or not.** Tauri `2.13.1` skips `pod install` completely when no plugin declares pods (avoiding CocoaPods trunk, [read-only since December 2026](https://blog.cocoapods.org/)). If you add a pod-based plugin, CocoaPods `1.17.0` is preinstalled on `xcode-27` and `ci/prepare.sh` runs `pod install` automatically.
- **Caching Rust.** Cold Tauri builds compile `tauri`, `tao`, `wry`, and their crates from scratch. Both `build` and `sign` jobs use [`Swatinem/rust-cache@v2.9.3`](https://github.com/Swatinem/rust-cache) with `workspaces: src-tauri -> target` and a shared key (`tauri-ios`), so repeat builds and signing runs reuse compiled dependencies.
- **`UIScene` and Xcode 27.** Tauri 2.11 (`tao 0.35.3`) breaks on Xcode 27 in two ways: iOS 27 traps at launch without a static `UIApplicationSceneManifest` ([tauri-apps/tauri#15719](https://github.com/tauri-apps/tauri/issues/15719)), and adding the manifest triggers a Release-only `EXC_BAD_ACCESS` crash in `tao 0.35.3` ([tauri-apps/tao#1340](https://github.com/tauri-apps/tao/issues/1340)). Tauri 2.12+ merged [tauri-apps/tauri#15890](https://github.com/tauri-apps/tauri/pull/15890) (`tao >= 0.37`, `swift-rs 1.0.8`, `cargo-mobile2 0.22.5`, default `minimumSystemVersion: "15.0"`), so this template pins **Tauri `2.13.1`** (`tao 0.38`). Because `tauri-cli 2.13.1` still does not generate `UIApplicationSceneManifest` by default (`tauri-apps/tauri#15719` remains open as of December 29, 2026), this template commits `src-tauri/Info.ios.plist` with `UIApplicationSupportsMultipleScenes: true` and `UISceneDelegateClassName: TaoSceneDelegate`, which `tauri ios build` merges automatically.

## Mistakes that really happen with Tauri iOS

| What goes wrong | Why it happens and how to fix it | Reference |
| --- | --- | --- |
| `unrecognized subcommand 'ios'` on Windows or Linux | Tauri compiles out every `tauri ios` command on non-macOS hosts. Run desktop and Android locally, and run `tauri ios` in GitHub Actions or on a Mac. | [Tauri CLI reference](https://v2.tauri.app/reference/cli/) |
| App traps at launch on iOS 27 (`NoSceneLifecycleAdoption`) | Xcode 27 / iOS 27 requires a static `UIApplicationSceneManifest` with `UISceneDelegateClassName: TaoSceneDelegate`, which `tauri-cli 2.13.1` does not write by default. Commit `src-tauri/Info.ios.plist` (included here). | [tauri-apps/tauri#15719](https://github.com/tauri-apps/tauri/issues/15719) |
| Release build crashes on launch with `EXC_BAD_ACCESS` in `objc_retain` | `tao 0.35.3` (shipped with Tauri 2.11) drops `UISceneConfiguration` too early in Release builds. Upgrade to Tauri `2.12+` (this template pins `2.13.1` with `tao 0.38`). | [tauri-apps/tao#1340](https://github.com/tauri-apps/tao/issues/1340), [tauri-apps/tauri#15890](https://github.com/tauri-apps/tauri/pull/15890) |
| `ITMS-90060` invalid `CFBundleVersion` after passing `--build-number` | Tauri's `--build-number N` appends `.N` onto `version` (`0.1.0` becomes `0.1.0.N`), while Apple limits `CFBundleVersion` to one to three dot-separated integers. `ci/archive.sh` overrides `bundle.iOS.bundleVersion` via `--config` instead. | [Apple `CFBundleVersion`](https://developer.apple.com/documentation/bundleresources/information-property-list/cfbundleversion) |
| `Library not found at .../lib*.a` during Xcode build | Tauri mobile builds require a `[lib]` section in `src-tauri/Cargo.toml` with `crate-type = ["staticlib", "cdylib", "rlib"]` and `#[cfg_attr(mobile, tauri::mobile_entry_point)]`. | [Tauri prerequisites](https://v2.tauri.app/start/prerequisites/) |
| Keychain locks mid-build during signing | New macOS keychains default to a 300-second timeout, locking before a cold Rust build reaches `codesign`. `ci/sign-in.sh` sets a six-hour timeout (`-t 21600`), configures key partition access, and installs profiles in Xcode 16+'s `~/Library/Developer/Xcode/UserData/Provisioning Profiles`. | [GitHub Xcode signing guide](https://docs.github.com/en/actions/how-tos/deploy/deploy-to-third-party-platforms/sign-xcode-applications), [Xcode 16 release notes](https://developer.apple.com/documentation/xcode-release-notes/xcode-16-release-notes) |
| `ITMS-90725` or App Store upload rejected for old SDK | Starting April 2027, App Store Connect requires apps built with Xcode 27 and the iOS 27 SDK (minimum deployment target iOS 15+). This template uses `xcode-27` and sets `minimumSystemVersion: "15.0"`. | [Apple App Store submitting](https://developer.apple.com/app-store/submitting/) |
| `tauri-apps/tauri-action` doesn't build iOS | Tauri's official `tauri-action` GitHub Action is desktop-only (macOS, Windows, Linux). iOS needs `tauri ios init` and `tauri ios build` steps like the workflow here. | [Tauri GitHub Actions guide](https://v2.tauri.app/distribute/pipelines/github/) |

## Other ways to build Tauri for iOS without a Mac

Start with the free CI options if you only need automated builds and TestFlight uploads:

- **GitHub Actions (this template):** Free on standard macOS runners in public repositories ([billing](https://docs.github.com/en/billing/concepts/product-billing/github-actions)). In private repositories, standard 3-core macOS runners cost US$0.062 a minute (`ubuntu-slim` is US$0.002 a minute; [runner pricing](https://docs.github.com/en/billing/reference/actions-runner-pricing)), drawing first from your plan's monthly allowance (US$12 on Free, about 193 macOS minutes).
- **Codemagic:** 250 free macOS M2 build minutes a month on personal accounts (pay-as-you-go US$0.095 a minute on M2 or US$0.114 a minute on M4 after that; [pricing](https://codemagic.io/pricing/)). Supports custom shell workflows and automatic iOS code signing without a Mac.
- **Apple Xcode Cloud:** 25 compute hours a month included with your US$99 a year Apple Developer Program membership (100 hours a month for US$49.99; [Xcode Cloud](https://developer.apple.com/xcode-cloud/)). Requires opening the project in Xcode once for initial workflow setup.

When you need to open the generated Xcode project, inspect WKWebView layout or safe-area insets interactively in the iPhone simulator, or fix Signing & Capabilities without waiting on CI queues, a rented Mac is faster. We're [Roomier](https://roomier.dev/mac/tauri-ios-on-windows), and we rent out Macs. Each rental is a whole Mac mini M6 in Calgary (12 cores, 16 GB of memory, 245 GB of disk with 130 GB free, macOS 27, with Xcode 27.3 and the iPhone simulator preinstalled, no ID check) and nobody else is on it. Note that `npx -y roomier up` builds Tauri macOS desktop apps only; for Tauri iOS, copy your project with `npx -y roomier bring` (or `git clone`), install the Rust iOS targets, and run `tauri ios init` and `tauri ios build --open` over SSH or in the browser desktop. It's US$139 a month, US$59 a week, or [US$15 a day](https://roomier.dev/mac/order?for=day&from=github) (a day or week ends on its own, and you can cancel a month any day: [you only pay for the days you had it](https://roomier.dev/mac/order?for=month&from=github)). [AWS EC2 Mac](https://aws.amazon.com/ec2/instance-types/mac/) and [MacStadium](https://www.macstadium.com/) are other dedicated Mac options if you already run inside a larger cloud setup.

**This workflow on a Mac of your own:** it took 16 min 4 s on GitHub's standard Mac and 3 min 11 s on our Mac mini M6. After one changed line, it took 1 min 28 s there without its cache steps. One run each, without the wait for a Mac. [What was the same, and what wasn't](https://github.com/Meridian-15/ios-build-times/blob/main/whole-workflows/README.md). In a private repository, `npx -y roomier runner` connects a [rented M6](https://roomier.dev/mac/order?for=month&from=github), and `runs-on: roomier` sends the job there. In a public one, stay with GitHub's Macs: they're free.

## Pinned versions and what was checked

| Component | Pinned in this template | Source checked (December 29, 2026) |
| --- | --- | --- |
| GitHub macOS runner | `xcode-27` (macOS 27.0.1, Xcode 27.0 to 27.2 + 27.3 RC, Rust 1.100.1, Node 24.24.0, CocoaPods 1.17.0) | [GitHub `xcode-27` image](https://github.com/actions/runner-images/blob/main/images/macos/xcode-27-arm64-Readme.md) |
| GitHub pre-check runner | `ubuntu-slim` | [GitHub runner-images](https://github.com/actions/runner-images) |
| Tauri | `tauri` `2.13.1`, `tauri-build` `2.8.1`, `@tauri-apps/cli` `2.13.1` (`tao 0.38`, `wry 0.58.2`, `cargo-mobile2 0.23`) | [Tauri releases](https://github.com/tauri-apps/tauri/releases) |
| Rust cache action | `Swatinem/rust-cache@v2.9.3` | [Swatinem/rust-cache](https://github.com/Swatinem/rust-cache) |
| Core GitHub Actions | `actions/checkout@v7`, `actions/setup-node@v7`, `actions/upload-artifact@v7` | GitHub releases |

Checked on December 29, 2026:

- **Checked locally on macOS:** `bash -n ci/*.sh` on all 11 scripts, YAML parsing on both workflows, JSON/TOML/plist parsing on `package.json`, `src-tauri/tauri.conf.json`, `src-tauri/capabilities/default.json`, `src-tauri/Cargo.toml`, and `src-tauri/Info.ios.plist`, and `./ci/selftest.sh` (all 33 offline checks: 9 signing refusals, missing TestFlight secrets, base64 `.p8` rejection, CRLF `.p8` stripping and ID trimming, wrapped base64 decode, immediate temp-secret deletion on exit, isolated six-hour keychain signing with `GITHUB_JOB` isolation and `codesign --verify`, keychain list restoration, Xcode 27 selection skipping Release Candidates, `bundle_id` resolution across `tauri.ios.conf.json`, `tauri.conf.json`, `Tauri.toml`, and `project.pbxproj` with app extensions, package manager detection for `pnpm`/`yarn`/`bun`/`npm`/`cargo` and `npx` fallback, `prepare.sh` missing-`staticlib` guard, `Info.ios.plist` `TaoSceneDelegate` validation, `archive.sh` 4-part build number rejection, target-only `project.pbxproj` patcher, full mocked `--config` `bundleVersion` + spaced `.ipa` + `dSYMs.zip` + pbxproj restore flow, and `simulator.sh` dry-run device picker including non-numbered iPhones before watchOS and PNG frame check).
- **Checked on GitHub on December 30, 2026:** [a full run on `xcode-27`](https://github.com/Meridian-15/tauri-ios-without-a-mac/actions/runs/52640609948): `tauri ios init`, both Rust targets, the simulator screenshot above and the unsigned `.ipa`.
- **Not checked:** signing with a real Apple Developer account and the upload to TestFlight (the `sign` job).

```sh
ci/selftest.sh    # checks the scripts offline with generated test certificates, no Xcode or Cargo build needed
```

---

Made by [Roomier](https://roomier.dev/mac/tauri-ios-on-windows), Meridian 15 Ltd., Calgary, Canada. Questions or fixes: hello@roomier.dev.

[MIT License](LICENSE). Not affiliated with Apple, GitHub, or The Tauri Programme within The Commons Conservancy. Xcode, TestFlight, iPhone, and macOS are trademarks of Apple Inc. GitHub is a trademark of GitHub, Inc.
