<div align="center">

<img src="docs/assets/app-icon.png" width="84" alt="EdgePad 图标" />

# EdgePad（触边）

**在 Mac 触控板左右边缘上下滑调亮度与音量。纯 Swift 6 零第三方依赖、零联网、原生 8 国语言。**

[![CI](https://github.com/dadada98hu/edge-pad/actions/workflows/ci.yml/badge.svg)](https://github.com/dadada98hu/edge-pad/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/dadada98hu/edge-pad?style=flat-square&color=0ea5e9)](https://github.com/dadada98hu/edge-pad/releases)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue?style=flat-square)](LICENSE)
[![macOS 15+](https://img.shields.io/badge/macOS-15%2B%20Apple%20Silicon-111827?style=flat-square)](#10-秒安装)
[![8 Languages](https://img.shields.io/badge/原生多语言-8%20种语言-8b5cf6?style=flat-square)](#多语言与开源协议)

[项目主页](https://dadada98hu.github.io/edge-pad/) · [English](README.md) · [简体中文](README.zh-CN.md)

<br />

<img src="docs/assets/hero-preview.png" width="100%" alt="EdgePad 控制中心、实时触控板监视器与刘海胶囊 HUD" />

</div>

---

## 10 秒安装

```bash
brew install --cask dadada98hu/tap/edge-pad
xattr -dr com.apple.quarantine /Applications/EdgePad.app
```

> **为什么需要一行 `xattr`？** 公开开源预编译包（`v1.2.3+` 为不含 `__MACOSX` 杂项的洁净 ZIP）采用 **Ad-hoc 签名**（不绑定个人付费苹果开发者证书），保持 100% 透明免费；你也可以直接[本地从源码编译](#从源码编译)，无需任何付费苹果账号。

也可从 [Releases](https://github.com/dadada98hu/edge-pad/releases) 下载 `EdgePad-v*.zip`，拖进 `/Applications/` 后执行一次上面的 `xattr` 命令。

---

## 为什么做 EdgePad？

平时只想在 MacBook 触控板左右边顺手滑一下调亮度和音量，不想装捆绑几十个模块的闭源重型套件，也不想打字时掌根搭边就把音乐静音了。

EdgePad 用纯 **Swift 6** 做了这个不打扰的小菜单栏应用，并在设置页内置了一块**实时等比触控板监视器**——手指落点、防误触状态和边缘热区肉眼可见，调宽度和灵敏度不用盲猜。

| 对比维度 | EdgePad | 传统多合一闭源套件 |
| :--- | :--- | :--- |
| **协议与价格** | **MIT 开源免费** | 付费 / 闭源 |
| **依赖与隐私** | **0 三方依赖 · 0 网络请求** | 外部框架 / 联网授权校验 |
| **事件侵入度** | **日常仅挂指针掩码，零键盘拦截** | 常申请宽泛全局输入监听 |
| **可视化调参** | 内置实时触控板监视器（关窗 0 唤醒） | 纯滑块盲试 |
| **HUD 质感** | 刘海下悬浮胶囊（macOS 26+ 原生液态玻璃 / macOS 15 磨砂） | 传统弹窗样式 |
| **核心测试** | 纯 `Foundation` 状态机（Linux Swift 6 CI 20/20 全绿） | 强耦合系统界面 |

---

## 核心功能

- **左右边缘上下滑**：分别映射屏幕亮度、系统音量、精细滚动或关闭，支持独立灵敏度、死区、方向反转，以及直驱 Taptic Engine 的清脆机械刻度震感（支持强度调节、松手试震与自动回退）；从 0% 解除静音时自动恢复可听音量步进（兼容无硬件静音位的 USB DAC）。
- **四角轻点一下 / 两下**：绑定播放/暂停、静音、切歌、防休眠、60 秒清洁擦拭锁或快速调暗屏幕（左下/右下角默认关闭防掌触）。
- **刘海感知胶囊 HUD**：无焦点 `NSPanel`（`safeAreaInsets.top` 自适应），全屏空间下照常可见；系统开启「降低透明度」或「增强对比度」时自动切换高对比实底。
- **顺手轻工具**：三指轻点中键、内核超时防休眠（`IOPMAssertion`）、60 秒键盘触控板擦拭锁（单调时钟倒计时，2 秒内连按 3 次 `Esc` 或跨布局 `⌘⌥Q` 随时退出，休眠/锁屏自动解锁）、按前台 App 自动暂停、支持冷启动的原生 macOS「快捷指令」（`AppIntents`）与精准 `⌘Z` 撤销。

---

## 防误触与稳定性细节

核心手势状态机独立在 [`Packages/EdgePadCore`](Packages/EdgePadCore)（纯 `Foundation`，零 AppKit 依赖）：

1. **起手锁定**：只有单指一开始就落在边缘带内才触发，从触控板中间往边上滑直接忽略；角落拖动或跨角切换不会残留幽灵双击。
2. **纵向方向门控**：超过死区（默认 `0.024`）后必须明显纵向滑动（`|Δy| >= |Δx| * 1.35`），往中间偏立刻还回正常光标。
3. **防掌触与硬件过滤**：自动丢弃大面积手掌触点，滑动中落第二根手指立即退出（并防止快速拖动或四指抬成三指时误触三指轻点），按物理尺寸和长宽比（`1.0...3.0`）排除 Touch Bar 与妙控鼠标；外接妙控板走 IOKit（`IONotificationPortCreate`）原生热插拔监听，不弹额外的「输入监控」权限窗。
4. **120Hz 恒定调用栈与串行状态切换**：开发早期碰到过 `OSAllocatedUnfairLock` 锁内闭包 thunk 堆叠引发的 120Hz `SIGBUS` 爆栈，改为弱引用协议路由彻底解决，并固化为 `EdgePadMacTests` 10,000 帧回归测试；运行时桥接单锁串行化确保切换排除应用或擦拭锁时不会残留冻住的光标或未结束的滚动流。手势流与可视化预览流彻底拆离，关闭设置窗后零主线程可视化唤醒。
5. **160ms 指针看门狗**：即便丢帧或外接蓝牙妙控板滑到一半断电（250ms 设备超时），指针也会自动解冻不卡死。

```mermaid
flowchart LR
  HID["MultitouchTrackpadMonitor\n(120Hz HID · 过滤 Touch Bar)"] --> Tap["CursorFreezeEventTap\n(纯指针掩码 + 160ms 看门狗)"]
  HID --> Core["EdgePadCore FSM\n(起手锁定 · 方向门控 · 防掌触)"]
  Core --> Coord["EdgePadCoordinator"]
  Coord --> Sys["CoreAudio · DisplayServices · HID 媒体键"]
  Coord --> HUD["刘海感知悬浮胶囊 HUD"]
```

---

## 从源码编译

需要 macOS 15+（Apple Silicon）与 Xcode 26+（Swift 6），不需要付费苹果开发者账号：

```bash
git clone https://github.com/dadada98hu/edge-pad.git
cd edge-pad

./scripts/run_tests.sh
./scripts/build_mac_app.sh --install --launch
```

如需用自己的 Apple 开发者 Team 签名：

```bash
DEVELOPMENT_TEAM=你的TEAM_ID ./scripts/build_mac_app.sh --install --launch
```

---

## 权限与坦诚说明

- **辅助功能权限**：仅用于边缘滑动时稳住指针（日常只挂指针掩码、零键盘拦截，仅擦拭锁开启时临时拦键鼠）与派发三指中键；零按键记录、零网络请求，详见 [SECURITY.md](SECURITY.md) 与 [苹果官方规范审计报告](docs/APPLE_AUDIT_REPORT.md)。
- **外接显示器**：Mac 内建屏支持连续平滑调光；第三方外接屏目前回退为 HID 亮度键步进（DDC/CI 进展见 [#2](https://github.com/dadada98hu/edge-pad/issues/2)）。
- **外接妙控板**：欢迎在 [#3](https://github.com/dadada98hu/edge-pad/issues/3) 补充蓝牙 / USB-C Magic Trackpad 2/3 实测样本。

## 多语言与开源协议

内置 8 国语言原生 `.xcstrings`（英 / 简中 / 繁中 / 日 / 韩 / 德 / 法 / 西，CI 强制校验 100% 覆盖）。欢迎提 Issue 与 PR（[CONTRIBUTING.md](CONTRIBUTING.md)），采用 [MIT License](LICENSE)。
