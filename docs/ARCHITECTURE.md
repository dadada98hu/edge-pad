# EdgePad（触边）系统架构文档

## 模块分层

```
EdgePad (macOS 15.0+, Liquid Glass on macOS 26+, Swift 6 Strict Concurrency)
├── Packages/EdgePadCore (纯 Swift 6 核心域，零 AppKit/私框依赖，毫秒级 swift test)
│   ├── EdgePadConfiguration.swift   // 全部可持久化配置、动作枚举、默认值与校验边界
│   ├── TouchSample.swift            // 平台无关归一化触摸帧结构与触控板几何过滤器
│   └── TrackpadGestureEngine.swift  // 确定性有限状态机（边缘起手/方向门控/防掌触/四角单双击/三指中键）
├── Sources/Services (系统硬件与权限边界，Swift 6 并发隔离)
│   ├── MultitouchTrackpadMonitor.swift // 动态 dlopen MultitouchSupport，过滤 Touch Bar，休眠唤醒自恢复
│   ├── CursorFreezeEventTap.swift      // CGEventTap 冻结边缘滑动时的指针位移 + Clean Mode 输入拦截 + Esc 安全逃生
│   ├── SystemAudioController.swift     // CoreAudio + AudioToolbox 连续音量调节与静音切换
│   ├── SystemBrightnessController.swift// 3 级降级亮度调节（DisplayServices -> CoreBrightness -> HID 亮度键）
│   ├── MediaKeyDispatcher.swift        // IOKit HID NX_KEYTYPE 播放/暂停/上下曲与三指中键 CGEvent
│   ├── KeepAwakeController.swift       // IOPMAssertionCreateWithName 防休眠定时控制
│   └── FrontmostAppWatcher.swift       // NSWorkspace 前台应用监控（逐 App 自动暂停）
├── Sources/HUD (无焦点悬浮浮层)
│   ├── FloatingHUDPanelController.swift// 非激活 NSPanel（跨桌面/全屏可见，自动适配刘海/无刘海顶距）
│   ├── PillHUDView.swift               // 悬浮胶囊 HUD 视图（macOS 26+ Liquid Glass / macOS 15 磨砂材质自适应）
│   └── CleanModeOverlayController.swift// 键鼠擦拭锁全屏半透明提示与长按 Esc 解锁倒计时
├── Sources/App & Sources/Features & Sources/NavigationShell
│   ├── EdgePadCoordinator.swift        // @MainActor @Observable 全局总控（串联引擎、硬件、HUD、权限轮询、持久化）
│   ├── EdgePadApp.swift                // MenuBarExtra + 唯一紧凑单窗设置入口
│   ├── TrackpadVisualizerView.swift    // 实时触控板试滑预览 + 真手指触点轨迹可视化
│   ├── GestureConfigView.swift         // 试滑体验卡、核心边缘/四角选择与折叠式高级微调
│   ├── UtilitiesAndExclusionsView.swift// 运行中应用直选排除、轻工具与开机静默启动
│   └── DiagnosticsView.swift           // 按需弹窗查看的硬件状态与触发记录详情
└── scripts/build_mac_app.sh            // xcodegen + Release/Debug 构建 + ENABLE_DEBUG_DYLIB=NO 校验 + 原子覆装 /Applications/EdgePad.app
```

## 并发与安全契约

- `MultitouchTrackpadMonitor` 回调运行在私有 HID 线程，仅将值类型 `[TouchSample]` 经轻量锁同步到 `CursorFreezeEventTap` 的原子标志位（微秒级响应，防光标抢跑），并异步派发至 `@MainActor` 更新系统音量/亮度、HUD 与可视化状态。
- `CursorFreezeEventTap` 严守超时自愈（`.tapDisabledByTimeout` 立即重启用）与看门狗超时释放（无触控帧 `> 160ms` 自动解冻光标）。
- 无 App Sandbox，开启 Hardened Runtime（`allow-jit = false`, `disable-library-validation = false`），无第三方网络请求与遥测。
