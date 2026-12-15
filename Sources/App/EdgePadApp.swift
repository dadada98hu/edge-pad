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
        Window("EdgePad", id: "main") {
            AppNavigationShell(coordinator: coordinator)
                .task {
                    wireDelegateWindowOpener()
                }
        }
        .defaultSize(width: 600, height: 716)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") {
                    openMainWindow()
                }
                .keyboardShortcut(",", modifiers: [.command])
            }

            CommandGroup(after: .appSettings) {
                Button("Preview Volume HUD") {
                    coordinator.previewVolumeHUD()
                }
                .keyboardShortcut("1", modifiers: [.command, .option])

                Button("Preview Brightness HUD") {
                    coordinator.previewBrightnessHUD()
                }
                .keyboardShortcut("2", modifiers: [.command, .option])
            }
        }

        MenuBarExtra {
            MenuBarContentView(coordinator: coordinator, onOpenPreferences: openMainWindow)
        } label: {
            Label("EdgePad", systemImage: menuBarSymbol)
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

        Toggle("Enable Trackpad Edge Gestures", isOn: $coordinator.configuration.isEnabled)

        Menu(coordinator.isKeepAwakeActive ? String(localized: "Keep Awake · Active") : String(localized: "Keep Awake")) {
            ForEach(KeepAwakeDuration.allCases) { preset in
                Button(String(localized: "Keep Awake · \(preset.localizedTitle)")) {
                    coordinator.activateKeepAwake(duration: preset)
                }
            }
            if coordinator.isKeepAwakeActive {
                Divider()
                Button("Turn Off Keep Awake") {
                    coordinator.deactivateKeepAwake()
                }
            }
        }

        Button("Clean Mode Lock (60s)") {
            coordinator.startCleanMode(durationSeconds: 60)
        }

        if !coordinator.isAccessibilityGranted {
            Button("Grant Accessibility Permission…") {
                coordinator.requestAccessibilityPermission()
            }
        }

        Divider()

        Button("Open EdgePad Settings…") {
            onOpenPreferences()
        }
        .keyboardShortcut(",", modifiers: [.command])

        Button("Quit EdgePad") {
            coordinator.stop()
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q", modifiers: [.command])
    }

    private var statusSummary: String {
        if coordinator.isCleanModeActive {
            return String(localized: "Clean Mode (\(coordinator.cleanModeRemainingSeconds)s left)")
        }
        if !coordinator.configuration.isEnabled {
            return String(localized: "EdgePad · Paused")
        }
        if coordinator.isPausedByExcludedApp, let app = coordinator.frontmostApp {
            return String(localized: "EdgePad · Paused in \(app.name)")
        }
        return String(localized: "EdgePad · \(coordinator.configuration.leftEdge.action.localizedTitle) / \(coordinator.configuration.rightEdge.action.localizedTitle)")
    }
}
