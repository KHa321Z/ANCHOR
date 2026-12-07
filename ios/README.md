# ios/

The ANCHOR iPhone app. Target: iOS 17, iPhone 13 Pro Max (D2). Lane: IOS. Owner: H-APP.

The Xcode project is generated from `project.yml` with [XcodeGen](https://github.com/yonaskolb/XcodeGen) and is never committed. There is no Mac (D3), so the app is built by macOS CI and sideloaded from Windows.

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

## Getting a build onto the phone

1. Every push to `main` and every pull request that touches `ios/` or `core/` runs `.github/workflows/ios-build.yml`. It can also be started by hand from the Actions tab.
2. Open the run, download the `Anchor-unsigned-ipa` artifact and unzip it to get `Anchor-<commit>-unsigned.ipa`.
3. Sideload it from Windows with the project Apple account, not a personal one (`PLAN.md` Section 2.2). An install lasts 7 days. Record the tool, its version, the iOS version and the minutes per build and per install in `docs/hardware.md` (`HW-04`).

## Building on a Mac, if one becomes available

    brew install xcodegen
    xcodegen generate --spec ios/project.yml
    open ios/Anchor.xcodeproj
