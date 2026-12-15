# Security & Privacy Policy

## Privacy Architecture

- **Zero Network Calls & Zero Telemetry**: EdgePad makes no outbound network connections, collects no analytics, and runs 100% locally on your Mac.
- **Hardened Runtime**: Built with Hardened Runtime enabled (`allow-jit = false`, `disable-library-validation = false`) and `ENABLE_DEBUG_DYLIB = NO`.
- **Why Accessibility Permission Is Requested**:
  - EdgePad uses a local `CGEventTap` solely to (1) freeze pointer jitter while you intentionally slide along the trackpad edge, (2) dispatch three-finger middle-clicks, and (3) temporarily block accidental keystrokes/clicks during **Clean Mode** (keyboard & trackpad wipe lock).
  - Keystroke content is **never** logged, stored, or transmitted anywhere.
- **Hardware Fail-Safes**:
  - The `CGEventTap` automatically re-enables itself if macOS temporarily disables it on timeout.
  - A 160 ms watchdog guarantees pointer movement is always released even if a touch-up frame is missed.
  - Clean Mode always retains a hard-wired **Hold `Esc` for 2 seconds** emergency escape hatch.

## Reporting a Vulnerability

If you discover a security or stability issue (e.g., cursor lockup, event tap hang, or privilege boundary bug), please open a private security advisory on GitHub or file a minimal reproduction issue.
