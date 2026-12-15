<div align="center">

<img src="docs/assets/app-icon.png" width="96" alt="EdgePad App Icon" />

# EdgePad

**A transparent, zero-dependency native macOS trackpad edge-gesture & light-utility menu bar app — built with Swift 6 strict concurrency.**

[![CI](https://github.com/dadada98hu/edge-pad/actions/workflows/ci.yml/badge.svg)](https://github.com/dadada98hu/edge-pad/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue?style=flat-square)](LICENSE)
[![macOS 15+](https://img.shields.io/badge/macOS-15%2B%20(Liquid%20Glass%20on%2026%2B)-0ea5e9?style=flat-square)](#build--install)
[![Swift 6](https://img.shields.io/badge/Swift-6%20Strict%20Concurrency-f97316?style=flat-square)](Packages/EdgePadCore/Package.swift)
[![8 Languages](https://img.shields.io/badge/Languages-8%20(EN%20%7C%20ZH%20%7C%20JA%20%7C%20KO%20%7C%20DE%20%7C%20FR%20%7C%20ES)-8b5cf6?style=flat-square)](Sources/Resources/Localizable.xcstrings)
[![Zero Dependencies](https://img.shields.io/badge/Dependencies-Zero-22c55e?style=flat-square)](#architecture)

[English](README.md) · [简体中文](README.zh-CN.md)

<br />

<img src="docs/assets/hero-preview.png" width="100%" alt="EdgePad v1.1 Control Center & Floating Pill HUD" />

</div>

---

## Why EdgePad?

Most trackpad enhancers bundle 20+ opaque utilities, heavy background daemons, or unpredictable gestures that misfire whenever your palm brushes the trackpad.

**EdgePad** focuses on the essentials with **white-box transparency** and **hardware-grade reliability**:

- **Slide along the trackpad edges** to smoothly adjust **display brightness**, **system volume**, or **page scroll** — with a crisp **floating pill HUD** tucked neatly below the notch/menu bar (native Liquid Glass on macOS 26+, frosted material on macOS 15).
- **Tap trackpad corners** (single or double tap) for play/pause, mute, next/previous track, Keep Awake, Clean Mode, or Lock Screen.
- **See every touch in real time** inside the built-in proportional Trackpad Visualizer — watch edge bands, corner zones, live finger positions, and finite-state transitions (`Idle → Edge Armed → Sliding / Disarmed`) with zero guesswork.
- **Zero third-party dependencies, zero network calls, zero telemetry.**

---

## Feature Overview

| Module | Default Behavior | Configurable Options |
| :--- | :--- | :--- |
| **Left Edge Slide** | Built-in display brightness | Brightness / Volume / Scroll / Off; sensitivity, dead-zone, invert |
| **Right Edge Slide** | System output volume | Volume / Brightness / Scroll / Off; sensitivity, dead-zone, invert |
| **Top-Left Corner** | Double-tap: Play / Pause | Single / Double tap / Off; 8 assignable actions |
| **Top-Right Corner** | Double-tap: Toggle Mute | Single / Double tap / Off; 8 assignable actions |
| **Bottom Corners** | Off by default (palm safety) | Single / Double tap / Off; Prev/Next track, Keep Awake, Clean Mode, Lock |
| **3-Finger Tap** | Middle-click (opt-in) | Toggle on/off with dedicated timing & movement tolerance |
| **Floating Pill HUD** | Below notch / menu bar | Non-activating `NSPanel`, visible over full-screen Spaces, VoiceOver summary |
| **Keep Awake & Clean Mode** | Menu bar & corner triggers | Timed wake assertions (30m / 1h / 2h / ∞); wipe-lock with 2s `Esc` escape hatch |
| **Per-App Auto-Pause** | Auto-yield in excluded apps | Pick running apps (games, CAD, drawing) to auto-pause gestures when active |
| **Launch at Login** | `SMAppService.mainApp` | Native macOS login item (silent background launch vs. interactive window open) |

---

## Anti-Misfire Engineering (`EdgePadCore`)

All gesture logic lives in a pure-Swift 6 package ([`Packages/EdgePadCore`](Packages/EdgePadCore)) with **zero AppKit dependencies** and deterministic unit + stress tests:

1. **Origin Lock**: Edge gestures only arm when a single finger *starts* inside the left/right edge band. Sliding from the center toward the edge never triggers accidentally.
2. **Directional Gate**: Once past the dead zone (default `0.025`), vertical intent must satisfy `|Δy| >= |Δx| * 1.35`; drifting inward immediately disarms and returns normal pointer movement.
3. **Palm & Multi-Finger Protection**: Large palm contacts (`size > maxPalmSize`) are ignored; introducing a second finger mid-slide cancels edge control and releases the cursor.
4. **Touch Bar Filtering**: Automatically ignores elongated Touch Bar digitizers (`aspect ratio > 4.5`) and binds strictly to real built-in or external Magic Trackpads.
5. **120Hz Constant-Stack & Zero-Allocation Hot Path**: Verified with a 10,000-frame constant-stack stress test and malformed `NaN/Inf` sensor rejection tests to eliminate stack overflow (`SIGBUS`) and callback heap churn.

---

## Architecture

```mermaid
flowchart LR
  HID["MultitouchTrackpadMonitor\n(120Hz HID · Touch Bar Filtered)"] --> Tap["CursorFreezeEventTap\n(Atomic Cursor Freeze + 160ms Watchdog)"]
  HID --> Core["EdgePadCore FSM\n(Origin Lock · Direction Gate · Palm Filter)"]
  Core --> Coord["EdgePadCoordinator\n(@MainActor @Observable)"]
  Coord --> Audio["SystemAudioController\n(CoreAudio Continuous Volume)"]
  Coord --> Bright["SystemBrightnessController\n(DisplayServices -> CoreBrightness -> HID)"]
  Coord --> Media["MediaKeyDispatcher & Utilities\n(HID Media · Keep Awake · Clean Mode)"]
  Coord --> HUD["FloatingHUDPanelController\n(Notch-Aware Liquid Glass Pill HUD)"]
```

---

## Build & Install

### Option 1: Homebrew Cask (Fastest · Apple Silicon · macOS 15.0+)

```bash
brew install --cask dadada98hu/tap/edge-pad
```

Because open-source releases are **ad-hoc signed** (not notarized with a personal Apple ID), if macOS Gatekeeper prompts on first launch, run once:
```bash
xattr -dr com.apple.quarantine /Applications/EdgePad.app
```

### Option 2: Build from Source (No Paid Apple Developer Account Needed)

Requires **macOS 15.0+** (macOS 26+ enables native Liquid Glass HUD) and **Xcode 16.2+ / Swift 6.0+**.

```bash
git clone https://github.com/dadada98hu/edge-pad.git
cd edge-pad

# Run pure-Swift Core tests + macOS App tests
./scripts/run_tests.sh

# Build Release app (ad-hoc signed by default) and install to /Applications/EdgePad.app
./scripts/build_mac_app.sh --install --launch
```

If you have your own Apple Developer Team ID and want to sign with it:

```bash
DEVELOPMENT_TEAM=YOUR_TEAM_ID ./scripts/build_mac_app.sh --install --launch
```

### Option 3: Prebuilt Release ZIP
Download `EdgePad-v*.zip` from [GitHub Releases](https://github.com/dadada98hu/edge-pad/releases), drag `EdgePad.app` to `/Applications/`, clear quarantine (`xattr -dr com.apple.quarantine /Applications/EdgePad.app`), and grant **Accessibility** in **System Settings → Privacy & Security → Accessibility**.

---

## Global Localization (8 World Languages)

EdgePad ships native Apple String Catalogs (`.xcstrings`) across **8 world languages** (`en`, `zh-Hans`, `zh-Hant`, `ja`, `ko`, `de`, `fr`, `es`) with automated CI verification across all 207 localized strings (1,656 entries). macOS automatically selects your system language.

---

## Privacy & Safety

- **Zero network requests**, **zero analytics**, **zero keystroke logging**.
- Hardened Runtime enabled (`allow-jit = false`, `disable-library-validation = false`).
- Fail-safe cursor watchdog (`160 ms`) + Clean Mode emergency exit (**hold `Esc` for 2 seconds**).
- Read [SECURITY.md](SECURITY.md) for the full permission boundary breakdown.

---

## Contributing

Contributions, bug reports, and trackpad hardware compatibility notes are warmly welcome! See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE)
