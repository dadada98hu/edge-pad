<div align="center">

<img src="docs/assets/app-icon.png" width="96" alt="EdgePad 触边图标" />

# EdgePad（触边）

**极致可控、零黑盒、零第三方依赖的原生 macOS 触控板边缘手势与轻工具菜单栏应用 —— 基于 Swift 6 严格并发构建。**

[![CI](https://github.com/dadada98hu/edge-pad/actions/workflows/ci.yml/badge.svg)](https://github.com/dadada98hu/edge-pad/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue?style=flat-square)](LICENSE)
[![macOS 15+](https://img.shields.io/badge/macOS-15%2B%20(macOS%2026%2B%20Liquid%20Glass)-0ea5e9?style=flat-square)](#构建与安装)
[![Swift 6](https://img.shields.io/badge/Swift-6%20严格并发-f97316?style=flat-square)](Packages/EdgePadCore/Package.swift)
[![8 Languages](https://img.shields.io/badge/原生多语言-世界%208%20大语言-8b5cf6?style=flat-square)](Sources/Resources/Localizable.xcstrings)
[![Zero Dependencies](https://img.shields.io/badge/第三方依赖-0-22c55e?style=flat-square)](#系统架构)

[English](README.md) · [简体中文](README.zh-CN.md)

<br />

<img src="docs/assets/hero-preview.png" width="100%" alt="EdgePad v1.1 控制中心与悬浮胶囊 HUD" />

</div>

---

## 为什么做 EdgePad（触边）？

许多触控板增强软件动辄捆绑几十项黑盒功能、权限不透明，而且手掌稍一蹭到边缘就疯狂误触。

**EdgePad（触边）** 专注高频刚需，把**可控性**和**零误触**做到极致：

- **左右边缘上下滑动**：顺滑调节 **屏幕亮度**、**系统音量** 或 **页面滚动**，并在刘海/菜单栏下方弹出无焦点 **悬浮胶囊 HUD**（macOS 26+ 原生 Liquid Glass，macOS 15 自适应磨砂材质）。
- **四角单/双击**：快速触发播放/暂停、静音、上/下一曲、防休眠（Keep Awake）、键鼠擦拭锁（Clean Mode）或锁屏。
- **白盒可视化触控板舞台**：主设置窗内置实时等比触控板监视器，直观绘制左右边缘热区、四角热区、真手指触点位置与状态机流转，且点击边缘带即可实时预览悬浮胶囊。
- **零第三方依赖、零网络请求、零遥测**，全套源码完全透明可审计。

---

## 核心功能一览

| 模块 | 默认行为 | 可调选项 |
| :--- | :--- | :--- |
| **左边缘滑动** | 调节内建屏幕亮度 | 屏幕亮度 / 系统音量 / 页面滚动 / 关闭；灵敏度、死区、方向反转 |
| **右边缘滑动** | 调节系统输出音量 | 系统音量 / 屏幕亮度 / 页面滚动 / 关闭；灵敏度、死区、方向反转 |
| **左上角轻点** | 双击：播放 / 暂停 | 单击 / 双击 / 关闭；支持 8 种快捷动作 |
| **右上角轻点** | 双击：静音切换 | 单击 / 双击 / 关闭；支持 8 种快捷动作 |
| **左下 / 右下角** | 默认关闭（防手掌误触） | 单击 / 双击 / 关闭；支持上/下一曲、防休眠、擦拭锁、锁屏等 |
| **三指轻点中键** | 可选开启 | 独立时长与位移容差阈值 |
| **悬浮胶囊 HUD** | 贴合刘海 / 菜单栏下方 | 非激活 `NSPanel`，全屏空间可见，完整 VoiceOver 旁白 |
| **防休眠 & 擦拭锁** | 菜单栏与角落均可触发 | Keep Awake 定时（30m/1h/2h/持续）；Clean Mode 锁键鼠（长按 `Esc` 2 秒逃生） |
| **逐 App 自动暂停** | 切前台自动让权 | 直接从运行中常规应用勾选（游戏、绘图、CAD 等自动暂停手势） |
| **开机自启动** | `SMAppService.mainApp` | 原生登录项，区分开机静默常驻与手动打开主窗 |

---

## 防误触与 120Hz 工程底座（`EdgePadCore`）

核心状态机位于纯 Swift 6 包 [`Packages/EdgePadCore`](Packages/EdgePadCore)（仅依赖 `Foundation`，毫秒级确定性单测）：

1. **起手锁定（Origin Lock）**：仅当单指首次落点在边缘带内才进入预备态；从触控板中部滑向边缘永不误触。
2. **方向门控（Directional Gate）**：越过死区后仅当纵向意图满足 `|Δy| >= |Δx| * 1.35` 才锁定并冻结光标；偏向横向滑入中部立刻交还正常指针。
3. **防掌触与多指保护**：自动过滤手掌大面积触点；滑动途中出现第二根手指立即中止边缘控制并解冻光标。
4. **自动过滤 Touch Bar**：按传感器长宽比精准排除 Touch Bar，只挂载真实内建/外接妙控板，并支持休眠唤醒自动重连。
5. **120Hz 恒定调用栈与热路径零堆分配**：经 10,000 帧连续回调压测与 `NaN/Inf` 畸形采样过滤单测验证，根治高刷回调爆栈风险。

---

## 构建与安装

### 方式一：Homebrew Cask 一行安装（推荐 · Apple Silicon · macOS 15.0+）

```bash
brew install --cask dadada98hu/tap/edge-pad
```

开源预编译包采用 **Ad-hoc 签名**（不含个人开发者身份公证），若首次打开触发 Gatekeeper 提示，运行一次解除隔离属性即可：
```bash
xattr -dr com.apple.quarantine /Applications/EdgePad.app
```

### 方式二：从源码一键构建（无需付费 Apple 开发者账号）

需要 **macOS 15.0+**（macOS 26+ 自动启用原生 Liquid Glass 胶囊）与 **Xcode 16.2+ / Swift 6.0+**。

```bash
git clone https://github.com/dadada98hu/edge-pad.git
cd edge-pad

# 运行核心状态机单测 + macOS 应用测试
./scripts/run_tests.sh

# Release 编译（默认 Ad-hoc 签名）并原子安装到 /Applications/EdgePad.app 并启动
./scripts/build_mac_app.sh --install --launch
```

如需使用你自己的 Apple 开发者 Team 签名：

```bash
DEVELOPMENT_TEAM=你的TEAM_ID ./scripts/build_mac_app.sh --install --launch
```

### 方式三：直接下载预编译压缩包
从 [Releases](https://github.com/dadada98hu/edge-pad/releases) 下载 `EdgePad-v*.zip`，解压并将 `EdgePad.app` 拖入 `/Applications/`，运行一次 `xattr -dr com.apple.quarantine /Applications/EdgePad.app`，启动后在 **系统设置 → 隐私与安全性 → 辅助功能** 中授权即可。

---

## 全球 8 大语言原生适配

完整内置 Apple `.xcstrings` 字符串目录，原生支持 **English / 简体中文 / 繁體中文 / 日本語 / 한국어 / Deutsch / Français / Español**（共 207 条键值 × 8 语 = 1,656 条目，CI 自动校验零漏译），自动跟随 macOS 系统语言切换。

---

## 隐私与安全承诺

- **零网络请求、零统计埋点、零按键内容记录**。
- 开启 Hardened Runtime（`allow-jit = false`、`disable-library-validation = false`）。
- 具备 160 ms 光标解冻看门狗与擦拭锁 **长按 `Esc` 2 秒强制逃生** 机制，详见 [SECURITY.md](SECURITY.md)。

## 参与贡献与协议

欢迎提交 Issue 或 PR（详见 [CONTRIBUTING.md](CONTRIBUTING.md)）。本项目基于 [MIT License](LICENSE) 开源。
