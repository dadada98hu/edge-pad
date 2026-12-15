# Contributing to EdgePad

Thank you for helping make macOS trackpad gestures fast, transparent, and rock-solid!

## Development Setup

- **macOS 15.0+** (macOS 26+ enables native Liquid Glass HUD styling and `.icon` compilation)
- **Xcode 26+ / Swift 6.0+** (Xcode 16.2+ builds `EdgePadCore` via SwiftPM)
- Optional: [`xcodegen`](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`) if you modify `project.yml`

## Project Layout

- `Packages/EdgePadCore/`: Pure Swift 6 finite-state gesture engine with zero AppKit or private framework dependencies. Any gesture recognition, palm rejection, dead-zone, or corner-tap changes belong here with deterministic unit tests in `Packages/EdgePadCore/Tests/EdgePadCoreTests/`.
- `Sources/Services/`: macOS hardware & OS integration (`MultitouchTrackpadMonitor`, `CursorFreezeEventTap`, `SystemAudioController`, `SystemBrightnessController`, `MediaKeyDispatcher`, `SystemUtilitiesController`).
- `Sources/HUD/`: Non-activating notch-aware floating pill HUD (`FloatingHUDPanelController`, `PillHUDView`).
- `Sources/Features/` & `Sources/App/`: Single-window SwiftUI control center, real-time trackpad visualizer, and menu bar extra.

## Running Tests & Building Locally

```bash
# 1. Fast pure-Swift state-machine tests (~1s)
cd Packages/EdgePadCore && swift test

# 2. Full Core + macOS App test suite
./scripts/run_tests.sh

# 3. Release build (ad-hoc signed by default; no paid Apple Developer account needed)
./scripts/build_mac_app.sh

# 4. Build, install to /Applications/EdgePad.app, and launch
./scripts/build_mac_app.sh --install --launch
```

## Pull Request Checklist

- [ ] `swift test` in `Packages/EdgePadCore` passes with zero warnings or failures.
- [ ] `./scripts/run_tests.sh` passes locally on macOS.
- [ ] Zero third-party runtime dependencies added.
- [ ] No personal Apple Team IDs, signing identities, or local machine paths committed.
- [ ] Maintain Swift 6 strict concurrency (`SWIFT_STRICT_CONCURRENCY: complete`) and zero heap allocations on the 120Hz HID callback hot path.
