# ios/

The ANCHOR iPhone app. Target: iOS 17, iPhone 13 Pro Max (D2). Lane: IOS. Owner: H-APP.

The Xcode project is generated from `project.yml` with [XcodeGen](https://github.com/yonaskolb/XcodeGen) and is never committed. There is no Mac (D3), so the app is built by macOS CI and sideloaded from Windows. The route and its alternatives are in `docs/decisions/ADR-HW-04-build-and-sideload-route.md`.

## What it does today

A shell for the real app to grow into:

- A start screen that reports world tracking, LiDAR scene depth and people occlusion on this device, and the AnchorCore version it was built with.
- A live AR session (RealityKit `ARView`, world tracking, scene depth when available) with an overlay showing tracking state, depth and frame rate.
- AnchorCore (`core/`) is linked as a local Swift package, so guidance logic merged into `core/` is in the next build with no change here.

| Folder | Holds | Grows in |
| --- | --- | --- |
| `AnchorApp/` | App entry point and screens | `IOS-10` (screens S1 to S7, W4 to W6 cards), `IOS-15` |
| `AnchorAR/` | ARKit session, anchoring and widget rendering. Keep it thin | `IOS-02`, `IOS-04`, `IOS-06`, `IOS-08`, `IOS-09` |
| `AnchorPerception/` | Core ML runtime and models, ported from `pyref/` | `IOS-05`, `IOS-07`, `IOS-13`, `IOS-14` |

## The CI build

`.github/workflows/ios-build.yml` runs on every push to `main`, on every pull request that touches `ios/` or `core/`, and by hand from the Actions tab. It:

1. selects Xcode 16.4 (iOS 18.5 SDK) on the `macos-15` runner and installs XcodeGen 2.49.0 from its release zip, checked by SHA-256. Both are pinned in the workflow's `env`; change them there, on purpose;
2. generates the project and builds it for `generic/platform=iOS`, Release, without signing;
3. checks the bundle: bundle id `io.github.kha321z.anchor`, `NSCameraUsageDescription`, `arkit` in `UIRequiredDeviceCapabilities`, an arm64 executable, and no `@rpath` library missing from the bundle;
4. uploads the artifact `Anchor-unsigned-ipa`, kept for 14 days. It is a zip holding `Anchor-<commit>-unsigned.ipa`, where `<commit>` is the branch commit. A pull-request build is that commit merged into the base branch.

A build takes about a minute on the runner. It is free because the repository is public (`PLAN.md` Section 2.2).

The `.ipa` is unsigned on purpose: the sideloading tool signs it with the project Apple account's free development certificate.

## Sideloading from Windows

Use the project Apple account, never a personal one (`PLAN.md` Section 2.2). The tool asks for its password, and Sideloadly is closed source. Turn on two-factor authentication for that account. The iPhone does not need to be signed in to it.

Do not update iOS on the phone during the project. Before updating a tool, check that its release notes cover the phone's iOS version.

### Once per PC

1. Windows 10 or 11, 64-bit.
2. If iTunes or iCloud came from the Microsoft Store, uninstall them. Install both from Apple's website. Sideloadly and AltServer both require the web versions.
3. Install Sideloadly from [sideloadly.io](https://sideloadly.io/) and nowhere else. Version 0.80.0 was the latest on 2026-12-08.

### Once per phone

1. Connect the iPhone by cable, unlock it, and tap **Trust** on the *Trust This Computer?* prompt.
2. After the first install attempt, turn on **Settings > Privacy & Security > Developer Mode**. The phone restarts; confirm when it asks. iOS 16 and later need this. The switch may only appear after the first install attempt.

### Each install

1. Download the `.ipa`. In the pull request's Checks tab, open the `ios-build` run, download `Anchor-unsigned-ipa` and unzip it. Or, from a terminal:

       gh run download <run-id> -n Anchor-unsigned-ipa

2. Connect and unlock the iPhone. Open Sideloadly and pick the phone in **iDevice**.
3. Drag `Anchor-<commit>-unsigned.ipa` onto Sideloadly. Enter the project Apple ID. Leave **Advanced Options** at their defaults: do not change the bundle ID, because every new bundle ID uses up one of the account's App IDs.
4. Click **Start**. Enter the password and the two-factor code when asked. Wait for *Done*.
5. On the first install only: **Settings > General > VPN & Device Management**, tap the project Apple ID, then **Trust**. The phone needs internet for this step.
6. Open ANCHOR. Expected: the start screen shows all three capabilities ticked and the AnchorCore version. Tap **Start AR session**. The camera permission prompt appears, then the overlay shows tracking "normal" and depth "on".
7. Note how many minutes it took from clicking Start to the app opening.

Installing a newer build the same way replaces the app in place. It keeps the same bundle ID and App ID, and normally keeps the app's data.

### Limits of a free Apple account

| Limit | What it means here | Source |
| --- | --- | --- |
| An install works for 7 days | The app stops opening after 7 days. Re-install before each bench or study week | Sideloadly FAQ; AltStore FAQ |
| 3 sideloaded apps active per device | ANCHOR uses one. AltStore, if used, uses another | Sideloadly FAQ; AltStore FAQ |
| 10 App IDs per 7 days | Each new bundle ID uses one. Keep `io.github.kha321z.anchor` fixed and avoid "change bundle ID" or "randomize bundle ID" options | Sideloadly FAQ; AltStore FAQ |
| No bundle ID shared with an App Store app | Ours is unique | Sideloadly FAQ |
| No paid-only capabilities | The app must not rely on push notifications, iCloud, Sign in with Apple or other entitlements that a free account cannot sign | Apple's free provisioning rules |
| No debugger | Use the on-screen overlay and exported logs (`PLAN.md` Section 2.2) | - |

Use one tool per Apple account. Each tool creates its own development certificate and may revoke one made by another, which stops apps signed with the old certificate from opening.

Sideloadly can refresh installs automatically. Its daemon must be running on the PC, and the phone must be plugged in, or on the same Wi-Fi with Wi-Fi sync turned on in iTunes, with its screen on. A manual re-install is simpler and is the documented route.

### Fallbacks

- **AltServer 1.7.4 for Windows plus AltStore Classic 2.3.1** ([faq.altstore.io](https://faq.altstore.io/)). Open source. Needs the web iTunes and iCloud, Wi-Fi sync on in iTunes, and iOS 17.4 or later for AltStore 2.3. First install AltStore to the phone from the AltServer tray icon. Then **Shift**-click the tray icon, choose **Sideload .ipa…** and pick the file. AltStore itself takes one of the three app slots. AltServer 1.7.4 (2026-03-24) fixed apps crashing on launch on iOS 26.4.
- **iloader** ([iloader.app](https://iloader.app/)). Open source. Can import any `.ipa`, and needs iTunes. Use it only if both tools above fail, and record that you did.
- **Paid Apple Developer Program plus TestFlight**: the D3 fallback if free sideloading stops working.

Avoid these:

- **Impactor**: its repository was archived on 2026-12-04.
- **SideStore**: it needs a pairing file and LocalDevVPN, version 0.6.4 and earlier cannot sign in, and 0.7.0-alpha is marked experimental.
- **TrollStore**: it does not support iOS 26.

## Building on a Mac, if one becomes available

    brew install xcodegen
    xcodegen generate --spec ios/project.yml
    open ios/Anchor.xcodeproj

CI pins XcodeGen 2.49.0 and Xcode 16.4. Use the same versions to reproduce a CI build.
