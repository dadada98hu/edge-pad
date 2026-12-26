import AppIntents
import EdgePadCore
import Foundation

struct ToggleEdgeGesturesIntent: AppIntent {
    static let title: LocalizedStringResource = "Toggle EdgePad Gestures"
    static let description = IntentDescription("Turns EdgePad trackpad edge gestures on or off.")
    static let openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let coordinator = EdgePadCoordinator.shared
        coordinator.start()
        coordinator.configuration.isEnabled.toggle()
        if coordinator.configuration.isEnabled {
            return .result(dialog: "EdgePad gestures enabled.")
        } else {
            return .result(dialog: "EdgePad gestures paused.")
        }
    }
}

struct ToggleKeepAwakeIntent: AppIntent {
    static let title: LocalizedStringResource = "Toggle Keep Awake"
    static let description = IntentDescription("Turns EdgePad display Keep Awake on or off.")
    static let openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let coordinator = EdgePadCoordinator.shared
        coordinator.start()
        coordinator.toggleKeepAwake()
        if coordinator.isKeepAwakeActive {
            return .result(dialog: "Keep Awake enabled.")
        } else {
            return .result(dialog: "Keep Awake turned off.")
        }
    }
}

struct StartCleanModeIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Clean Mode Lock"
    static let description = IntentDescription("Temporarily blocks keyboard and trackpad input for 60 seconds so you can wipe your Mac.")
    static let openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let coordinator = EdgePadCoordinator.shared
        coordinator.start()
        coordinator.startCleanMode(durationSeconds: 60)
        if coordinator.isCleanModeActive {
            return .result(dialog: "Clean Mode started for 60 seconds.")
        } else {
            return .result(dialog: "Clean Mode could not start. Check Accessibility permission and close password fields.")
        }
    }
}

struct EdgePadShortcutsProvider: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ToggleEdgeGesturesIntent(),
            phrases: [
                "Toggle gestures in \(.applicationName)",
                "Pause \(.applicationName)"
            ],
            shortTitle: "Toggle Gestures",
            systemImageName: "hand.draw.fill"
        )
        AppShortcut(
            intent: ToggleKeepAwakeIntent(),
            phrases: [
                "Toggle Keep Awake in \(.applicationName)"
            ],
            shortTitle: "Keep Awake",
            systemImageName: "cup.and.saucer.fill"
        )
        AppShortcut(
            intent: StartCleanModeIntent(),
            phrases: [
                "Start Clean Mode in \(.applicationName)"
            ],
            shortTitle: "Clean Mode",
            systemImageName: "keyboard.badge.ellipsis"
        )
    }
}
