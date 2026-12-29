import AppKit
import EdgePadCore
import Foundation
import OSLog
import QuartzCore

struct GestureLogEntry: Identifiable, Equatable, Sendable {
    let id: UUID
    let timestamp: Date
    let title: String
    let detail: String
    let symbolName: String

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        title: String,
        detail: String,
        symbolName: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.title = title
        self.detail = detail
        self.symbolName = symbolName
    }
}

@MainActor
@Observable
final class EdgePadCoordinator {
    static let shared = EdgePadCoordinator()

    var configuration: EdgePadConfiguration {
        didSet {
            let clamped = configuration.clamped()
            if clamped != configuration {
                configuration = clamped
                return
            }
            runtimeBridge?.updateConfiguration(clamped)
            if !clamped.hapticFeedbackEnabled {
                hapticStepTracker.reset()
            }
            recomputeAppExclusionPause()
            scheduleDebouncedConfigurationSave(clamped)
        }
    }

    var launchAtLogin: Bool {
        get { isLoginItemEnabled }
        set { setLoginItemEnabled(newValue) }
    }

    // Live hardware & permission telemetry
    private(set) var detectedTrackpads: [TrackpadSurfaceDescriptor] = []
    private(set) var ignoredSensors: [TrackpadSurfaceDescriptor] = []
    private(set) var monitorStatusMessage: String = String(localized: "Initializing…")
    private(set) var isAccessibilityGranted: Bool = false
    private(set) var isEventTapActive: Bool = false
    private(set) var isLoginItemEnabled: Bool = false
    private(set) var loginItemRequiresApproval: Bool = false
    private(set) var loginItemStatusDescription: String = ""
    private(set) var loginItemStatusWarning: String? = nil

    // Live touch visualizer state (updated ONLY while visualizer is visible & active)
    private(set) var liveTouches: [TouchSample] = []
    private(set) var currentPhase: EnginePhase = .idle
    private(set) var activeZone: TrackpadZone?
    private(set) var totalFramesProcessed: UInt64 = 0

    // Utilities & system snapshots
    private(set) var frontmostApp: FrontmostAppInfo?
    private(set) var isPausedByExcludedApp: Bool = false
    private(set) var isKeepAwakeActive: Bool = false
    private(set) var activeKeepAwakeDuration: KeepAwakeDuration?
    private(set) var keepAwakeExpiryDate: Date?
    private(set) var isCleanModeActive: Bool = false
    private(set) var cleanModeRemainingSeconds: Int = 0
    private(set) var audioStatus = AudioStatusSnapshot(deviceName: String(localized: "Detecting…"), volume: 0.5, isMuted: false, isControllable: false)
    private(set) var brightnessStatus = BrightnessStatusSnapshot(brightness: 0.5, backendDescription: String(localized: "Detecting…"), isHardwareReadable: false)
    private(set) var hapticBackendStatus: HapticBackendStatus = .systemFallback
    private(set) var recentEvents: [GestureLogEntry] = []
    private(set) var hasCompletedInitialSetup: Bool = false

    // Cross-window menu routing requests
    var requestedTab: EdgePadTab?
    var requestedDiagnosticsSheet = false

    private static let setupCompletedDefaultsKey = "io.github.dadada98hu.edgepad.setupCompleted.v1"
    private struct ResolvedAppMetadata {
        let name: String
        let icon: NSImage?
    }
    private var resolvedAppInfoCache: [String: ResolvedAppMetadata] = [:]

    private let userDefaults: UserDefaults
    private let trackpadMonitor = MultitouchTrackpadMonitor()
    private let hapticEngine = TrackpadHapticEngine()
    private let audioController = SystemAudioController()
    private let brightnessController = SystemBrightnessController()
    private let keepAwakeController = KeepAwakeController()
    private let frontmostWatcher = FrontmostAppWatcher()
    private let hudController = FloatingHUDPanelController()
    private let cleanModeOverlay = CleanModeOverlayController()
    private let workspaceObservers = NotificationObserverBox(center: NSWorkspace.shared.notificationCenter)
    private let appObservers = NotificationObserverBox(center: NotificationCenter.default)
    private var eventTap: CursorFreezeEventTap?
    private var runtimeBridge: GestureRuntimeBridge?

    private var permissionPollTask: Task<Void, Never>?
    private var cleanModeTimerTask: Task<Void, Never>?
    private var configSaveTask: Task<Void, Never>?
    private var outputStreamTask: Task<Void, Never>?
    private var outputContinuation: AsyncStream<[GestureOutput]>.Continuation?
    private var visualizerStreamTask: Task<Void, Never>?
    private var visualizerContinuation: AsyncStream<VisualizerFrameSnapshot>.Continuation?
    private var hapticStepTracker = HapticStepTracker()
    private var hapticSyncGeneration: UInt64 = 0
    private var visualizerObserverCount: Int = 0
    private var didStart = false

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        self.configuration = EdgePadConfigStorage.load(from: userDefaults)
        self.hasCompletedInitialSetup = userDefaults.bool(forKey: Self.setupCompletedDefaultsKey)
        keepAwakeController.onStateChanged = { [weak self] active, duration, expiry in
            self?.isKeepAwakeActive = active
            self?.activeKeepAwakeDuration = duration
            self?.keepAwakeExpiryDate = expiry
        }
        refreshLoginItemState()
        refreshSystemSnapshots()
    }

    func markInitialSetupCompleted() {
        guard !hasCompletedInitialSetup else { return }
        hasCompletedInitialSetup = true
        userDefaults.set(true, forKey: Self.setupCompletedDefaultsKey)
    }

    func runningAppExclusionCandidates() -> [FrontmostAppInfo] {
        let selfBundleID = Bundle.main.bundleIdentifier
        let excluded = Set(configuration.excludedBundleIDs)
        var seen = Set<String>()
        var results: [FrontmostAppInfo] = []

        for app in NSWorkspace.shared.runningApplications {
            guard app.activationPolicy == .regular,
                  let bundleID = app.bundleIdentifier,
                  bundleID != selfBundleID,
                  !excluded.contains(bundleID),
                  seen.insert(bundleID).inserted else {
                continue
            }
            let name = app.localizedName?.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedName = (name?.isEmpty == false ? name! : displayName(forExcludedBundleID: bundleID))
            results.append(FrontmostAppInfo(name: resolvedName, bundleIdentifier: bundleID))
        }

        return results.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func displayName(forExcludedBundleID bundleID: String) -> String {
        resolveExcludedAppMetadata(bundleID).name
    }

    func appIcon(forExcludedBundleID bundleID: String) -> NSImage? {
        resolveExcludedAppMetadata(bundleID).icon
    }

    private func resolveExcludedAppMetadata(_ bundleID: String) -> ResolvedAppMetadata {
        if let cached = resolvedAppInfoCache[bundleID] {
            return cached
        }
        let knownNames: [String: String] = [
            "org.blenderfoundation.blender": "Blender",
            "com.adobe.Photoshop": "Adobe Photoshop",
            "com.valvesoftware.steam": "Steam",
            "com.apple.dt.Xcode": "Xcode",
        ]
        var resolvedName = knownNames[bundleID]
        var iconPath: String?

        if let running = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == bundleID }) {
            if let name = running.localizedName, !name.isEmpty {
                resolvedName = name
            }
            iconPath = running.bundleURL?.path
        }

        if iconPath == nil, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            iconPath = url.path
            if resolvedName == nil, let bundle = Bundle(url: url) {
                let localized = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
                    ?? bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
                if let localized, !localized.isEmpty {
                    resolvedName = localized
                } else {
                    resolvedName = url.deletingPathExtension().lastPathComponent
                }
            }
        }

        let resolvedIcon: NSImage?
        if let iconPath {
            let icon = NSWorkspace.shared.icon(forFile: iconPath)
            icon.size = NSSize(width: 18, height: 18)
            resolvedIcon = icon
        } else {
            resolvedIcon = nil
        }

        let entry = ResolvedAppMetadata(name: resolvedName ?? bundleID, icon: resolvedIcon)
        resolvedAppInfoCache[bundleID] = entry
        return entry
    }

    func setVisualizerVisible(_ visible: Bool) {
        visualizerObserverCount = max(0, visualizerObserverCount + (visible ? 1 : -1))
        let isNowVisible = visualizerObserverCount > 0
        runtimeBridge?.setVisualizerVisible(isNowVisible)
        if !isNowVisible {
            liveTouches = []
            currentPhase = .idle
            activeZone = nil
        }
    }

    func start() {
        guard !didStart else { return }
        didStart = true

        let tap = CursorFreezeEventTap(
            onCleanModeUnlockRequested: { [weak self] in
                Task { @MainActor in
                    self?.stopCleanMode(showHUD: true)
                }
            },
            onCleanModeEscProgress: { [weak self] remainingExpiries in
                Task { @MainActor in
                    guard let self, self.isCleanModeActive else { return }
                    self.cleanModeOverlay.updateEscProgress(remainingExpiries: remainingExpiries)
                    self.performActionHaptic()
                }
            },
            onTapDisabledByUserInput: { [weak self] in
                Task { @MainActor in
                    guard let self else { return }
                    self.isAccessibilityGranted = CursorFreezeEventTap.isAccessibilityGranted
                    self.isEventTapActive = false
                    if self.isCleanModeActive {
                        self.stopCleanMode(showHUD: false)
                    }
                    if !self.isAccessibilityGranted {
                        self.eventTap?.stop()
                    }
                }
            }
        )
        self.eventTap = tap
        let tapSharedState = tap.sharedState

        // Stream 1: Lossless unbounded stream for discrete gesture outputs.
        let (outStream, outContinuation) = AsyncStream<[GestureOutput]>.makeStream(
            bufferingPolicy: .unbounded
        )
        outputContinuation = outContinuation
        outputStreamTask = Task { @MainActor [weak self] in
            for await outputs in outStream {
                guard !Task.isCancelled else { break }
                for output in outputs {
                    self?.executeGestureOutput(output)
                }
            }
        }

        // Stream 2: Latest-only telemetry stream emitted ONLY while visualizer is visible.
        let (visStream, visContinuation) = AsyncStream<VisualizerFrameSnapshot>.makeStream(
            bufferingPolicy: .bufferingNewest(1)
        )
        visualizerContinuation = visContinuation
        visualizerStreamTask = Task { @MainActor [weak self] in
            for await snap in visStream {
                guard !Task.isCancelled else { break }
                guard let self, self.visualizerObserverCount > 0 else { continue }
                self.liveTouches = snap.touches
                self.currentPhase = snap.phase
                self.activeZone = snap.activeZone
                self.totalFramesProcessed = snap.totalFramesProcessed
            }
        }

        let bridge = GestureRuntimeBridge(
            onFreezeChanged: { frozen, timestamp in
                tapSharedState.setCursorFrozen(frozen, timestamp: timestamp)
            },
            onOutputs: { outputs in
                outContinuation.yield(outputs)
            },
            onVisualizerFrame: { snapshot in
                visContinuation.yield(snapshot)
            }
        )
        bridge.updateConfiguration(configuration)
        bridge.setVisualizerVisible(visualizerObserverCount > 0)
        self.runtimeBridge = bridge

        trackpadMonitor.onBeforeRefresh = { [weak bridge] in
            bridge?.resetEngine()
        }
        trackpadMonitor.onDevicesChanged = { [weak self] valid, ignored in
            guard let self else { return }
            self.detectedTrackpads = valid
            self.ignoredSensors = ignored
            self.monitorStatusMessage = self.trackpadMonitor.lastStatusMessage
            self.syncHapticDevices(valid)
        }
        trackpadMonitor.start(receiver: bridge)
        detectedTrackpads = trackpadMonitor.detectedTrackpads
        ignoredSensors = trackpadMonitor.ignoredSensors
        monitorStatusMessage = trackpadMonitor.lastStatusMessage

        audioController.onOutputDeviceChanged = { [weak self] in
            guard let self else { return }
            self.audioStatus = self.audioController.snapshot()
        }

        brightnessController.onDisplaysChanged = { [weak self] in
            guard let self else { return }
            self.brightnessStatus = self.brightnessController.currentBrightness()
        }

        frontmostWatcher.onAppChanged = { [weak self] info in
            self?.frontmostApp = info
            self?.recomputeAppExclusionPause()
        }
        frontmostWatcher.start()

        installLifecycleObservers()
        refreshAccessibilityAndArmTap()
        startPermissionWatcherIfNeeded()
        refreshSystemSnapshots()
        appendLog(title: String(localized: "Engine Ready"), detail: monitorStatusMessage, symbolName: "checkmark.circle.fill")
        AppLogger.general.info("EdgePad coordinator started")
    }

    func stop() {
        flushPendingConfigurationSave()
        permissionPollTask?.cancel()
        permissionPollTask = nil
        outputContinuation?.finish()
        outputContinuation = nil
        outputStreamTask?.cancel()
        outputStreamTask = nil
        visualizerContinuation?.finish()
        visualizerContinuation = nil
        visualizerStreamTask?.cancel()
        visualizerStreamTask = nil
        workspaceObservers.removeAll()
        appObservers.removeAll()
        stopCleanMode(showHUD: false)
        keepAwakeController.deactivate(notify: false)
        frontmostWatcher.stop()
        trackpadMonitor.stop()
        hapticStepTracker.reset()
        hapticSyncGeneration &+= 1
        hapticEngine.stop()
        hapticBackendStatus = .systemFallback
        runtimeBridge?.resetEngine()
        MediaKeyDispatcher.resetScrollResidual()
        eventTap?.stop()
        eventTap = nil
        hudController.hide()
        didStart = false
        AppLogger.general.info("EdgePad coordinator stopped")
    }

    private func installLifecycleObservers() {
        workspaceObservers.removeAll()
        appObservers.removeAll()

        let wsCenter = NSWorkspace.shared.notificationCenter
        let sleepNames: [Notification.Name] = [
            NSWorkspace.willSleepNotification,
            NSWorkspace.screensDidSleepNotification,
            NSWorkspace.sessionDidResignActiveNotification
        ]
        for name in sleepNames {
            let token = wsCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if self.isCleanModeActive {
                        self.stopCleanMode(showHUD: false)
                    }
                    self.hapticStepTracker.reset()
                    self.runtimeBridge?.resetEngine()
                }
            }
            workspaceObservers.add(token)
        }

        let activeToken = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.refreshLoginItemState()
                self.refreshAccessibilityAndArmTap()
                self.refreshSystemSnapshots()
            }
        }
        appObservers.add(activeToken)
    }

    private func scheduleDebouncedConfigurationSave(_ config: EdgePadConfiguration) {
        // Immediate save if running isolated in unit tests (coordinator never started) so sync test checks pass.
        guard didStart else {
            EdgePadConfigStorage.save(config, to: userDefaults)
            return
        }
        configSaveTask?.cancel()
        let defaults = userDefaults
        configSaveTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(250), tolerance: .milliseconds(50))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            EdgePadConfigStorage.save(config, to: defaults)
            self?.configSaveTask = nil
        }
    }

    private func flushPendingConfigurationSave() {
        configSaveTask?.cancel()
        configSaveTask = nil
        EdgePadConfigStorage.save(configuration, to: userDefaults)
    }

    // MARK: - User Actions & Diagnostics

    func refreshHardwareAndStatus() {
        trackpadMonitor.refreshDevices()
        detectedTrackpads = trackpadMonitor.detectedTrackpads
        ignoredSensors = trackpadMonitor.ignoredSensors
        monitorStatusMessage = trackpadMonitor.lastStatusMessage
        refreshDiagnosticsSnapshot()
    }

    /// Syncs live telemetry & permission snapshots for Diagnostics without detaching trackpad hardware.
    func refreshDiagnosticsSnapshot() {
        refreshAccessibilityAndArmTap()
        refreshSystemSnapshots()
        refreshLoginItemState()
        totalFramesProcessed = runtimeBridge?.totalFramesProcessed ?? totalFramesProcessed
    }

    func requestAccessibilityPermission() {
        CursorFreezeEventTap.requestAccessibilityPrompt()
        CursorFreezeEventTap.openAccessibilitySettings()
        startPermissionWatcherIfNeeded(resetBudget: true)
    }

    func openAccessibilitySettings() {
        CursorFreezeEventTap.openAccessibilitySettings()
        startPermissionWatcherIfNeeded(resetBudget: true)
    }

    func openLoginItemsSettings() {
        LoginItemController.openSystemSettingsLoginItems()
    }

    func setLoginItemEnabled(_ enabled: Bool) {
        do {
            try LoginItemController.setEnabled(enabled)
            appendLog(
                title: enabled ? String(localized: "Launch at Login Enabled") : String(localized: "Launch at Login Disabled"),
                detail: String(localized: "Login item updated"),
                symbolName: "power.circle.fill"
            )
        } catch {
            AppLogger.general.error("SMAppService update failed: \(error.localizedDescription, privacy: .public)")
            appendLog(
                title: String(localized: "Login Item Error"),
                detail: error.localizedDescription,
                symbolName: "exclamationmark.triangle.fill"
            )
        }
        refreshLoginItemState()
    }

    func resetConfigurationToDefaults(undoManager: UndoManager? = nil) {
        let previous = configuration
        configuration = .default
        registerConfigurationUndo(previous: previous, actionName: String(localized: "Reset Settings"), undoManager: undoManager)
        appendLog(title: String(localized: "Defaults Restored"), detail: String(localized: "Left Brightness · Right Volume · Top-Left Play/Pause · Top-Right Mute"), symbolName: "arrow.counterclockwise")
    }

    func addExcludedBundleID(_ bundleID: String, undoManager: UndoManager? = nil) {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !configuration.excludedBundleIDs.contains(trimmed) else { return }
        configuration.excludedBundleIDs.append(trimmed)
        if let undoManager {
            undoManager.registerUndo(withTarget: self) { [weak undoManager] target in
                target.removeExcludedBundleID(trimmed, undoManager: undoManager)
            }
            if !undoManager.isUndoing && !undoManager.isRedoing {
                undoManager.setActionName(String(localized: "Add Excluded App"))
            }
        }
    }

    func removeExcludedBundleID(_ bundleID: String, undoManager: UndoManager? = nil) {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, configuration.excludedBundleIDs.contains(trimmed) else { return }
        configuration.excludedBundleIDs.removeAll { $0 == trimmed }
        if let undoManager {
            undoManager.registerUndo(withTarget: self) { [weak undoManager] target in
                target.addExcludedBundleID(trimmed, undoManager: undoManager)
            }
            if !undoManager.isUndoing && !undoManager.isRedoing {
                undoManager.setActionName(String(localized: "Remove Excluded App"))
            }
        }
    }

    private func registerConfigurationUndo(previous: EdgePadConfiguration, actionName: String, undoManager: UndoManager?) {
        guard let undoManager else { return }
        let current = configuration
        undoManager.registerUndo(withTarget: self) { [weak undoManager] target in
            target.configuration = previous
            target.registerConfigurationUndo(previous: current, actionName: actionName, undoManager: undoManager)
        }
        if !undoManager.isUndoing && !undoManager.isRedoing {
            undoManager.setActionName(actionName)
        }
    }

    func activateKeepAwake(duration: KeepAwakeDuration) {
        let started = keepAwakeController.activate(duration: duration)
        guard started else {
            showBadgeHUD(
                symbolName: "exclamationmark.triangle.fill",
                title: String(localized: "Keep Awake Unavailable"),
                subtitle: String(localized: "Could not create macOS power assertion"),
                accentColorName: "red"
            )
            appendLog(
                title: String(localized: "Keep Awake Unavailable"),
                detail: String(localized: "Could not create macOS power assertion"),
                symbolName: "exclamationmark.triangle.fill"
            )
            return
        }
        showBadgeHUD(
            symbolName: "cup.and.saucer.fill",
            title: String(localized: "Keep Awake Enabled"),
            subtitle: duration.localizedTitle,
            accentColorName: "teal"
        )
        appendLog(title: String(localized: "Keep Awake Enabled"), detail: duration.localizedTitle, symbolName: "cup.and.saucer.fill")
    }

    func deactivateKeepAwake() {
        keepAwakeController.deactivate(notify: true)
        showBadgeHUD(
            symbolName: "moon.zzz.fill",
            title: String(localized: "Keep Awake Off"),
            subtitle: String(localized: "Normal display sleep restored"),
            accentColorName: "accent"
        )
        appendLog(title: String(localized: "Keep Awake Off"), detail: String(localized: "Normal display sleep restored"), symbolName: "moon.zzz.fill")
    }

    func toggleKeepAwake() {
        if isKeepAwakeActive {
            deactivateKeepAwake()
        } else {
            activateKeepAwake(duration: .hour1)
        }
    }

    func startCleanMode(durationSeconds: Int = 60) {
        let clampedDuration = max(durationSeconds, 5)
        if CursorFreezeEventTap.isSecureEventInputEnabled {
            showBadgeHUD(
                symbolName: "lock.shield",
                title: String(localized: "Secure Input Active"),
                subtitle: String(localized: "Leave password fields before starting Clean Mode"),
                accentColorName: "red"
            )
            appendLog(
                title: String(localized: "Secure Input Active"),
                detail: String(localized: "Leave password fields before starting Clean Mode"),
                symbolName: "lock.shield"
            )
            return
        }

        refreshAccessibilityAndArmTap()
        guard isAccessibilityGranted,
              let tap = eventTap,
              tap.setCleanModeActive(true, durationSeconds: Double(clampedDuration)) else {
            isEventTapActive = false
            showBadgeHUD(
                symbolName: "lock.shield",
                title: String(localized: "Accessibility Required"),
                subtitle: String(localized: "Event tap inactive; lock aborted safely"),
                accentColorName: "red"
            )
            requestAccessibilityPermission()
            return
        }
        isEventTapActive = true
        isCleanModeActive = true
        cleanModeRemainingSeconds = clampedDuration
        runtimeBridge?.setCleanModeActive(true)
        cleanModeOverlay.show(remainingSeconds: clampedDuration)
        appendLog(title: String(localized: "Clean Mode Enabled"), detail: String(localized: "Auto-unlocks in \(clampedDuration)s"), symbolName: "keyboard.badge.ellipsis")

        let deadline = CACurrentMediaTime() + Double(clampedDuration)
        cleanModeTimerTask?.cancel()
        cleanModeTimerTask = Task { [weak self] in
            while !Task.isCancelled {
                let remaining = Int(ceil(deadline - CACurrentMediaTime()))
                guard remaining > 0 else {
                    self?.stopCleanMode(showHUD: true)
                    return
                }
                if let self, remaining != self.cleanModeRemainingSeconds {
                    self.cleanModeRemainingSeconds = remaining
                    self.cleanModeOverlay.update(remainingSeconds: remaining)
                }
                do {
                    try await Task.sleep(for: .milliseconds(500))
                } catch {
                    return
                }
            }
        }
    }

    func stopCleanMode(showHUD: Bool) {
        cleanModeTimerTask?.cancel()
        cleanModeTimerTask = nil
        guard isCleanModeActive else { return }
        isCleanModeActive = false
        cleanModeRemainingSeconds = 0
        eventTap?.setCleanModeActive(false)
        isEventTapActive = eventTap?.isTapInstalled ?? false
        runtimeBridge?.setCleanModeActive(false)
        cleanModeOverlay.hide()
        if showHUD {
            showBadgeHUD(
                symbolName: "lock.open.fill",
                title: String(localized: "Clean Mode Unlocked"),
                subtitle: String(localized: "Keyboard and trackpad input restored"),
                accentColorName: "teal"
            )
            appendLog(title: String(localized: "Clean Mode Unlocked"), detail: String(localized: "Normal input restored"), symbolName: "lock.open.fill")
        }
    }

    func previewVolumeHUD() {
        let snap = audioController.snapshot()
        audioStatus = snap
        let vol = Double(snap.isControllable ? snap.volume : 0.72)
        hudController.show(
            HUDPayload(
                symbolName: volumeSymbol(for: vol, isMuted: snap.isMuted),
                title: EdgeSlideAction.volume.localizedTitle,
                accentColorName: "accent",
                style: .meter(value: vol, isMuted: snap.isMuted)
            ),
            autoHideAfter: configuration.hudAutoHideDelay
        )
    }

    func previewBrightnessHUD() {
        let snap = brightnessController.currentBrightness()
        brightnessStatus = snap
        let value = Double(snap.isHardwareReadable ? snap.brightness : 0.65)
        hudController.show(
            HUDPayload(
                symbolName: value < 0.35 ? "sun.min.fill" : "sun.max.fill",
                title: EdgeSlideAction.brightness.localizedTitle,
                accentColorName: "amber",
                style: .meter(value: value, isMuted: false)
            ),
            autoHideAfter: configuration.hudAutoHideDelay
        )
    }

    /// Non-destructive badge HUD preview for corner hitboxes (safe for keyboard/VoiceOver inspection).
    func previewCornerAction(corner: CornerPosition, action: CornerAction) {
        guard action != .disabled else { return }
        hudController.show(
            HUDPayload(
                symbolName: action.symbolName,
                title: action.localizedTitle,
                accentColorName: "accent",
                style: .badge(subtitle: corner.localizedTitle)
            ),
            autoHideAfter: configuration.hudAutoHideDelay
        )
    }

    func clearLogs() {
        recentEvents.removeAll()
    }

    func copyDiagnosticsToPasteboard() {
        refreshDiagnosticsSnapshot()
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.2.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        let osVersion = ProcessInfo.processInfo.operatingSystemVersionString
        let header = [
            "EdgePad \(version) (Build \(build)) · macOS \(osVersion)",
            "Monitor: \(monitorStatusMessage)",
            "Trackpads: \(detectedTrackpads.count), Filtered Sensors: \(ignoredSensors.count)",
            "Frames Processed: \(totalFramesProcessed)",
            "Accessibility: \(isAccessibilityGranted), EventTap: \(isEventTapActive)",
            "Audio: \(audioStatus.deviceName) (\(Int((audioStatus.volume * 100).rounded()))%, muted=\(audioStatus.isMuted), controllable=\(audioStatus.isControllable))",
            "Brightness: \(brightnessStatus.backendDescription) (\(Int((brightnessStatus.brightness * 100).rounded()))%)",
            "Haptics: \(hapticBackendStatus.diagnosticSummary) (enabled=\(configuration.hapticFeedbackEnabled), strength=\(Int((configuration.hapticStrength * 100).rounded()))%)",
            "Recent Events (\(recentEvents.count)):"
        ]
        let eventLines = recentEvents.prefix(15).map { entry in
            "  - [\(entry.timestamp.ISO8601Format())] \(entry.title): \(entry.detail)"
        }
        Task.detached(priority: .utility) {
            let osLogs = AppLogger.recentDiagnosticLines(minutes: 10).suffix(25)
            let fullReport = (header + eventLines + ["OSLog (Last 10m):"] + osLogs).joined(separator: "\n")
            await MainActor.run {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(fullReport, forType: .string)
            }
        }
    }

    // MARK: - Gesture Execution

    private func executeGestureOutput(_ output: GestureOutput) {
        switch output {
        case .edgeSlideDelta(_, let action, let delta):
            switch action {
            case .disabled:
                break
            case .volume:
                let snap = audioController.adjustVolume(by: Float(delta))
                audioStatus = snap
                if snap.isControllable {
                    triggerStepHaptic(forNormalizedValue: Double(snap.volume))
                    if configuration.showFloatingHUD {
                        hudController.show(
                            HUDPayload(
                                symbolName: volumeSymbol(for: Double(snap.volume), isMuted: snap.isMuted),
                                title: EdgeSlideAction.volume.localizedTitle,
                                accentColorName: "accent",
                                style: .meter(value: Double(snap.volume), isMuted: snap.isMuted)
                            ),
                            autoHideAfter: configuration.hudAutoHideDelay
                        )
                    }
                } else if configuration.showFloatingHUD {
                    showBadgeHUD(
                        symbolName: delta >= 0 ? "speaker.plus.fill" : "speaker.minus.fill",
                        title: String(localized: "System Volume (Stepped)"),
                        subtitle: snap.deviceName,
                        accentColorName: "accent"
                    )
                }
            case .brightness:
                let snap = brightnessController.adjustBrightness(by: Float(delta))
                brightnessStatus = snap
                triggerStepHaptic(forNormalizedValue: Double(snap.brightness))
                if configuration.showFloatingHUD {
                    hudController.show(
                        HUDPayload(
                            symbolName: snap.brightness < 0.35 ? "sun.min.fill" : "sun.max.fill",
                            title: EdgeSlideAction.brightness.localizedTitle,
                            accentColorName: "amber",
                            style: .meter(value: Double(snap.brightness), isMuted: false)
                        ),
                        autoHideAfter: configuration.hudAutoHideDelay
                    )
                }
            case .scroll:
                if MediaKeyDispatcher.canPostSyntheticEvents {
                    MediaKeyDispatcher.postSmoothVerticalScroll(deltaNormalized: delta)
                }
            }

        case .edgeSlideEnded(let side, let action):
            hapticStepTracker.reset()
            if action == .scroll {
                MediaKeyDispatcher.resetScrollResidual()
            }
            let detail: String
            switch action {
            case .volume:
                let pct = Int((audioStatus.volume * 100).rounded())
                detail = String(localized: "Volume \(pct)%")
                EdgePadAccessibilityAnnouncer.announce(
                    String(localized: "\(EdgeSlideAction.volume.localizedTitle), \(Double(audioStatus.volume).formatted(.percent.precision(.fractionLength(0))))"),
                    priority: .medium
                )
            case .brightness:
                let pct = Int((brightnessStatus.brightness * 100).rounded())
                detail = String(localized: "Brightness \(pct)%")
                EdgePadAccessibilityAnnouncer.announce(
                    String(localized: "\(EdgeSlideAction.brightness.localizedTitle), \(Double(brightnessStatus.brightness).formatted(.percent.precision(.fractionLength(0))))"),
                    priority: .medium
                )
            case .scroll:
                detail = String(localized: "Precision scroll ended")
            case .disabled:
                detail = ""
            }
            if !detail.isEmpty {
                appendLog(title: "\(side.localizedTitle) · \(action.localizedTitle)", detail: detail, symbolName: action.symbolName)
            }

        case .cornerTriggered(let corner, let action):
            performActionHaptic()
            executeCornerAction(corner: corner, action: action)

        case .threeFingerMiddleClick:
            guard MediaKeyDispatcher.canPostSyntheticEvents else {
                showBadgeHUD(
                    symbolName: "lock.shield",
                    title: String(localized: "Accessibility Required"),
                    subtitle: String(localized: "Grant Accessibility to enable 3-finger middle click"),
                    accentColorName: "red"
                )
                return
            }
            performActionHaptic()
            _ = MediaKeyDispatcher.postMiddleClickAtCurrentCursor()
            appendLog(title: EnginePhase.threeFingerCandidate.localizedLabel, detail: String(localized: "Middle-click dispatched"), symbolName: "computermouse.fill")
        }
    }

    private func executeCornerAction(corner: CornerPosition, action: CornerAction) {
        switch action {
        case .disabled:
            break
        case .playPause:
            MediaKeyDispatcher.postMediaKey(.playPause)
            showBadgeHUD(symbolName: "playpause.fill", title: CornerAction.playPause.localizedTitle, subtitle: corner.localizedTitle, accentColorName: "accent")
            appendLog(title: String(localized: "\(corner.localizedTitle) Triggered"), detail: CornerAction.playPause.localizedTitle, symbolName: "playpause.fill")
        case .toggleMute:
            let snap = audioController.toggleMute()
            audioStatus = snap
            if configuration.showFloatingHUD {
                hudController.show(
                    HUDPayload(
                        symbolName: volumeSymbol(for: Double(snap.volume), isMuted: snap.isMuted),
                        title: snap.isMuted ? String(localized: "Muted") : String(localized: "Unmuted"),
                        accentColorName: snap.isMuted ? "red" : "accent",
                        style: .meter(value: Double(snap.volume), isMuted: snap.isMuted)
                    ),
                    autoHideAfter: configuration.hudAutoHideDelay
                )
            }
            appendLog(title: String(localized: "\(corner.localizedTitle) Triggered"), detail: snap.isMuted ? String(localized: "Muted") : String(localized: "Audio restored"), symbolName: "speaker.slash.fill")
        case .nextTrack:
            MediaKeyDispatcher.postMediaKey(.nextTrack)
            showBadgeHUD(symbolName: "forward.end.fill", title: CornerAction.nextTrack.localizedTitle, subtitle: corner.localizedTitle, accentColorName: "accent")
            appendLog(title: String(localized: "\(corner.localizedTitle) Triggered"), detail: CornerAction.nextTrack.localizedTitle, symbolName: "forward.end.fill")
        case .previousTrack:
            MediaKeyDispatcher.postMediaKey(.previousTrack)
            showBadgeHUD(symbolName: "backward.end.fill", title: CornerAction.previousTrack.localizedTitle, subtitle: corner.localizedTitle, accentColorName: "accent")
            appendLog(title: String(localized: "\(corner.localizedTitle) Triggered"), detail: CornerAction.previousTrack.localizedTitle, symbolName: "backward.end.fill")
        case .toggleKeepAwake:
            toggleKeepAwake()
        case .startCleanMode:
            startCleanMode()
        case .toggleDimScreen:
            let snap = brightnessController.toggleDimScreen()
            brightnessStatus = snap
            if configuration.showFloatingHUD {
                hudController.show(
                    HUDPayload(
                        symbolName: snap.brightness <= 0.12 ? "moon.stars.fill" : "sun.max.fill",
                        title: snap.brightness <= 0.12 ? String(localized: "Screen Dimmed") : String(localized: "Brightness Restored"),
                        accentColorName: "amber",
                        style: .meter(value: Double(snap.brightness), isMuted: false)
                    ),
                    autoHideAfter: configuration.hudAutoHideDelay
                )
            }
            appendLog(title: String(localized: "\(corner.localizedTitle) Triggered"), detail: String(localized: "Brightness \(Int((snap.brightness * 100).rounded()))%"), symbolName: "moon.stars.fill")
        }
    }

    // MARK: - Helpers

    private func showBadgeHUD(symbolName: String, title: String, subtitle: String, accentColorName: String) {
        guard configuration.showFloatingHUD else { return }
        hudController.show(
            HUDPayload(
                symbolName: symbolName,
                title: title,
                accentColorName: accentColorName,
                style: .badge(subtitle: subtitle)
            ),
            autoHideAfter: configuration.hudAutoHideDelay
        )
    }

    private func volumeSymbol(for volume: Double, isMuted: Bool) -> String {
        if isMuted || volume <= 0.005 { return "speaker.slash.fill" }
        if volume < 0.34 { return "speaker.wave.1.fill" }
        if volume < 0.67 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    func previewHapticDetent() {
        performHaptic(.notch)
    }

    private func syncHapticDevices(_ descriptors: [TrackpadSurfaceDescriptor]) {
        hapticSyncGeneration &+= 1
        let generation = hapticSyncGeneration
        hapticEngine.syncDevices(descriptors) { [weak self] status in
            guard let self, self.didStart, self.hapticSyncGeneration == generation else { return }
            self.hapticBackendStatus = status
        }
    }

    private func triggerStepHaptic(forNormalizedValue value: Double) {
        guard configuration.hapticFeedbackEnabled else { return }
        if let detent = hapticStepTracker.evaluate(normalizedValue: value) {
            performHaptic(detent)
        }
    }

    private func performActionHaptic() {
        performHaptic(.firm)
    }

    private func performHaptic(_ detent: HapticDetent) {
        guard configuration.hapticFeedbackEnabled else { return }
        let preferredDeviceID = trackpadMonitor.deviceID(forDeviceKey: runtimeBridge?.lastOutputDeviceKey)
        hapticEngine.perform(
            detent,
            strength: configuration.hapticStrength,
            preferredDeviceID: preferredDeviceID
        )
    }

    private func refreshAccessibilityAndArmTap() {
        isAccessibilityGranted = CursorFreezeEventTap.isAccessibilityGranted
        if isAccessibilityGranted {
            isEventTapActive = eventTap?.startIfAuthorized(cleanMode: isCleanModeActive) ?? false
        } else {
            if isCleanModeActive {
                stopCleanMode(showHUD: false)
            }
            eventTap?.stop()
            isEventTapActive = false
        }
    }

    private func startPermissionWatcherIfNeeded(resetBudget: Bool = false) {
        guard !isAccessibilityGranted else { return }
        if resetBudget {
            permissionPollTask?.cancel()
            permissionPollTask = nil
        }
        guard permissionPollTask == nil else { return }
        permissionPollTask = Task { [weak self] in
            // Poll up to ~2 minutes with energy-friendly tolerance; app activation also re-checks anytime.
            for _ in 0..<80 {
                do {
                    try await Task.sleep(for: .seconds(1.5), tolerance: .milliseconds(500))
                } catch {
                    return
                }
                guard !Task.isCancelled, let self, self.didStart else { return }
                if CursorFreezeEventTap.isAccessibilityGranted {
                    self.refreshAccessibilityAndArmTap()
                    self.appendLog(title: String(localized: "Accessibility Granted"), detail: String(localized: "Pointer freeze and Clean Mode are now active"), symbolName: "checkmark.shield.fill")
                    self.permissionPollTask = nil
                    return
                }
            }
            self?.permissionPollTask = nil
        }
    }

    private func recomputeAppExclusionPause() {
        let excluded: Bool
        if let bundleID = frontmostApp?.bundleIdentifier {
            excluded = configuration.excludedBundleIDs.contains(bundleID)
        } else {
            excluded = false
        }
        isPausedByExcludedApp = excluded
        runtimeBridge?.setPausedByExcludedApp(excluded)
    }

    private func refreshSystemSnapshots() {
        audioStatus = audioController.snapshot()
        brightnessStatus = brightnessController.currentBrightness()
    }

    private func refreshLoginItemState() {
        isLoginItemEnabled = LoginItemController.isEnabled
        loginItemRequiresApproval = LoginItemController.requiresApproval
        loginItemStatusDescription = LoginItemController.statusDescription
        loginItemStatusWarning = LoginItemController.statusWarning
    }

    private func appendLog(title: String, detail: String, symbolName: String) {
        let entry = GestureLogEntry(title: title, detail: detail, symbolName: symbolName)
        recentEvents.insert(entry, at: 0)
        if recentEvents.count > 30 {
            recentEvents.removeLast(recentEvents.count - 30)
        }
    }
}
