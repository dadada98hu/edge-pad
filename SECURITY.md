# Security & Privacy Policy

## Privacy Architecture

- **Zero Network Calls & Zero Telemetry**: EdgePad makes no outbound network connections, collects no analytics, and runs 100% locally on your Mac.
- **Hardened Runtime & Memory Hardening**: Team-signed builds enable Hardened Runtime (`allow-jit = false`, `disable-library-validation = false`), `ENABLE_DEBUG_DYLIB = NO`, and automatic stack zero-initialization (`CLANG_ENABLE_STACK_ZERO_INIT = YES`). Open-source prebuilt release ZIPs use ad-hoc signing (`-`) so no personal signing identity is embedded.
- **Why Accessibility Permission Is Requested**:
  - EdgePad uses a local `CGEventTap` solely to (1) freeze pointer jitter while you intentionally slide along the trackpad edge (using a pointer-only event mask when Clean Mode is off — zero keyboard interception during normal use), (2) dispatch three-finger middle-clicks, and (3) temporarily block accidental keystrokes/clicks during **Clean Mode** (keyboard & trackpad wipe lock).
  - Keystroke content is **never** logged, stored, or transmitted anywhere.
- **Hardware & Input Fail-Safes**:
  - The `CGEventTap` dynamically switches between a minimal pointer-only mask and the full Clean Mode mask, checks `CGEvent.tapIsEnabled` health, re-enables cleanly on `.tapDisabledByTimeout`, and respects user revocation on `.tapDisabledByUserInput`.
  - A 160 ms per-device watchdog plus 250 ms disconnected-trackpad expiry guarantees pointer movement is always released even if a Bluetooth Magic Trackpad disconnects mid-slide.
  - Clean Mode refuses to start when macOS Secure Event Input (`IsSecureEventInputEnabled()`) is active (e.g., password fields), always retains hard-wired **Press `Esc` 3× within 2 seconds** (with live progress feedback) and layout-independent **`⌘⌥Q`** emergency escape hatches, enforces an independent tap-level wall-clock deadline, and automatically unlocks on display sleep, system sleep, or fast-user-switch resignation.

## Reporting a Vulnerability

If you discover a security or stability issue (e.g., cursor lockup, event tap hang, or privilege boundary bug), please open a private security advisory on GitHub or file a minimal reproduction issue.
