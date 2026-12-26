<div align="center">

<img src="docs/assets/app-icon.png" width="88" alt="EdgePad 图标" />

# EdgePad（触边）

在 Mac 触控板左右边缘上下滑调亮度和音量，轻点四角切歌或静音，并在刘海下方弹出轻量悬浮胶囊。

[![CI](https://github.com/dadada98hu/edge-pad/actions/workflows/ci.yml/badge.svg)](https://github.com/dadada98hu/edge-pad/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue?style=flat-square)](LICENSE)
[![macOS 15+](https://img.shields.io/badge/macOS-15%2B-0ea5e9?style=flat-square)](#安装)
[![8 Languages](https://img.shields.io/badge/原生多语言-8%20种语言-8b5cf6?style=flat-square)](#多语言支持)

[项目主页](https://dadada98hu.github.io/edge-pad/) · [English](README.md) · [简体中文](README.zh-CN.md)

<br />

<img src="docs/assets/hero-preview.png" width="100%" alt="EdgePad 控制中心与悬浮胶囊 HUD" />

</div>

---

## 为什么要写这个工具

平时只想顺手在触控板边缘滑一下调亮度、调音量，但市面上的同类软件大多捆绑了一堆用不上的模块，或者打字时手掌一搭边缘就乱触发。

所以用纯 Swift 6 写了个零第三方依赖的小菜单栏应用。设置窗里直接放了一块等比触控板监视器，热区范围和实时手指触点看得清清楚楚，调宽度和灵敏度不用盲猜。

## 功能概览

- **左右边缘上下滑**：分别绑定屏幕亮度、系统音量、精细滚动或关闭，支持独立灵敏度和方向反转。
- **四角轻点一下 / 两下**：可绑定播放/暂停、静音、切歌、防休眠、键鼠擦拭锁或快速调暗屏幕（左下/右下角默认关闭防手掌误触）。
- **悬浮胶囊 HUD**：无焦点 `NSPanel`，基于 `safeAreaInsets.top` 自适应刘海高度，全屏空间下也能显示。macOS 26+ 用原生 Liquid Glass，macOS 15 自动回退磨砂材质，开启“降低透明度”或“增强对比度”时自动切换高对比实底。
- **几个顺手的小工具**：可选三指轻点模拟鼠标中键、定时防休眠（带内核超时兜底的 `IOPMAssertion`）、清洁键盘用的擦拭锁（2 秒内连按 3 次 `Esc` 或跨键盘布局 `⌘⌥Q` 随时解锁，休眠/切用户自动解开）、按 App 自动暂停、原生 macOS「快捷指令」（`AppIntents`）与 `⌘Z` 撤销支持。

## 安装

### Homebrew（Apple silicon · macOS 15+）

```bash
brew install --cask dadada98hu/tap/edge-pad
xattr -dr com.apple.quarantine /Applications/EdgePad.app
```

也可以直接去 [Releases](https://github.com/dadada98hu/edge-pad/releases) 下 `EdgePad-v*.zip`，解压拖到 `/Applications/` 后跑一次上面的 `xattr` 即可。

### 从源码编译（不需要付费 Apple 开发者账号）

需要 macOS 15+ 和 Xcode 26+（Swift 6）：

```bash
git clone https://github.com/dadada98hu/edge-pad.git
cd edge-pad

./scripts/run_tests.sh
./scripts/build_mac_app.sh --install --launch
```

如果想用自己的 Apple 开发者 Team 签名：

```bash
DEVELOPMENT_TEAM=你的TEAM_ID ./scripts/build_mac_app.sh --install --launch
```

## 防误触和稳定性细节

所有手势状态机放在纯 `Foundation` 的 [`Packages/EdgePadCore`](Packages/EdgePadCore) 里，不依赖 AppKit，方便跑确定性单测：

1. **起手锁定**：只有单指一开始就落在边缘带内才会触发，从触控板中间往边上滑不会误触。
2. **方向门控**：超过死区后只有明显纵向滑动（`|Δy| >= |Δx| * 1.35`）才锁定边缘控制，往中间偏立刻还回正常鼠标移动。
3. **防掌触与过滤 Touch Bar / 妙控鼠标**：大面积手掌触点自动丢弃，滑动中落第二根手指立即退出，按传感器物理尺寸与长宽比自动排除 Touch Bar 和妙控鼠标；外接妙控板插拔改由 IOKit（`IONotificationPortCreate`）原生监听，不触发额外的“输入监控”弹窗。
4. **120Hz 回调与零唤醒后台**：开发早期在 120Hz 下碰到过 `OSAllocatedUnfairLock` 闭包重抽象 thunk 堆叠导致的 `SIGBUS` 爆栈，改为弱引用协议路由彻底解决（含 10,000 帧恒定调用栈回归测试）。手势指令与可视化预览拆为独立流，关闭设置窗后零主线程可视化唤醒。
5. **指针看门狗与多触控板隔离**：160ms 看门狗与 250ms 断连超时机制确保即使外接蓝牙妙控板在滑动中途断电，指针也会自动解冻不卡死。

## 权限说明与已知局限

- **辅助功能权限**：只用来在边缘滑动时定住鼠标指针（日常仅挂指针事件掩码，不拦截键盘；仅开启擦拭锁时切换全掩码）、派发三指中键和在擦拭锁期间临时拦截键鼠。不记录按键内容，也没有任何网络请求，细节见 [SECURITY.md](SECURITY.md) 与 [苹果官方规范审计报告](docs/APPLE_AUDIT_REPORT.md)。
- **Ad-hoc 签名**：公开预编译包没有挂个人开发者公证，所以首次打开需要清一次 quarantine 属性，或者自己拉源码本地编。
- **外接显示器亮度**：Mac 内建屏走 `DisplayServices` / `CoreBrightness` 连续调光，外接显示器目前回退为 HID 亮度键步进（暂未做 DDC/CI）。

## 多语言支持

内置 8 种语言原生 `.xcstrings`：English、简体中文、繁體中文、日本語、한국어、Deutsch、Français、Español（CI 自动检查全部 8 语零漏译），跟随 macOS 系统语言自动切换。

## 参与与协议

遇到外接妙控板兼容问题或有想法，欢迎提 Issue / PR（见 [CONTRIBUTING.md](CONTRIBUTING.md)）。[MIT License](LICENSE)。
