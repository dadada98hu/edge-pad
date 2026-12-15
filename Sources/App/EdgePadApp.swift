import AppKit
import EdgePadCore
import SwiftUI

@MainActor
final class EdgePadAppDelegate: NSObject, NSApplicationDelegate {
    var onOpenMainWindowRequested: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let coordinator = EdgePadCoordinator.shared
        coordinator.start()

        let args = ProcessInfo.processInfo.arguments
        let explicitShow = args.contains("--show-window") || args.contains("--demo-tab")
        let explicitBackground = args.contains("--background")
        let isDefaultUserLaunch = (notification.userInfo?[NSApplication.launchIsDefaultUserInfoKey] as? Bool) ?? true

        if explicitShow || (!explicitBackground && (isDefaultUserLaunch || !coordinator.hasCompletedInitialSetup)) {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(120))
                self?.onOpenMainWindowRequested?()
            }
        }
        if args.contains("--demo-hud") {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(450))
                coordinator.previewVolumeHUD()
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        onOpenMainWindowRequested?()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        EdgePadCoordinator.shared.stop()
    }
}

@main
struct EdgePadApp: App {
    @NSApplicationDelegateAdaptor(EdgePadAppDelegate.self) private var appDelegate
    private let coordinator = EdgePadCoordinator.shared
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Window("触边 EdgePad", id: "main") {
            AppNavigationShell(coordinator: coordinator)
                .task {
                    wireDelegateWindowOpener()
                }
        }
        .defaultSize(width: 600, height: 716)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("偏好设置…") {
                    openMainWindow()
                }
                .keyboardShortcut(",", modifiers: [.command])
            }

            CommandGroup(after: .appSettings) {
                Button("预览音量浮层") {
                    coordinator.previewVolumeHUD()
                }
                .keyboardShortcut("1", modifiers: [.command, .option])

                Button("预览亮度浮层") {
                    coordinator.previewBrightnessHUD()
                }
                .keyboardShortcut("2", modifiers: [.command, .option])
            }
        }

        MenuBarExtra {
            MenuBarContentView(coordinator: coordinator, onOpenPreferences: openMainWindow)
        } label: {
            Label("触边 EdgePad", systemImage: menuBarSymbol)
        }
    }

    private var menuBarSymbol: String {
        if coordinator.isCleanModeActive {
            return "keyboard.badge.ellipsis"
        }
        if coordinator.isKeepAwakeActive {
            return "cup.and.saucer.fill"
        }
        if !coordinator.configuration.isEnabled || coordinator.isPausedByExcludedApp {
            return "hand.raised.slash"
        }
        return "hand.draw.fill"
    }

    @MainActor
    private func openMainWindow() {
        openWindow(id: "main")
        NSApp.activate()
    }

    @MainActor
    private func wireDelegateWindowOpener() {
        appDelegate.onOpenMainWindowRequested = {
            openWindow(id: "main")
            NSApp.activate()
        }
    }
}

private struct MenuBarContentView: View {
    @Bindable var coordinator: EdgePadCoordinator
    let onOpenPreferences: () -> Void

    var body: some View {
        Text(statusSummary)

        Divider()

        Toggle("启用触控板边缘手势", isOn: $coordinator.configuration.isEnabled)

        Menu(coordinator.isKeepAwakeActive ? "防休眠 · 运行中" : "防休眠") {
            ForEach(KeepAwakeDuration.allCases) { preset in
                Button("保持唤醒 · \(preset.localizedTitle)") {
                    coordinator.activateKeepAwake(duration: preset)
                }
            }
            if coordinator.isKeepAwakeActive {
                Divider()
                Button("关闭防休眠") {
                    coordinator.deactivateKeepAwake()
                }
            }
        }

        Button("键鼠擦拭锁（60 秒）") {
            coordinator.startCleanMode(durationSeconds: 60)
        }

        if !coordinator.isAccessibilityGranted {
            Button("授予辅助功能权限…") {
                coordinator.requestAccessibilityPermission()
            }
        }

        Divider()

        Button("打开触边设置…") {
            onOpenPreferences()
        }
        .keyboardShortcut(",", modifiers: [.command])

        Button("退出 EdgePad") {
            coordinator.stop()
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q", modifiers: [.command])
    }

    private var statusSummary: String {
        if coordinator.isCleanModeActive {
            return "擦拭锁中（剩余 \(coordinator.cleanModeRemainingSeconds)s）"
        }
        if !coordinator.configuration.isEnabled {
            return "触边 · 已暂停"
        }
        if coordinator.isPausedByExcludedApp, let app = coordinator.frontmostApp {
            return "触边 · 已在「\(app.name)」中暂停"
        }
        return "触边 · \(coordinator.configuration.leftEdge.action.localizedTitle) / \(coordinator.configuration.rightEdge.action.localizedTitle)"
    }
}
