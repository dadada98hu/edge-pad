# Changelog

## 1.2.4 (Build 10) - 2026-12-29
- **Crisp Mechanical Detent Haptics (`TrackpadHapticEngine`)**: Upgraded edge-slide and action feedback to drive Force Touch trackpad Taptic Engines directly with short, tone-free Gaussian impulses across three distinct tactile tiers — subtle slide-engage catch, crisp mechanical 1/16th notch clicks (rate-limited to prevent rapid-slide buzzing), and firm 0% / 100% end-stop and action detents — with seamless automatic fallback to `NSHapticFeedbackManager` whenever direct actuation is unavailable.
- **Multi-Trackpad Targeting & Adjustable Intensity**: Targets the exact trackpad currently receiving touches (built-in MacBook trackpad or external Magic Trackpad), reopens actuators cleanly across sleep/wake and hotplug events, adds a **Haptic Intensity** (`20%–100%`, default `75%`) slider with release preview under Fine-Tuning, and surfaces the active haptic actuator state in Diagnostics.
- **Backwards-Compatible Persistence & Regression Coverage**: Added backwards-compatible `EdgePadConfiguration` decoding so existing v1.2.x settings migrate cleanly without resetting bindings, localized all new strings across 8 languages, and expanded `EdgePadCore` (20/20) and `EdgePadMacTests` (11/11) with migration, detent tracker, throttle gate, and multi-pad targeting tests.

## 1.2.3 (Build 9) - 2026-12-27
- **Clean ZIP Packaging (`scripts/build_mac_app.sh`)**: Replaced `--sequesterRsrc` with `COPYFILE_DISABLE=1 ditto -c -k --norsrc --keepParent` after stripping extended attributes (`xattr -cr`) and re-signing ad-hoc, eliminating ghost `__MACOSX/` metadata entries from release archives so strict artifact and signature audits pass cleanly.
- **Zero-Path-Leak Release Builds**: Added Swift and Clang `-file-prefix-map` / `-debug-prefix-map` path remapping flags during `xcodebuild` so local developer workspace paths cannot leak into Release binaries.
- **Documentation Refresh**: Updated English and Simplified Chinese READMEs with a quick-install hero, comparison table, and up-to-date architecture and reliability notes.

## 1.2.2 (Build 8) - 2026-12-27
- **Gesture State Machine Reliability (`EdgePadCore`)**: Prevented 3-finger tap resurrection after quick drags or 4-to-3 lift transitions, closed corner-drag and cross-corner ghost double-taps across all single-touch disarm paths, emitted `.edgeSlideEnded` on mid-slide disable, and guarded against non-finite floats and backward timestamp jumps.
- **Concurrency, Cursor & Audio Hardening (`EdgePad-macOS`)**: Serialized `GestureRuntimeBridge` freeze/output emissions under a single lock so app-exclusion and Clean Mode transitions can never leak an open scroll stream or re-freeze the cursor; cleared orphaned `suppressedLeftMouseDown` flags in `CursorFreezeEventTap`; restored audible `1/16` volume when unmuting from `0%` (including USB DACs without a hardware mute bit) while preserving user volume on transient read errors.
- **Clean Mode, Shortcuts, Undo & Localization**: Switched Clean Mode countdown to monotonic `CACurrentMediaTime()` with exact per-keypress Esc 2.0s sliding-window HUD sync; wired cold-start idempotent `coordinator.start()` across all 3 macOS Shortcuts (`AppIntents`); made exclusion list undo/redo targeted with `[weak undoManager]` (no retain cycle); refreshed diagnostics snapshot on open/copy; polished French (`Contacts %lld`) and German (`du` / `Scrollen`) strings.
- **Regression Coverage**: Expanded `EdgePadCore` (19/19) and `EdgePadAppTests` with 1,200-frame concurrent pause stress tests, ghost double-tap, audio unmute, Esc sliding window, and cold-start Shortcut tests.

## 1.2.1 (Build 7) - 2026-12-16
- Fixed an ambiguous `String(localized:bundle:)` Linux compatibility shim overload in `EdgePadCore` so `swift test` passes cleanly on Linux Swift 6 CI containers (`664bd82`).
- Added Contributor Covenant `CODE_OF_CONDUCT.md` and upgraded `.github/ISSUE_TEMPLATE` to structured YAML Issue Forms (`bug_report.yml`, `feature_request.yml`, `config.yml`).
- Cut a clean, green-CI `v1.2.1` release archive and synchronized the official Homebrew Cask.

## 1.2.0 (Build 6) - 2026-12-16
Comprehensive upgrade following a multi-track audit against official Apple Developer Documentation (macOS HIG, Accessibility, Swift 6 / SwiftUI 27, CoreAudio / IOKit / CoreGraphics / AppIntents, Security & Privacy TN3181/TN3183, and Apple Style Guide).

### Hardware, Concurrency & Safety Fixes
- **EventTap Least-Privilege & Security (`CursorFreezeEventTap`)**:
  - Eliminated double-lock TOCTOU race via unified single-lock `evaluateEvent(...)`.
  - Dynamically switches between a pointer-only event mask during normal use (zero keyboard interception) and a full mask (including `otherMouseDragged` & media keys) only during Clean Mode.
  - Added `IsSecureEventInputEnabled()` pre-flight guard before starting Clean Mode, international layout-independent `⌘⌥Q` detection via `keyboardGetUnicodeString`, `2.0s` Esc triple-press progress feedback (`1/3`, `2/3`), synthetic-event magic tagging, `CGEvent.tapIsEnabled` health checks, respectful handling of `.tapDisabledByUserInput`, and nonisolated RAII `EventTapRegistrationBox` cleanup (eliminating potential deinit use-after-free).
- **Multi-Trackpad & Hotplug Reliability (`MultitouchTrackpadMonitor`)**:
  - Added `250ms` stale-device freeze expiry so disconnecting an external Bluetooth Magic Trackpad mid-slide can never leave the pointer frozen.
  - Replaced manual-only refresh with native IOKit `IONotificationPortCreate` + `IOServiceAddMatchingNotification("AppleMultitouchDevice")` hotplug detection (zero extra Input Monitoring TCC prompt), plus display-wake and fast-user-switch handling.
  - Tightened `isValidTrackpadSurface` aspect ratio (`1.0...3.0`) and physical thresholds (`>= 7500 × 4500`) to reject Magic Mouse alongside Touch Bar.
  - Split lossless `.unbounded` gesture output stream from `.bufferingNewest(1)` visualizer telemetry so closing/backgrounding the window produces zero main-thread visualizer wakeups.
- **Audio, Brightness & Power (`SystemAudioController`, `SystemBrightnessController`, `SystemUtilitiesController`)**:
  - Verified both `AudioObjectHasProperty` and `AudioObjectIsPropertySettable` with `preferredStereoChannels`, cached output device metadata with live `AudioObjectAddPropertyListenerBlock` updates (cutting 120Hz IPC calls by ~78%), fixed muted upward-slide unmute, and capped HID step dispatch to `<= 4/frame`.
  - Gated Tier 2 `CoreBrightness` on active awake built-in displays (`CGGetActiveDisplayList` + `CGDisplayIsAsleep`) so clamshell external monitors are never hijacked; process-wide `DisplayServices` symbol loader with `UInt8` ABI match.
  - Upgraded `KeepAwakeController` to `IOPMAssertionCreateWithDescription` with kernel-level timeout, RAII `PowerAssertionBox` cleanup, `Bool` failure feedback, and `activeDuration` tracking.
  - Added Clean Mode absolute `Date` deadline, display/system sleep & session-resign auto-unlock, and `SMAppService` approval shortcut button.
- **Synthetic Events & State Machine (`MediaKeyDispatcher`, `EdgePadCore`)**:
  - Tagged synthetic events with `eventSourceUserData`, verified `CGPreflightPostEventAccess()`, fixed `mouseEventClickState = 1`, added finite clamping & scroll phases (`began`/`changed`/`ended`), sanitized IEEE-754 `NaN`/`Inf` configuration scalars, terminated active edge slides immediately if disabled mid-slide, and added Linux `swift test` compatibility shim for `LocalizedStringResource`.

### macOS HIG, Liquid Glass, Accessibility & Shortcuts
- **Native macOS Window & Menu Bar Craft**:
  - Adopted `.defaultLaunchBehavior(.suppressed)`, `.defaultWindowPlacement` / `.windowIdealPlacement`, dynamic `.navigationTitle`, non-truncating segmented picker, `@AppStorage` tab restoration, `NSApp.mainMenu` Settings fallback for silent login launches, View (`⌘1`/`⌘2`/`⇧⌘D`) & Controls menu commands, and full `⌘Z` Undo/Redo for destructive settings changes with `.confirmationDialog` on Reset to Defaults.
  - Added native macOS 15 **Shortcuts (`AppIntents`)**: `Toggle EdgePad Gestures`, `Toggle Keep Awake`, and `Start Clean Mode Lock`.
- **HUD & Clean Mode Overlay (`FloatingHUDPanelController`, `PillHUDView`)**:
  - Fixed Clean Mode overlay `hidesOnDeactivate = false`, `isMovable = false`, `.ignoresCycle`, dynamic height clamping, `ViewThatFits` shortcut badges, Esc progress indicator, notch-safe `screen.safeAreaInsets.top` positioning, and removed `HUDPayload.id: UUID` to restore `@Observable` view diffing.
  - Added unified `AdaptiveGlassSurfaceModifier` supporting macOS 26+ Liquid Glass, macOS 15 frosted material, and opaque high-contrast surfaces when Reduce Transparency or Increase Contrast is enabled; respected `accessibilityReduceMotion` across both SwiftUI and AppKit animations.
  - Deleted low-contrast custom `AccentColor.colorset` so system `Color.accentColor` adapts natively across Light, Dark, and High Contrast appearances.
- **VoiceOver, Keyboard & Diagnostics (`TrackpadVisualizerView`, `GestureConfigView`, `UtilitiesAndExclusionsView`, `DiagnosticsView`)**:
  - Made every visualizer edge and corner keyboard-focusable and VoiceOver-previewable, added shape-differentiated palm badges, isolated visualizer observation to eliminate 120Hz Form recomputation, added `NSAccessibility` Clean Mode announcements, added `.textSelection(.enabled)` and `Copy Diagnostics` (`⇧⌘C`) with async `OSLogStore` export, and added inline Accessibility and 3-finger tap system conflict tips.

### Localization, Build & Supply Chain Hardening
- **8-Language Native `.xcstrings` Polish (245 total keys × 8 languages)**:
  - Replaced string concatenation (`EnginePhase`) and `(s)` pseudo-plurals with whole-phrase interpolations and native CLDR `variations.plural` rules across all 8 languages; removed 13 duplicated Core keys and added translator comments.
  - Fixed Apple Style Guide & locale terminology across `en`, `zh-Hans` (`设置…`, `轻点一下`/`轻点两下`, `退出触边`), `zh-Hant` (`觸控式軌跡板`, `指標`, `結束觸邊`), `de` (dative prepositions), `fr` (`Échap`, `Toucher`, `à l’ouverture de session`), and `es` (`Evitar reposo`).
- **Build, Plist & CI Hygiene**:
  - Updated `Info-macOS.plist` (`NSSupportsAutomaticTermination = false`, `NSSupportsSuddenTermination = false`, 8-locale `CFBundleLocalizations`, removed unused `AppTeamIdentifierPrefix`), enabled `CLANG_ENABLE_STACK_ZERO_INIT` and `GCC_WARN_SHADOW`, stripped Release symbols while preserving dSYM, fixed `.sha256` output to relative filename (zero local path leaks), and expanded CI with TN3181/TN3183 plist validation, plural/placeholder `.xcstrings` checks, and macOS linkage/signature verification.

## 1.1.0 (Build 5) - 2026-12-15
- **Full 8-Language Native Localization (`en`, `zh-Hans`, `zh-Hant`, `ja`, `ko`, `de`, `fr`, `es`)**:
  - Migrated `EdgePadCore` and the macOS app to English-source Apple String Catalogs (`.xcstrings`) covering all 207 strings × 8 languages (1,656 verified entries) with zero hardcoded UI text.
  - Replaced locale-dependent login-item string comparisons with structured `LoginItemController.statusWarning`.
- **macOS 15+ Broad Compatibility**: Enabled Liquid Glass HUD on macOS 26+ with graceful frosted material fallback on macOS 15 Sequoia.
- **Homebrew Cask & Visual Showcase**: Added `brew install --cask dadada98hu/tap/edge-pad` support, hero control-center preview, and 1280×640 Social Preview artwork.

## 1.0.2 (Build 4) - 2026-12-14
- **「零摩擦」交互减法重构与微工艺精修（DHH + Apple HIG 光学对齐）**：
  - 将原 4 栏侧边栏控制台与重复的独立 `Settings` 窗合并为唯一紧凑单窗（`600 × 716`，折叠态零滚条），并通过 `NSApplication.launchIsDefaultUserInfoKey` 区分登录静默启动与用户主动打开。
  - 首屏整合「触控板实时试滑舞台 + 5 项核心日常手势」，点按触控板左/右边缘带可直接实时预览亮度/音量胶囊浮层；角落徽章切换柔和磨砂材质消除撞色缝隙，底层微调滑块与灵敏度收拢至默认折叠的「微调手感与高级选项」。
  - 「排除应用」改由运行中常规应用直选（自动过滤 `UserNotificationCenter` 等后台系统代理并解析应用名称与图标），右侧全部操作控件锁齐同一右基线，清除冗余开关状态重复文案与 `CGEventTap` 等工程黑话。
  - 精修触控板角落同心圆角（外 `16pt` / 内嵌 `4pt` / 内圆角 `12pt`）、替换无效 SF Symbol `hand.raised.shield.fill` 为 `lock.shield.fill`，补齐 HUD 语音旁白汇总与坐标/协调器回归测试（18/18 全绿）。

## 1.0.1 (Build 2) - 2026-12-14
- **根治触控板 120Hz 必现爆栈闪退 (`SIGBUS: Thread stack size exceeded`)**：移除 `MultitouchCallbackRouter` 中 `OSAllocatedUnfairLock<Closure?>` 的 `inout` 重抽象 thunk 无限堆叠，改用具象 `MultitouchFrameReceiver` 弱引用协议路由，万帧派发调用栈深度保持 100% 恒定。
- **消除 120Hz HID 回调热路径堆分配**：新增 `EdgePadConfiguration.clampedScalarsOnly()` 跳过每帧 `Set<String>` / `.sorted()` 分配。
- **全面防崩溃与界面竞态加固**：`RawMTTouchDecoder` 丢弃 `NaN/Inf` 畸形传感器采样；音频/亮度/光标锚点补充有限数值保护；`FloatingHUDPanelController` 引入 `showGeneration` 消除快速连续滑动时旧淡出动画误关新 HUD 的竞态；`MTDeviceAttachmentStore` 先反注册回调再停止设备。
- **新增压力与回归测试**：新增 10,000 帧恒定调用栈深度测试与畸形传感器帧过滤测试（全套 18 项单测通过）。

## 1.0.0 (Build 1) - 2026-12-14
- Initial native macOS 27 Swift 6 release of EdgePad.
