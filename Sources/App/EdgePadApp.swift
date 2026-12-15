import AppKit
import EdgePadCore
import SwiftUI

@MainActor
final class EdgePadAppDelegate: NSObject, NSApplicationDelegate {
    var onOpenMainWindowRequested: (() -> Void)?
    private var pendingOpenMainWindow = false

    func requestOpenMainWindow() {
        if let opener = onOpenMainWindowRequested {
            pendingOpenMainWindow = false
            opener()
            return
        }
        // Fallback when Window(id: "main") was suppressed at launch (e.g. login item / --background):
        // invoke our SwiftUI Settings command (`⌘,`) in mainMenu so `@Environment(\.openWindow)` runs natively.
        if triggerSettingsMenuCommand() {
            pendingOpenMainWindow = false
        } else {
            pendingOpenMainWindow = true
        }
    }

    private func triggerSettingsMenuCommand() -> Bool {
        guard let mainMenu = NSApp.mainMenu else { return false }
        for topItem in mainMenu.items {
            guard let submenu = topItem.submenu else { continue }
            for (idx, item) in submenu.items.enumerated() {
                if item.keyEquivalent == "," && item.keyEquivalentModifierMask.contains(.command) {
                    submenu.performActionForItem(at: idx)
                    return true
                }
            }
        }
        return false
    }

    func registerWindowOpener(_ opener: @escaping () -> Void) {
        onOpenMainWindowRequested = opener
        if pendingOpenMainWindow {
            pendingOpenMainWindow = false
            opener()
        }
    }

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
                self?.requestOpenMainWindow()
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
        requestOpenMainWindow()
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
        .defaultLaunchBehavior(.suppressed)
        .defaultWindowPlacement { content, context in
            let visible = context.defaultDisplay.visibleRect
            let targetWidth = min(600, max(560, visible.width - 40))
            let targetHeight = min(716, max(620, visible.height - 40))
            let origin = CGPoint(
                x: visible.midX - (targetWidth / 2),
                y: visible.midY - (targetHeight / 2)
            )
            return WindowPlacement(origin, size: CGSize(width: targetWidth, height: targetHeight))
        }
        .windowIdealPlacement { content, context in
            let visible = context.defaultDisplay.visibleRect
            let idealSize = CGSize(
                width: min(600, max(560, visible.width - 40)),
                height: min(716, max(620, visible.height - 40))
            )
            return WindowPlacement(size: idealSize)
        }
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") {
                    openMainWindow()
                }
                .keyboardShortcut(",", modifiers: [.command])
            }

            CommandGroup(after: .appSettings) {
                Toggle("Enable Trackpad Edge Gestures", isOn: Binding(
                    get: { coordinator.configuration.isEnabled },
                    set: { coordinator.configuration.isEnabled = $0 }
                ))

                Divider()

                Button("Preview Volume HUD") {
                    coordinator.previewVolumeHUD()
                }
                .keyboardShortcut("1", modifiers: [.command, .option])

                Button("Preview Brightness HUD") {
                    coordinator.previewBrightnessHUD()
                }
                .keyboardShortcut("2", modifiers: [.command, .option])
            }

            CommandGroup(after: .toolbar) {
                Button("Gestures") {
                    coordinator.requestedTab = .gestures
                    openMainWindow()
                }
                .keyboardShortcut("1", modifiers: [.command])

                Button("Apps & Tools") {
                    coordinator.requestedTab = .utilities
                    openMainWindow()
                }
                .keyboardShortcut("2", modifiers: [.command])

                Divider()

                Button("Hardware & Diagnostics…") {
                    coordinator.requestedDiagnosticsSheet = true
                    openMainWindow()
                }
                .keyboardShortcut("d", modifiers: [.command, .shift])
            }
        }

        MenuBarExtra {
            MenuBarContentView(coordinator: coordinator, onOpenPreferences: openMainWindow)
        } label: {
            Label("EdgePad", systemImage: menuBarSymbol)
                .accessibilityValue(menuBarAccessibilityState)
                .onAppear {
                    wireDelegateWindowOpener()
                }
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

    private var menuBarAccessibilityState: String {
        if coordinator.isCleanModeActive {
            return String(localized: "Clean Mode Active")
        }
        if coordinator.isKeepAwakeActive {
            return String(localized: "Keep Awake · Active")
        }
        if !coordinator.configuration.isEnabled || coordinator.isPausedByExcludedApp {
            return String(localized: "EdgePad · Paused")
        }
        return String(localized: "Active")
    }

    @MainActor
    private func openMainWindow() {
        openWindow(id: "main")
        NSApp.activate()
    }

    @MainActor
    private func wireDelegateWindowOpener() {
        appDelegate.registerWindowOpener {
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
                Button {
                    coordinator.activateKeepAwake(duration: preset)
                } label: {
                    if coordinator.isKeepAwakeActive && coordinator.activeKeepAwakeDuration == preset {
                        Label(String(localized: "Keep Awake · \(preset.localizedTitle)"), systemImage: "checkmark")
                    } else {
                        Text(String(localized: "Keep Awake · \(preset.localizedTitle)"))
                    }
                }
            }
            if coordinator.isKeepAwakeActive {
                Divider()
                Button("Turn Off Keep Awake") {
                    coordinator.deactivateKeepAwake()
                }
            }
        }

        if coordinator.isCleanModeActive {
            Button(String(localized: "Unlock (\(coordinator.cleanModeRemainingSeconds)s)")) {
                coordinator.stopCleanMode(showHUD: true)
            }
        } else {
            Button("Clean Mode Lock (60s)") {
                coordinator.startCleanMode(durationSeconds: 60)
            }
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
