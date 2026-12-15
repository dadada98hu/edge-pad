import AppKit
import Foundation
import IOKit.pwr_mgt
import ServiceManagement

enum KeepAwakeDuration: Int, CaseIterable, Identifiable, Sendable {
    case minutes30 = 1800
    case hour1 = 3600
    case hours2 = 7200
    case indefinite = 0

    var id: Int { rawValue }

    var localizedTitle: String {
        switch self {
        case .minutes30: return "30 分钟"
        case .hour1: return "1 小时"
        case .hours2: return "2 小时"
        case .indefinite: return "持续保持"
        }
    }
}

@MainActor
final class KeepAwakeController {
    private var assertionID: IOPMAssertionID = 0
    private var expiryTask: Task<Void, Never>?

    private(set) var isActive = false
    private(set) var expiryDate: Date?
    var onStateChanged: ((Bool, Date?) -> Void)?

    func activate(duration: KeepAwakeDuration) {
        deactivate(notify: false)

        var newID: IOPMAssertionID = 0
        let reason = "EdgePad 保持唤醒" as CFString
        let result = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            reason,
            &newID
        )
        guard result == kIOReturnSuccess else {
            onStateChanged?(false, nil)
            return
        }

        assertionID = newID
        isActive = true

        if duration.rawValue > 0 {
            let target = Date().addingTimeInterval(TimeInterval(duration.rawValue))
            expiryDate = target
            expiryTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(duration.rawValue))
                guard !Task.isCancelled else { return }
                self?.deactivate(notify: true)
            }
        } else {
            expiryDate = nil
        }

        onStateChanged?(true, expiryDate)
    }

    func toggle(defaultDuration: KeepAwakeDuration = .hour1) -> Bool {
        if isActive {
            deactivate(notify: true)
            return false
        } else {
            activate(duration: defaultDuration)
            return isActive
        }
    }

    func deactivate(notify: Bool = true) {
        expiryTask?.cancel()
        expiryTask = nil
        if isActive && assertionID != 0 {
            IOPMAssertionRelease(assertionID)
            assertionID = 0
        }
        isActive = false
        expiryDate = nil
        if notify {
            onStateChanged?(false, nil)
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

@MainActor
final class FrontmostAppWatcher {
    private var observer: (any NSObjectProtocol)?
    private(set) var currentApp: FrontmostAppInfo?
    var onAppChanged: ((FrontmostAppInfo?) -> Void)?

    func start() {
        updateFromWorkspace(NSWorkspace.shared.frontmostApplication)
        guard observer == nil else { return }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            Task { @MainActor in
                self?.updateFromWorkspace(app)
            }
        }
    }

    func stop() {
        if let observer {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            self.observer = nil
        }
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

    static var statusDescription: String {
        switch SMAppService.mainApp.status {
        case .enabled: return "已开启"
        case .notRegistered: return "未开启"
        case .requiresApproval: return "需在系统设置确认"
        case .notFound: return "应用需先移入 /Applications"
        @unknown default: return "未知状态"
        }
    }

    static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}
