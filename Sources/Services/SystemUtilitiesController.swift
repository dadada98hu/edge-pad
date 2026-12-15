import AppKit
import Foundation
import IOKit.pwr_mgt
import os
import ServiceManagement

enum KeepAwakeDuration: Int, CaseIterable, Identifiable, Sendable {
    case minutes30 = 1800
    case hour1 = 3600
    case hours2 = 7200
    case indefinite = 0

    var id: Int { rawValue }

    var localizedTitle: String {
        switch self {
        case .minutes30: return String(localized: "30 Minutes")
        case .hour1: return String(localized: "1 Hour")
        case .hours2: return String(localized: "2 Hours")
        case .indefinite: return String(localized: "Indefinitely")
        }
    }
}

/// Nonisolated RAII wrapper guaranteeing `IOPMAssertionRelease` on deallocation.
private final class PowerAssertionBox: Sendable {
    private let lock = OSAllocatedUnfairLock<IOPMAssertionID>(initialState: 0)

    func replace(with newID: IOPMAssertionID) {
        let old = lock.withLock { current -> IOPMAssertionID in
            let prev = current
            current = newID
            return prev
        }
        if old != 0 {
            IOPMAssertionRelease(old)
        }
    }

    func releaseIfNeeded() {
        replace(with: 0)
    }

    deinit {
        releaseIfNeeded()
    }
}

@MainActor
final class KeepAwakeController {
    private let assertionBox = PowerAssertionBox()
    private var expiryTask: Task<Void, Never>?

    private(set) var isActive = false
    private(set) var activeDuration: KeepAwakeDuration?
    private(set) var expiryDate: Date?
    var onStateChanged: ((Bool, KeepAwakeDuration?, Date?) -> Void)?

    @discardableResult
    func activate(duration: KeepAwakeDuration) -> Bool {
        deactivate(notify: false)

        var newID: IOPMAssertionID = 0
        let reason = "EdgePad Keep Awake" as CFString
        let result: IOReturn
        if duration.rawValue > 0 {
            // Kernel-level powerd timeout acts as an automatic safety fallback even if the process terminates abnormally.
            result = IOPMAssertionCreateWithDescription(
                kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                reason,
                nil,
                nil,
                nil,
                CFTimeInterval(duration.rawValue),
                kIOPMAssertionTimeoutActionRelease as CFString,
                &newID
            )
        } else {
            result = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                reason,
                &newID
            )
        }

        guard result == kIOReturnSuccess else {
            AppLogger.general.error("IOPMAssertion creation failed with code \(result, privacy: .public)")
            onStateChanged?(false, nil, nil)
            return false
        }

        assertionBox.replace(with: newID)
        isActive = true
        activeDuration = duration

        if duration.rawValue > 0 {
            let target = Date().addingTimeInterval(TimeInterval(duration.rawValue))
            expiryDate = target
            expiryTask = Task { [weak self] in
                do {
                    try await Task.sleep(for: .seconds(duration.rawValue), tolerance: .seconds(2))
                } catch {
                    return
                }
                guard !Task.isCancelled else { return }
                self?.deactivate(notify: true)
            }
        } else {
            expiryDate = nil
        }

        onStateChanged?(true, activeDuration, expiryDate)
        return true
    }

    @discardableResult
    func toggle(defaultDuration: KeepAwakeDuration = .hour1) -> Bool {
        if isActive {
            deactivate(notify: true)
            return false
        } else {
            return activate(duration: defaultDuration)
        }
    }

    func deactivate(notify: Bool = true) {
        expiryTask?.cancel()
        expiryTask = nil
        assertionBox.releaseIfNeeded()
        isActive = false
        activeDuration = nil
        expiryDate = nil
        if notify {
            onStateChanged?(false, nil, nil)
        }
    }
}

struct FrontmostAppInfo: Equatable, Sendable {
    let name: String
    let bundleIdentifier: String
    let isRegularApp: Bool

    init(name: String, bundleIdentifier: String, isRegularApp: Bool = true) {
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.isRegularApp = isRegularApp
    }
}

/// Nonisolated RAII box removing block-based `NotificationCenter` observers in `deinit`.
final class NotificationObserverBox {
    private let center: NotificationCenter
    private var tokens: [any NSObjectProtocol] = []

    init(center: NotificationCenter) {
        self.center = center
    }

    func add(_ token: any NSObjectProtocol) {
        tokens.append(token)
    }

    func removeAll() {
        for token in tokens {
            center.removeObserver(token)
        }
        tokens.removeAll()
    }

    deinit {
        removeAll()
    }
}

@MainActor
final class FrontmostAppWatcher {
    private let observerBox = NotificationObserverBox(center: NSWorkspace.shared.notificationCenter)
    private var isStarted = false
    private(set) var currentApp: FrontmostAppInfo?
    var onAppChanged: ((FrontmostAppInfo?) -> Void)?

    func start() {
        updateFromWorkspace(NSWorkspace.shared.frontmostApplication)
        guard !isStarted else { return }
        isStarted = true
        let token = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                self?.updateFromWorkspace(app)
            }
        }
        observerBox.add(token)
    }

    func stop() {
        observerBox.removeAll()
        isStarted = false
    }

    private func updateFromWorkspace(_ app: NSRunningApplication?) {
        guard let app, let bundleID = app.bundleIdentifier else {
            currentApp = nil
            onAppChanged?(nil)
            return
        }
        let info = FrontmostAppInfo(
            name: app.localizedName ?? bundleID,
            bundleIdentifier: bundleID,
            isRegularApp: app.activationPolicy == .regular
        )
        currentApp = info
        onAppChanged?(info)
    }
}

@MainActor
enum LoginItemController {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static var requiresApproval: Bool {
        SMAppService.mainApp.status == .requiresApproval
    }

    static var statusDescription: String {
        switch SMAppService.mainApp.status {
        case .enabled: return String(localized: "Enabled")
        case .notRegistered: return String(localized: "Disabled")
        case .requiresApproval: return String(localized: "Approval required in System Settings")
        case .notFound: return String(localized: "Move EdgePad to /Applications first")
        @unknown default: return String(localized: "Unknown status")
        }
    }

    static var statusWarning: String? {
        switch SMAppService.mainApp.status {
        case .enabled, .notRegistered:
            return nil
        default:
            return statusDescription
        }
    }

    static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }

    static func openSystemSettingsLoginItems() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
