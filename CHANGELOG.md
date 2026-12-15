# Changelog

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
