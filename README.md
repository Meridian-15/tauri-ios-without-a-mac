# How do I build a Tauri iOS app without a Mac?

Tauri disables every `tauri ios` command on Windows and Linux because iOS builds require full Xcode on macOS, so you write your frontend and Rust backend on Windows or Linux and run the iOS build on GitHub Actions' macOS runners (free on public repositories). Click **Use this template** to generate the Xcode project in CI, build for the iPhone simulator (`aarch64-apple-ios-sim`), save a screenshot artifact, and produce an unsigned device `.ipa` with no Apple account, then add your signing secrets when you're ready for TestFlight.

- **Works out of the box with no Apple account.** Every push builds the app on `xcode-27`, boots an iPhone simulator to capture `simulator.png`, and packages `App-unsigned.ipa` with `tauri ios build --no-sign`.
- **Fixed for Xcode 27 and iOS 27 `UIScene`.** Pins Tauri `2.13.1` (`tao 0.38`, `swift-rs 1.0.8`, `cargo-mobile2 0.22.5`, iOS `15.0+`) and ships `src-tauri/Info.ios.plist` with `TaoSceneDelegate` so the app launches instead of trapping on iOS 27.
- **Caches Rust across runs.** Uses `Swatinem/rust-cache@v2.9.3` on `src-tauri -> target` so the second build skips recompiling Tauri's Rust dependency tree.
- **Checks secrets in seconds and avoids `errSecInternalComponent`.** A Linux pre-check lists every missing secret in plain English before booking a Mac, and signing uses an isolated six-hour keychain per run.

No Fastlane, no third-party build action, and no macOS machine required. Eleven short scripts in `ci/`, MIT licensed.

## Use this template in five steps

1. Click **Use this template** at the top of this page and create a public repository (GitHub's standard macOS runners are free on public repositories).
2. Push any commit to `main`. The **iOS** workflow runs automatically with zero secrets and uploads `simulator-screenshot` (`build/simulator.png`) and `unsigned-ipa` (`build/App-unsigned.ipa`).
3. Edit `src-tauri/tauri.conf.json` (`productName`, `identifier`, `version`), replace `www/` with your frontend (or set `build.frontendDist` and `build.beforeBuildCommand` for Vite, React, Vue, or Svelte), and add your Rust commands in `src-tauri/src/lib.rs`.
4. When you're ready to install on a real iPhone through TestFlight, enroll in the [Apple Developer Program](https://developer.apple.com/programs/) (US$99 a year) and add the signing secrets below.
5. Run **Actions > iOS > Run workflow** (with **Sign** or **Upload** checked), or push a version tag like `v1.0.0` to sign and upload to TestFlight.

## What comes out

<!-- After the first green iOS workflow run on GitHub Actions, download simulator.png from the simulator-screenshot artifact into docs/simulator.png and uncomment the line below:
![The template Tauri 2 app running in GitHub Actions' iPhone simulator](docs/simulator.png)
-->

Every push to `main` or pull request runs the `build` job on `xcode-27` and uploads two artifacts:

| Artifact | File inside | Needs Apple account? | What it proves |
| --- | --- | --- | --- |
| `simulator-screenshot` | `build/simulator.png` | No | `tauri ios init` succeeded, `aarch64-apple-ios-sim` Rust code compiled, `Info.ios.plist` passed iOS 27's `UIScene` check, WKWebView rendered, and the `runtime_info` Rust IPC command responded. |
| `unsigned-ipa` | `build/App-unsigned.ipa` | No | Full Release `aarch64-apple-ios` Rust and Xcode device archive compiled cleanly. Cannot be installed on a standard iPhone until signed. |
| `signed-ipa` (on `v*` tag or manual run) | `build/App.ipa`, `build/dSYMs.zip` | Yes | Signed Release `.ipa` ready for TestFlight, plus debug symbols. |

## What is different with Tauri on CI

- **Why `src-tauri/gen/apple` is generated in CI, not committed.** Unlike Flutter or Capacitor, Tauri's [CLI reference](https://v2.tauri.app/reference/cli/) disables all `tauri ios` commands on Windows and Linux, so developers without a Mac cannot run `tauri ios init` locally. The generated `project.yml` also embeds the host's CLI invocation inside Xcode's "Build Rust Code" phase. Leaving `src-tauri/gen/apple/` out of git and running `npm run tauri -- ios init --ci --skip-targets-install` inside `ci/prepare.sh` keeps Windows and Linux setups clean. If you later customize `src-tauri/gen/apple` on a Mac and commit it, `ci/prepare.sh` detects the existing `.xcodeproj` and keeps yours intact.
- **Rust targets.** `ci/prepare.sh` adds `aarch64-apple-ios` (Release device `.ipa`) and `aarch64-apple-ios-sim` (Apple Silicon iPhone simulator) with `rustup target add` before building (or `x86_64-apple-ios` if run on an Intel Mac).
- **Simulator build (`aarch64-apple-ios-sim`).** `ci/simulator.sh` runs `npm run tauri -- ios build --ci --debug --target aarch64-sim --no-sign`, which compiles the Rust static library for `aarch64-apple-ios-sim`, archives the `.app` into `src-tauri/gen/apple/build/arm64-sim/`, boots the newest available iPhone simulator, waits for WKWebView to paint past the white LaunchScreen, and writes `build/simulator.png`.
- **CocoaPods or not.** Tauri 2.13.1 only invokes `pod install` when an iOS plugin actually declares pods in `Podfile`. For a vanilla Tauri app with no CocoaPods plugins, `pod install` is skipped completely (avoiding CocoaPods trunk, which went [read-only in December 2026](https://blog.cocoapods.org/)). If you add a pod-based plugin, CocoaPods 1.17.0 is already preinstalled on GitHub's `xcode-27` runner and `ci/prepare.sh` runs `pod install` automatically.
- **Caching Rust.** Cold Tauri builds compile `tauri`, `tao`, `wry`, and their transitive crates from scratch. Both `build` and `sign` jobs use [`Swatinem/rust-cache@v2.9.3`](https://github.com/Swatinem/rust-cache) with `workspaces: src-tauri -> target` and a shared key (`tauri-ios`), so repeat builds and signing runs reuse compiled dependencies.
- **`UIScene` and Xcode 27.** Tauri 2.11 (`tao 0.35.3`) breaks on Xcode 27 in two ways: iOS 27 traps at launch without a static `UIApplicationSceneManifest` ([tauri-apps/tauri#15719](https://github.com/tauri-apps/tauri/issues/15719)), and adding the manifest triggers a Release-only `EXC_BAD_ACCESS` crash in `tao 0.35.3` ([tauri-apps/tao#1340](https://github.com/tauri-apps/tao/issues/1340)). Tauri 2.12+ merged [tauri-apps/tauri#15890](https://github.com/tauri-apps/tauri/pull/15890) (`tao >= 0.37`, `swift-rs 1.0.8`, `cargo-mobile2 0.22.5`, and default `minimumSystemVersion: "15.0"`), so this template pins **Tauri `2.13.1`** (`tao 0.38`). Because `tauri-cli 2.13.1` still does not generate `UIApplicationSceneManifest` by default (`tauri-apps/tauri#15719` remains open as of December 29, 2026), this template commits `src-tauri/Info.ios.plist` with `UIApplicationSupportsMultipleScenes: true` and `UISceneDelegateClassName: TaoSceneDelegate`, which `tauri ios build` merges automatically.

## Copy-paste into an existing Tauri 2 app

Already have a Tauri 2 app on Windows or Linux?

1. Copy `ci/`, `.github/workflows/ios.yml`, and `src-tauri/Info.ios.plist` into your repository.
2. Mark the scripts executable so GitHub's Mac can run them:

```sh
git update-index --chmod=+x ci/*.sh
```

3. Pin Tauri to `2.13.1` (or newer `2.12+`) in `src-tauri/Cargo.toml` and `package.json`, ensure `src-tauri/Cargo.toml` has `[lib]` with `crate-type = ["staticlib", "cdylib", "rlib"]` and `#[cfg_attr(mobile, tauri::mobile_entry_point)]`, and set `"bundle": { "iOS": { "minimumSystemVersion": "15.0" } }` in `src-tauri/tauri.conf.json`.
4. Confirm `"identifier"` in `src-tauri/tauri.conf.json` matches your Apple Bundle ID (note that Tauri turns underscores into hyphens on iOS).
5. Push to `main` to get your first simulator screenshot and unsigned `.ipa`.

## Secrets for signing and TestFlight (no Mac required)

If you trigger signing before adding secrets, the `secrets` job stops in a few seconds on `ubuntu-slim` and prints the exact missing names:

```text
Can't sign yet, because these secrets are missing: CERTIFICATE_P12, CERTIFICATE_PASSWORD, PROVISIONING_PROFILE
```

You can create every secret on Windows (Git Bash or WSL) or Linux with a browser and OpenSSL:

**1. Apple Distribution certificate (`.p12`).**

```sh
openssl req -new -newkey rsa:2048 -nodes -keyout app.key -out app.csr -subj "/emailAddress=you@example.com/CN=Your Name/C=US"
```

Upload `app.csr` under [Apple Certificates](https://developer.apple.com/account/resources/certificates/add), pick **Apple Distribution**, download `distribution.cer`, convert to `.p12`, and save both secrets:

```sh
openssl x509 -inform der -in distribution.cer -out distribution.pem
openssl pkcs12 -export -legacy -inkey app.key -in distribution.pem -out certificate.p12
base64 < certificate.p12 | gh secret set CERTIFICATE_P12
gh secret set CERTIFICATE_PASSWORD
```

Keep `-legacy` on OpenSSL 3+ so macOS `security import` can open the `.p12`. Keep `app.key` out of git.

**2. App Store Connect provisioning profile.** Register your `identifier` under [Identifiers](https://developer.apple.com/account/resources/identifiers/add/bundleId), create an **App Store Connect** profile under [Profiles](https://developer.apple.com/account/resources/profiles/add) linked to that ID and certificate, download it, and save it:

```sh
base64 < profile.mobileprovision | gh secret set PROVISIONING_PROFILE
```

**3. App Store Connect API key (for TestFlight upload).** Create the app record in [App Store Connect](https://appstoreconnect.apple.com/apps) and create a team key under [Integrations](https://appstoreconnect.apple.com/access/integrations/api) with the **App Manager** role:

```sh
gh secret set APP_STORE_KEY < AuthKey_XXXXXXXXXX.p8
gh secret set APP_STORE_KEY_ID
gh secret set APP_STORE_ISSUER_ID
```

Note: Tauri's [iOS signing guide](https://v2.tauri.app/distribute/sign/ios/) also supports automatic signing via `APPLE_API_KEY`, `APPLE_API_ISSUER`, `APPLE_API_KEY_PATH`, and `APPLE_DEVELOPMENT_TEAM` (which requires an Admin role key). This template uses manual signing with `ci/sign-in.sh` so secrets and certificate-to-profile matches are verified before a 10-minute Rust build starts.

## Pinned versions and runner pricing (checked December 29, 2026)

| Component | Pinned in this template | Source checked |
| --- | --- | --- |
| GitHub macOS runner | `xcode-27` (macOS 27.0.1, Xcode 27.0 to 27.2 + 27.3 RC, Rust 1.100.1, Node 24.24.0, CocoaPods 1.17.0) | [GitHub `xcode-27` image](https://github.com/actions/runner-images/blob/main/images/macos/xcode-27-arm64-Readme.md) |
| GitHub pre-check runner | `ubuntu-slim` | [GitHub runner-images](https://github.com/actions/runner-images) |
| Tauri | `tauri` `2.13.1`, `tauri-build` `2.8.1`, `@tauri-apps/cli` `2.13.1` (`tao 0.38`, `wry 0.58.2`, `cargo-mobile2 0.22.5`) | [Tauri releases](https://github.com/tauri-apps/tauri/releases) |
| Rust cache action | `Swatinem/rust-cache@v2.9.3` | [Swatinem/rust-cache](https://github.com/Swatinem/rust-cache) |
| Core GitHub Actions | `actions/checkout@v7`, `actions/setup-node@v7`, `actions/upload-artifact@v7` | GitHub releases |

GitHub Actions standard macOS runners are free on public repositories ([GitHub Actions billing](https://docs.github.com/en/billing/concepts/product-billing/github-actions)). On private repositories, GitHub's Free plan includes US$12 a month of compute (about 193 minutes on a standard 3-core Mac at [US$0.062 a minute](https://docs.github.com/en/billing/reference/actions-runner-pricing); `ubuntu-slim` is US$0.002 a minute).

## Mistakes that really happen with Tauri iOS

| What goes wrong | Why it happens and how to fix it | Reference |
| --- | --- | --- |
| `unrecognized subcommand 'ios'` on Windows or Linux | Tauri compiles out every `tauri ios` command on non-macOS hosts. Run desktop and Android locally, and run `tauri ios` in GitHub Actions or on a Mac. | [Tauri CLI reference](https://v2.tauri.app/reference/cli/) |
| App traps at launch on iOS 27 (`NoSceneLifecycleAdoption`) | Xcode 27 / iOS 27 requires a static `UIApplicationSceneManifest` with `UISceneDelegateClassName: TaoSceneDelegate`, which `tauri-cli 2.13.1` does not write by default. Commit `src-tauri/Info.ios.plist` (included here). | [tauri-apps/tauri#15719](https://github.com/tauri-apps/tauri/issues/15719) |
| Release build crashes on launch with `EXC_BAD_ACCESS` in `objc_retain` | `tao 0.35.3` (shipped with Tauri 2.11) drops `UISceneConfiguration` too early in Release builds. Upgrade to Tauri `2.12+` (this template pins `2.13.1` with `tao 0.38`). | [tauri-apps/tao#1340](https://github.com/tauri-apps/tao/issues/1340), [tauri-apps/tauri#15890](https://github.com/tauri-apps/tauri/pull/15890) |
| `Library not found at .../lib*.a` during Xcode build | Tauri mobile builds require a `[lib]` section in `src-tauri/Cargo.toml` with `crate-type = ["staticlib", "cdylib", "rlib"]` and `#[cfg_attr(mobile, tauri::mobile_entry_point)]`. | [Tauri prerequisites](https://v2.tauri.app/start/prerequisites/) |
| `errSecInternalComponent` when signing after a long Rust build | A fresh macOS keychain locks after 300 seconds, before a cold Rust build finishes and reaches `codesign`. `ci/sign-in.sh` sets a six-hour timeout (`-t 21600`) and configures the key partition list. | [GitHub Xcode signing guide](https://docs.github.com/en/actions/how-tos/deploy/deploy-to-third-party-platforms/sign-xcode-applications) |
| `ITMS-90725` or App Store upload rejected for old SDK | Starting April 2027, App Store Connect requires apps built with Xcode 27 and the iOS 27 SDK (minimum deployment target iOS 15+). This template uses `xcode-27` and sets `minimumSystemVersion: "15.0"`. | [Apple App Store submitting](https://developer.apple.com/app-store/submitting/) |
| `tauri-apps/tauri-action` doesn't build iOS | Tauri's official `tauri-action` GitHub Action is desktop-only (macOS, Windows, Linux). iOS needs `tauri ios init` and `tauri ios build` steps like the workflow here. | [Tauri GitHub Actions guide](https://v2.tauri.app/distribute/pipelines/github/) |

## What was checked, and what wasn't

Checked on December 29, 2026:

- **Checked locally on macOS:** `bash -n ci/*.sh` on all 11 scripts, YAML parsing on `.github/workflows/ios.yml` and `.github/workflows/scripts.yml`, JSON parsing on `package.json`, `src-tauri/tauri.conf.json`, and `src-tauri/capabilities/default.json`, TOML parsing on `src-tauri/Cargo.toml`, `plutil -lint` on `src-tauri/Info.ios.plist`, and `./ci/selftest.sh` (all 21 offline checks: missing secret messages, expired/mismatched/Xcode-managed profile refusals, isolated six-hour keychain signing with `codesign --verify`, keychain list restoration, Xcode 27 selection skipping Release Candidates, `tauri.conf.json` bundle ID reading and underscore normalization, `Info.ios.plist` `TaoSceneDelegate` validation, `archive.sh`'s target-only `project.pbxproj` patcher, and `simulator.sh`'s device picker and PNG frame check).
- **Checked against live sources:** crate versions (`tauri 2.13.1`, `tauri-build 2.8.1`, `tao 0.38.0`, `@tauri-apps/cli 2.13.1`), `tauri-cli 2.13.1` iOS source code (`build.rs`, `project.rs`, `xcode_script.rs`, `project.yml`), `xcode-27` runner image tool versions, and all documentation links.
- **Not yet run on GitHub Actions:** the first live `xcode-27` run (`npm install`, `tauri ios init`, Rust compilation for `aarch64-apple-ios-sim` and `aarch64-apple-ios`, iPhone simulator boot and screenshot, and unsigned `.ipa` packaging) happens on the first push to GitHub. Real App Store signing and TestFlight upload (`sign` job) require an Apple Developer account and have not been run against App Store Connect from this template.

```sh
ci/selftest.sh    # checks the scripts offline with generated test certificates, no Xcode or Cargo build needed
```

## Other ways to build Tauri for iOS without a Mac

Start with the free CI options if you only need automated builds and TestFlight uploads:

- **GitHub Actions (this template):** Free on standard macOS runners in public repositories; US$0.062 a minute on private repositories after your plan's monthly compute allowance ([pricing](https://docs.github.com/en/billing/reference/actions-runner-pricing)).
- **Codemagic:** 250 free macOS build minutes a month on personal accounts (pay-as-you-go US$0.095 a minute on Mac mini M2 or US$0.114 a minute on M4 after that; [pricing](https://codemagic.io/pricing/)). Supports custom shell workflows and automatic iOS code signing without a Mac.
- **Apple Xcode Cloud:** 25 compute hours a month included with your US$99 a year Apple Developer Program membership (100 hours a month for US$49.99; [Xcode Cloud](https://developer.apple.com/xcode-cloud/)). Requires Xcode once for initial workflow setup.

When you need to open the generated Xcode project, inspect WKWebView layout or safe-area insets interactively in the iPhone simulator, or fix Signing & Capabilities without waiting on CI queues, a rented Mac is faster. [Roomier](https://roomier.dev/mac/tauri-ios-on-windows) rents a dedicated Mac mini M6 in Calgary (12 cores, 16 GB RAM, 245 GB disk with 130 GB free, macOS 27, Xcode 27.3 and the iPhone simulator preinstalled; standard user by default or administrator access on request for the same price with 12 GB RAM) at US$15 a day, US$59 a week, or US$139 a month, cancel anytime, you only pay for the days you had it ([order a Mac](https://roomier.dev/mac/order?for=day)). Note that `npx -y roomier up` builds Tauri desktop apps for macOS only; for Tauri iOS, copy your project with `npx -y roomier bring` (or `git clone`), install the Rust iOS targets, and run `tauri ios init` and `tauri ios build -- --open` over SSH or in the browser desktop. [AWS EC2 Mac](https://aws.amazon.com/ec2/instance-types/mac/) and [MacStadium](https://www.macstadium.com/) are other dedicated Mac options if you already run inside a larger cloud setup.

---

Made by [Roomier](https://roomier.dev/mac/tauri-ios-on-windows), Meridian 15 Ltd., Calgary, Canada. Questions or fixes: hello@roomier.dev.

[MIT License](LICENSE). Not affiliated with Apple, GitHub, or The Tauri Programme within The Commons Conservancy. Xcode, TestFlight, iPhone, and macOS are trademarks of Apple Inc. GitHub is a trademark of GitHub, Inc.
