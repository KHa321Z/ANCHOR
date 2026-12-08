# ADR-HW-04: Build in CI unsigned, sideload from Windows with Sideloadly

Status: proposed
Date: 2026-12-08
Task: HW-04

## Context

The team has no Mac (`PLAN.md` D3). An iOS app can only be compiled by Xcode on macOS, and installed on a phone only once it is signed. D3 chose, for now, to build on the public repository's free GitHub macOS runners and sideload from Windows with a free Apple account. The paid Apple Developer Program, with TestFlight, is the fallback (`PLAN.md` Section 2.2). `HW-04` proves the route on the iPhone 13 Pro Max (D2) before `IOS-01` and every later iOS task depend on it.

The sideloading tools are unofficial. They log in to Apple's developer services as Xcode would, and Apple's server-side changes have broken several of them in 2026. The facts below were read from each tool's own pages on 2026-12-08.

## Options

### Build

1. **GitHub `macos-15` runner, unsigned Release build, versions pinned.** Free on a public repository. About one minute per build. Xcode 16.4 and XcodeGen 2.49.0 are pinned, so a runner-image update cannot change the build without a commit. No signing secrets in CI.
2. **CI build signed with a paid certificate, delivered by TestFlight.** Needs the paid programme and signing secrets in the repository settings. The install path is the most reliable, with 90-day builds.
3. **Rented cloud Mac.** Costs money, and the phone cannot be plugged in to it.

### Install from Windows with a free account

| Tool | Version on 2026-12-08 | For | Against |
| --- | --- | --- | --- |
| Sideloadly | 0.80.0 (changelog gives no date) | One step from PC to phone, any `.ipa`. States support for iOS 7 to 27+. Optional auto-refresh over USB or Wi-Fi | Closed source, and it sees the Apple ID password. Needs the web iTunes and iCloud |
| AltServer for Windows, plus AltStore Classic | AltServer 1.7.4 (2026-03-24); AltStore 2.3.1 (2026-10-21) | Open source. Installs any `.ipa` through **Sideload .ipa…**. Fixed crashes on iOS 26.4 | AltStore takes one of the three app slots. AltStore 2.3 needs iOS 17.4+. Two parts to keep working |
| iloader | 2.4.4 (05 Dec, year inferred) | Open source. Imports any `.ipa` | Built mainly to install SideStore. Its pages state no free-account or iOS 26 support |
| Impactor | 2.7.3 | - | Repository archived on 2026-12-04 |
| SideStore | 0.7.0-alpha (experimental) | Refreshes on the phone, no PC needed | Needs a pairing file and LocalDevVPN. Sign-in broke in 0.6.4 and earlier |

Every free-account route has the same limits from Apple: an install works for 7 days, 3 sideloaded apps can be active on a device, and an account can register 10 App IDs per 7 days.

## Decision

Build with option 1. Install with Sideloadly 0.80.0 and the project Apple account, following `ios/README.md`. If Sideloadly fails on the phone's iOS version, use AltServer's **Sideload .ipa…**. If free sideloading stops working, move to the paid programme and TestFlight (D3).

This stays proposed until a person has installed a CI build on the iPhone 13 Pro Max and filled in the results below.

## Tested results

To be filled in by the person who does the install.

| Item | Result |
| --- | --- |
| Date | |
| Windows version | |
| Tool and version | |
| iTunes and iCloud versions, and that they came from Apple's website | |
| iOS version on the iPhone 13 Pro Max | |
| Build installed (commit, `ios-build` run link) | |
| Minutes per CI build | About 1 (runs 47925769301: 39 s; 47929837423: 64 s; queue 3 to 4 s) |
| Minutes per install, first time (Start to app open, including Developer Mode and Trust) | |
| Minutes per install, re-install | |
| App opens; capabilities ticked; camera prompt; tracking "normal"; depth "on" | |
| Bundle ID after install (did the tool change it?) | |
| What failed, if anything | |

## Consequences

- No Mac is needed to ship a build. Each change costs one CI run of about a minute, and an install by a person at a Windows PC with the phone.
- Installs expire after 7 days. Re-install before each bench or study week (`PLAN.md` Section 2.2) and keep the bundle ID fixed, so re-installs use no new App IDs.
- No debugger and no Instruments. The app's overlay, benchmark screen and exported logs replace them.
- The app cannot use capabilities that need a paid account to sign, such as push notifications, iCloud or Sign in with Apple. Any task that needs one must first move the project to the paid programme.
- The project Apple account's password is typed into a closed-source tool. That is why the account is made for the project and is never a personal one.
- CI builds against the iOS 18.5 SDK. Apps built that way still run on later iOS versions. Moving to Xcode 26 and the iOS 26 SDK is a one-line change in the workflow; make it in its own pull request when a task needs an iOS 26 API.
- Revisit this decision if a tool stops supporting the phone's iOS version, if Apple changes free provisioning, and before the study. Check the paid route again at that point too (`PLAN.md` Section 2.2).
