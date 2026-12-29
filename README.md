<div align="center">

<img src="docs/assets/app-icon.png" width="84" alt="EdgePad Icon" />

# EdgePad

**Slide the left and right edges of your Mac trackpad for brightness and volume. Zero third-party dependencies, zero telemetry.**

[![CI](https://github.com/dadada98hu/edge-pad/actions/workflows/ci.yml/badge.svg)](https://github.com/dadada98hu/edge-pad/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/dadada98hu/edge-pad?style=flat-square&color=0ea5e9)](https://github.com/dadada98hu/edge-pad/releases)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue?style=flat-square)](LICENSE)
[![macOS 15+](https://img.shields.io/badge/macOS-15%2B%20Apple%20Silicon-111827?style=flat-square)](#install-in-10-seconds)
[![8 Languages](https://img.shields.io/badge/Languages-8-8b5cf6?style=flat-square)](#localization--license)

[Website](https://dadada98hu.github.io/edge-pad/) · [English](README.md) · [简体中文](README.zh-CN.md)

<br />

<img src="docs/assets/hero-preview.png" width="100%" alt="EdgePad Control Center, Live Trackpad Visualizer, and Notch-Aware Pill HUD" />

</div>

---

## Install in 10 seconds

```bash
brew install --cask dadada98hu/tap/edge-pad
xattr -dr com.apple.quarantine /Applications/EdgePad.app
```

> **Why the `xattr` line?** Prebuilt open-source archives (`v1.2.3+`, metadata-free ZIPs with no `__MACOSX` clutter) are **ad-hoc signed** (no personal Apple Developer ID attached) to stay 100% transparent and free. You can also [build locally from source](#build-from-source) with zero paid Apple account.

Or grab `EdgePad-v*.zip` from [Releases](https://github.com/dadada98hu/edge-pad/releases), drag `EdgePad.app` to `/Applications/`, and run the `xattr` command once.

---

## Why EdgePad?

Most trackpad utilities bundle 25+ window, hotkey, and macro modules behind a closed-source license—or let your palm mute music mid-sentence.

EdgePad does one job cleanly in native **Swift 6**, stays out of your way in the menu bar, and includes a live proportional trackpad monitor in Settings so you can *see* your finger contacts, palm rejections, and edge strips while tuning sensitivity.

| | EdgePad | Heavy all-in-one suites |
| :--- | :--- | :--- |
| **License & Price** | **MIT Open Source · Free** | Paid / closed-source |
| **Dependencies & Telemetry** | **0 third-party deps · 0 network requests** | External frameworks / license checks |
| **Keyboard Interception** | **Pointer-only mask during daily use** | Often requests broad input hooks |
| **Live Contact Visualizer** | Built-in proportional view (0 wakeups when closed) | Trial-and-error sliders |
| **HUD Craft** | Notch-aware pill (native Liquid Glass on macOS 26+, frosted on macOS 15) | Legacy overlays |
| **Core FSM Tests** | Pure `Foundation` package (20/20 tests on Linux Swift 6 CI) | Platform-coupled |

---

## What it does

- **Left & right edge slides**: Bind either edge to display brightness, system volume, precision scroll, or off, with independent sensitivity, deadzone, invert toggles, and crisp direct Taptic Engine mechanical detents (with adjustable intensity and automatic system fallback). Unmuting from 0% restores an audible step automatically, including on USB DACs without a hardware mute bit.
- **Corner taps**: Single- or double-tap any corner for play/pause, mute, next/previous track, Keep Awake, Clean Mode, or quick screen dim (bottom corners stay off by default to prevent palm hits).
- **Notch-aware pill HUD**: Non-activating `NSPanel` (`safeAreaInsets.top` aware) visible over full-screen Spaces, automatically switching to opaque high-contrast surfaces under Reduce Transparency or Increase Contrast.
- **Quiet daily extras**: Optional 3-finger middle-click, kernel-timed Keep Awake (`IOPMAssertion`), 60s Clean Mode keyboard/trackpad wipe lock (monotonic `CACurrentMediaTime()` countdown, press `Esc` 3× within 2s or layout-independent `⌘⌥Q` to exit; auto-unlocks on sleep/lock), per-app auto-pause, cold-start-safe macOS Shortcuts (`AppIntents`), and targeted `⌘Z` Undo.

---

## How it avoids misfires

All gesture logic lives in [`Packages/EdgePadCore`](Packages/EdgePadCore) (pure `Foundation`, zero AppKit):

1. **Origin lock**: Only arms when a single finger *starts* inside the edge strip. Swiping outward from the center is always ignored, and corner-drag or cross-corner transitions never trigger ghost double-taps.
2. **Vertical direction gate**: Past the deadzone (`0.024` default), motion must stay clearly vertical (`|Δy| >= |Δx| * 1.35`). Drifting inward cancels immediately and hands back normal cursor movement.
3. **Palm, Touch Bar & Magic Mouse filtering**: Oversized palm contacts and mid-slide second fingers cancel cleanly (without resurrecting 3-finger taps after drags or 4-to-3 lifts); Touch Bar and Magic Mouse digitizers are filtered out by physical dimensions and aspect ratio (`1.0...3.0`). External Magic Trackpad hotplug uses IOKit (`IONotificationPortCreate`) without triggering an Input Monitoring prompt.
4. **Constant-stack 120Hz hot path & serialized transitions**: Early builds hit a `SIGBUS` stack overflow at 120Hz from closure reabstraction thunks inside `OSAllocatedUnfairLock`. Replacing it with a weak-reference protocol router kept stack depth constant across a 10,000-frame regression test in `EdgePadMacTests`, and single-lock bridge serialization keeps app-exclusion and Clean Mode transitions free of stuck pointers or open scroll streams. Gesture outputs and visualizer telemetry travel on separate streams so closing Settings leaves zero main-thread visualizer wakeups.
5. **160ms pointer watchdog**: Automatically unfreezes the pointer if a touch-up frame drops or an external Bluetooth trackpad disconnects mid-slide (250ms device expiry).

```mermaid
flowchart LR
  HID["MultitouchTrackpadMonitor\n(120Hz HID · Touch Bar Filtered)"] --> Tap["CursorFreezeEventTap\n(Pointer Mask + 160ms Watchdog)"]
  HID --> Core["EdgePadCore FSM\n(Origin · Direction · Palm)"]
  Core --> Coord["EdgePadCoordinator"]
  Coord --> Sys["CoreAudio · DisplayServices · HID Media"]
  Coord --> HUD["Notch-Aware Pill HUD"]
```

---

## Build from source

Requires macOS 15+ (Apple silicon) and Xcode 26+ (Swift 6). No paid Apple Developer account needed:

```bash
git clone https://github.com/dadada98hu/edge-pad.git
cd edge-pad

./scripts/run_tests.sh
./scripts/build_mac_app.sh --install --launch
```

To sign with your own Apple Developer team instead of ad-hoc:

```bash
DEVELOPMENT_TEAM=YOUR_TEAM_ID ./scripts/build_mac_app.sh --install --launch
```

---

## Permissions & honest caveats

- **Accessibility permission**: Used solely by `CGEventTap` to hold the pointer steady during edge slides (pointer-only event mask during normal use—zero keyboard interception unless Clean Mode is active), emit 3-finger middle-clicks, and lock input during Clean Mode. Zero keystroke logging, zero network requests. See [SECURITY.md](SECURITY.md) and [APPLE_AUDIT_REPORT.md](docs/APPLE_AUDIT_REPORT.md).
- **External displays**: Built-in Mac displays get smooth continuous brightness via `DisplayServices` / `CoreBrightness`; third-party external monitors currently fall back to stepped HID brightness keys (DDC/CI tracked in [#2](https://github.com/dadada98hu/edge-pad/issues/2)).
- **External Magic Trackpad**: Collecting Bluetooth / USB-C Magic Trackpad 2 & 3 hardware reports in [#3](https://github.com/dadada98hu/edge-pad/issues/3).

## Localization & License

Ships with native `.xcstrings` catalogs in 8 languages: English, 简体中文, 繁體中文, 日本語, 한국어, Deutsch, Français, and Español (CI verifies 100% key coverage across all 8).

Bug reports and PRs welcome ([CONTRIBUTING.md](CONTRIBUTING.md)). Licensed under [MIT](LICENSE).
