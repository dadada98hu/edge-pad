<div align="center">

<img src="docs/assets/app-icon.png" width="88" alt="EdgePad Icon" />

# EdgePad

Slide the edges of your Mac trackpad for brightness and volume, tap corners for media controls, and see a subtle pill HUD right below the notch.

[![CI](https://github.com/dadada98hu/edge-pad/actions/workflows/ci.yml/badge.svg)](https://github.com/dadada98hu/edge-pad/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue?style=flat-square)](LICENSE)
[![macOS 15+](https://img.shields.io/badge/macOS-15%2B-0ea5e9?style=flat-square)](#install)
[![8 Languages](https://img.shields.io/badge/Languages-8-8b5cf6?style=flat-square)](#localization)

[English](README.md) · [简体中文](README.zh-CN.md)

<br />

<img src="docs/assets/hero-preview.png" width="100%" alt="EdgePad Control Center and Pill HUD" />

</div>

---

## Why I built this

I wanted to slide along the left and right edges of my MacBook trackpad to change brightness and volume without installing a 25-in-1 closed-source suite, and without my palm accidentally muting music every time I typed.

EdgePad is a small Swift 6 menu bar app with zero third-party dependencies. It includes a live proportional trackpad view in Settings so you can actually see your edge bands, corner hitboxes, and raw finger contacts while tuning sensitivity.

## What it does

- **Left & right edge slides**: Map either edge to display brightness, system volume, smooth scroll, or off. Includes sensitivity, deadzone, and invert controls.
- **Corner taps**: Single or double tap any of the 4 corners for play/pause, mute, next/previous track, Keep Awake, Clean Mode, or quick screen dim. Bottom corners stay off by default to avoid palm hits.
- **Floating pill HUD**: Non-activating `NSPanel` sitting under the menu bar / notch, visible over full-screen Spaces. Uses native Liquid Glass on macOS 26+ and frosted material on macOS 15.
- **Small extras I actually use**: Optional 3-finger tap for middle-click, timed Keep Awake (`IOPMAssertion`), Clean Mode keyboard/trackpad wipe lock (press `Esc` 3× or `⌘⌥Q` to exit), and per-app auto-pause for games or drawing apps.

## How it avoids misfires

All gesture state lives in [`Packages/EdgePadCore`](Packages/EdgePadCore) (pure `Foundation`, tested without AppKit):

1. **Origin lock**: A gesture only arms if the finger *starts* inside the edge strip. Swiping from the middle toward the edge is always ignored.
2. **Direction check**: Past the deadzone (`0.024` default), movement must be clearly vertical (`|Δy| >= |Δx| * 1.35`). Drifting inward cancels immediately and hands back normal cursor movement.
3. **Palm & Touch Bar filtering**: Large palm contacts are dropped, adding a second finger mid-slide cancels edge control, and elongated Touch Bar digitizers are filtered out by sensor aspect ratio.
4. **120Hz hot path**: Early builds hit a `SIGBUS` stack overflow at 120Hz from closure reabstraction thunks inside `OSAllocatedUnfairLock`. Switching to a weak-reference protocol router fixed it (covered by a 10,000-frame constant-stack test in `EdgePadMacTests`).
5. **Cursor watchdog**: If macOS drops a touch-up frame, a 160ms watchdog unfreezes the pointer automatically so the cursor cannot get stuck.

```mermaid
flowchart LR
  HID["MultitouchTrackpadMonitor\n(120Hz HID · Touch Bar Filtered)"] --> Tap["CursorFreezeEventTap\n(Cursor Freeze + 160ms Watchdog)"]
  HID --> Core["EdgePadCore FSM\n(Origin Lock · Direction Gate · Palm Filter)"]
  Core --> Coord["EdgePadCoordinator"]
  Coord --> Audio["CoreAudio Volume"]
  Coord --> Bright["DisplayServices / CoreBrightness / HID"]
  Coord --> Media["HID Media · Keep Awake · Clean Mode"]
  Coord --> HUD["Floating Pill HUD"]
```

## Install

### Homebrew (Apple Silicon · macOS 15+)

```bash
brew install --cask dadada98hu/tap/edge-pad
xattr -dr com.apple.quarantine /Applications/EdgePad.app
```

### Build from source (no paid Apple Developer account needed)

Requires macOS 15+ and Xcode 16.2+ (Swift 6):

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

Or grab `EdgePad-v*.zip` from [Releases](https://github.com/dadada98hu/edge-pad/releases), move `EdgePad.app` to `/Applications/`, and run the `xattr` command above once.

## Permissions & trade-offs

- **Accessibility permission**: Required for `CGEventTap` to freeze cursor movement during edge slides, emit 3-finger middle-clicks, and block input during Clean Mode. No keystrokes are ever logged, and the app makes zero network requests. See [SECURITY.md](SECURITY.md).
- **Ad-hoc signing**: Prebuilt release ZIPs are ad-hoc signed rather than notarized with a personal Apple ID, which is why Gatekeeper needs the one-time `xattr` command (or you can build locally).
- **External displays**: Built-in Mac displays get smooth continuous brightness via `DisplayServices` / `CoreBrightness`; external monitors currently fall back to stepped HID brightness keys rather than DDC/CI.

## Localization

Ships with native `.xcstrings` catalogs in 8 languages: English, Simplified Chinese, Traditional Chinese, Japanese, Korean, German, French, and Spanish (CI checks 100% key coverage across all 8).

## Contributing & License

Bug reports (especially external Magic Trackpad quirks) and PRs are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md).

Licensed under [MIT](LICENSE).
