import AppKit
import EdgePadCore
import Foundation
import os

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
            EdgePadConfigStorage.save(clamped, to: userDefaults)
            runtimeBridge?.updateConfiguration(clamped)
            recomputeAppExclusionPause()
        }
    }

    // Live hardware & permission telemetry
    private(set) var detectedTrackpads: [TrackpadSurfaceDescriptor] = []
    private(set) var ignoredSensors: [TrackpadSurfaceDescriptor] = []
    private(set) var monitorStatusMessage: String = String(localized: "Initializing…")
    private(set) var isAccessibilityGranted: Bool = false
    private(set) var isEventTapActive: Bool = false
    private(set) var isLoginItemEnabled: Bool = false
    private(set) var loginItemStatusDescription: String = ""
    private(set) var loginItemStatusWarning: String? = nil

    // Live touch visualizer state
    private(set) var liveTouches: [TouchSample] = []
    private(set) var currentPhase: EnginePhase = .idle
    private(set) var activeZone: TrackpadZone?
    private(set) var totalFramesProcessed: UInt64 = 0

    // Utilities & system snapshots
    private(set) var frontmostApp: FrontmostAppInfo?
    private(set) var isPausedByExcludedApp: Bool = false
    private(set) var isKeepAwakeActive: Bool = false
    private(set) var keepAwakeExpiryDate: Date?
    private(set) var isCleanModeActive: Bool = false
    private(set) var cleanModeRemainingSeconds: Int = 0
    private(set) var audioStatus = AudioStatusSnapshot(deviceName: String(localized: "Detecting…"), volume: 0.5, isMuted: false, isControllable: false)
    private(set) var brightnessStatus = BrightnessStatusSnapshot(brightness: 0.5, backendDescription: String(localized: "Detecting…"), isHardwareReadable: false)
    private(set) var recentEvents: [GestureLogEntry] = []
    private(set) var hasCompletedInitialSetup: Bool = false

    private static let setupCompletedDefaultsKey = "io.github.dadada98hu.edgepad.setupCompleted.v1"
    private var resolvedAppInfoCache: [String: (name: String, iconPath: String?)] = [:]

    private let userDefaults: UserDefaults
    private let trackpadMonitor = MultitouchTrackpadMonitor()
    private let audioController = SystemAudioController()
    private let brightnessController = SystemBrightnessController()
    private let keepAwakeController = KeepAwakeController()
    private let frontmostWatcher = FrontmostAppWatcher()
    private let hudController = FloatingHUDPanelController()
    private let cleanModeOverlay = CleanModeOverlayController()
    private var eventTap: CursorFreezeEventTap?
    private var runtimeBridge: GestureRuntimeBridge?

    private var permissionPollTask: Task<Void, Never>?
    private var cleanModeTimerTask: Task<Void, Never>?
    private var evaluationStreamTask: Task<Void, Never>?
    private var evaluationContinuation: AsyncStream<(FrameEvaluation, [TouchSample])>.Continuation?
    private var lastHapticStepBucket: Int = -1
    private var visualizerObserverCount: Int = 0
    private var didStart = false

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        self.configuration = EdgePadConfigStorage.load(from: userDefaults)
        self.hasCompletedInitialSetup = userDefaults.bool(forKey: Self.setupCompletedDefaultsKey)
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
        guard let path = resolveExcludedAppMetadata(bundleID).iconPath else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: path)
        icon.size = NSSize(width: 18, height: 18)
        return icon
    }

    private func resolveExcludedAppMetadata(_ bundleID: String) -> (name: String, iconPath: String?) {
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

        let entry = (name: resolvedName ?? bundleID, iconPath: iconPath)
        resolvedAppInfoCache[bundleID] = entry
        return entry
    }

    func setVisualizerVisible(_ visible: Bool) {
        visualizerObserverCount = max(0, visualizerObserverCount + (visible ? 1 : -1))
        runtimeBridge?.setVisualizerVisible(visualizerObserverCount > 0)
        if visualizerObserverCount == 0 {
            liveTouches = []
        }
    }

    func start() {
        guard !didStart else { return }
        didStart = true

        let tap = CursorFreezeEventTap { [weak self] in
            Task { @MainActor in
                self?.stopCleanMode(showHUD: true)
            }
        }
        self.eventTap = tap
        let tapSharedState = tap.sharedState

        let (stream, continuation) = AsyncStream<(FrameEvaluation, [TouchSample])>.makeStream(
            bufferingPolicy: .bufferingNewest(16)
        )
        evaluationContinuation = continuation
        evaluationStreamTask = Task { @MainActor [weak self] in
            for await (evaluation, rawTouches) in stream {
                guard !Task.isCancelled else { break }
                self?.applyFrameEvaluation(evaluation, rawTouches: rawTouches)
            }
        }

        let bridge = GestureRuntimeBridge(
            onFreezeChanged: { frozen, timestamp in
                tapSharedState.setCursorFrozen(frozen, timestamp: timestamp)
            },
            onEvaluation: { evaluation, rawTouches in
                // Bounded FIFO AsyncStream guarantees strict frame ordering with zero per-frame Task churn.
                continuation.yield((evaluation, rawTouches))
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
        }
        trackpadMonitor.start(receiver: bridge)
        detectedTrackpads = trackpadMonitor.detectedTrackpads
        ignoredSensors = trackpadMonitor.ignoredSensors
        monitorStatusMessage = trackpadMonitor.lastStatusMessage

        keepAwakeController.onStateChanged = { [weak self] active, expiry in
            self?.isKeepAwakeActive = active
            self?.keepAwakeExpiryDate = expiry
        }

        frontmostWatcher.onAppChanged = { [weak self] info in
            self?.frontmostApp = info
            self?.recomputeAppExclusionPause()
        }
        frontmostWatcher.start()

        refreshAccessibilityAndArmTap()
        startPermissionWatcherIfNeeded()
        refreshSystemSnapshots()
        appendLog(title: String(localized: "Engine Ready"), detail: monitorStatusMessage, symbolName: "checkmark.circle.fill")
    }

    func stop() {
        permissionPollTask?.cancel()
        permissionPollTask = nil
        evaluationContinuation?.finish()
        evaluationContinuation = nil
        evaluationStreamTask?.cancel()
        evaluationStreamTask = nil
        stopCleanMode(showHUD: false)
        keepAwakeController.deactivate(notify: false)
        frontmostWatcher.stop()
        trackpadMonitor.stop()
        runtimeBridge?.resetEngine()
        eventTap?.stop()
        hudController.hide()
        didStart = false
    }

    // MARK: - User Actions & Diagnostics

    func refreshHardwareAndStatus() {
        trackpadMonitor.refreshDevices()
        detectedTrackpads = trackpadMonitor.detectedTrackpads
        ignoredSensors = trackpadMonitor.ignoredSensors
        monitorStatusMessage = trackpadMonitor.lastStatusMessage
        refreshAccessibilityAndArmTap()
        refreshSystemSnapshots()
        refreshLoginItemState()
        totalFramesProcessed = runtimeBridge?.totalFramesProcessed ?? 0
    }

    func requestAccessibilityPermission() {
        CursorFreezeEventTap.requestAccessibilityPrompt()
        CursorFreezeEventTap.openAccessibilitySettings()
        startPermissionWatcherIfNeeded()
    }

    func openAccessibilitySettings() {
        CursorFreezeEventTap.openAccessibilitySettings()
        startPermissionWatcherIfNeeded()
    }

    func setLoginItemEnabled(_ enabled: Bool) {
        do {
            try LoginItemController.setEnabled(enabled)
            appendLog(
                title: enabled ? String(localized: "Launch at Login Enabled") : String(localized: "Launch at Login Disabled"),
                detail: "SMAppService.mainApp",
                symbolName: "power.circle.fill"
            )
        } catch {
            appendLog(
                title: String(localized: "Login Item Error"),
                detail: error.localizedDescription,
                symbolName: "exclamationmark.triangle.fill"
            )
        }
        refreshLoginItemState()
    }

    func resetConfigurationToDefaults() {
        configuration = .default
        appendLog(title: String(localized: "Defaults Restored"), detail: String(localized: "Left Brightness · Right Volume · Top-Left Play/Pause · Top-Right Mute"), symbolName: "arrow.counterclockwise")
    }

    func addExcludedBundleID(_ bundleID: String) {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !configuration.excludedBundleIDs.contains(trimmed) else { return }
        configuration.excludedBundleIDs.append(trimmed)
    }

    func removeExcludedBundleID(_ bundleID: String) {
        configuration.excludedBundleIDs.removeAll { $0 == bundleID }
    }

    func activateKeepAwake(duration: KeepAwakeDuration) {
        keepAwakeController.activate(duration: duration)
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
        appendLog(title: String(localized: "Keep Awake Off"), detail: "IOPMAssertion released", symbolName: "moon.zzz.fill")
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
        refreshAccessibilityAndArmTap()
        guard isAccessibilityGranted, let tap = eventTap, tap.startIfAuthorized() else {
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
        tap.setCleanModeActive(true, durationSeconds: Double(clampedDuration))
        cleanModeOverlay.show(remainingSeconds: clampedDuration)
        appendLog(title: String(localized: "Clean Mode Enabled"), detail: String(localized: "Auto-unlocks in \(clampedDuration)s"), symbolName: "keyboard.badge.ellipsis")

        cleanModeTimerTask?.cancel()
        cleanModeTimerTask = Task { [weak self] in
            var remaining = clampedDuration
            while remaining > 0 {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                remaining -= 1
                self?.cleanModeRemainingSeconds = remaining
                self?.cleanModeOverlay.update(remainingSeconds: remaining)
            }
            self?.stopCleanMode(showHUD: true)
        }
    }

    func stopCleanMode(showHUD: Bool) {
        cleanModeTimerTask?.cancel()
        cleanModeTimerTask = nil
        guard isCleanModeActive else { return }
        isCleanModeActive = false
        cleanModeRemainingSeconds = 0
        eventTap?.setCleanModeActive(false)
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
                title: String(localized: "System Volume"),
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
                title: String(localized: "Display Brightness"),
                accentColorName: "amber",
                style: .meter(value: value, isMuted: false)
            ),
            autoHideAfter: configuration.hudAutoHideDelay
        )
    }

    func clearLogs() {
        recentEvents.removeAll()
    }

    // MARK: - Frame Handling

    private func applyFrameEvaluation(_ evaluation: FrameEvaluation, rawTouches: [TouchSample]) {
        liveTouches = rawTouches.filter(\.isContactActive)
        currentPhase = evaluation.phase
        activeZone = evaluation.activeZone
        totalFramesProcessed = runtimeBridge?.totalFramesProcessed ?? totalFramesProcessed

        for output in evaluation.outputs {
            executeGestureOutput(output)
        }
    }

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
                                title: String(localized: "System Volume"),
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
                            title: String(localized: "Display Brightness"),
                            accentColorName: "amber",
                            style: .meter(value: Double(snap.brightness), isMuted: false)
                        ),
                        autoHideAfter: configuration.hudAutoHideDelay
                    )
                }
            case .scroll:
                MediaKeyDispatcher.postSmoothVerticalScroll(deltaNormalized: delta)
            }

        case .edgeSlideEnded(let side, let action):
            lastHapticStepBucket = -1
            if action == .scroll {
                MediaKeyDispatcher.resetScrollResidual()
            }
            let detail: String
            switch action {
            case .volume:
                detail = String(localized: "Volume \(Int((audioStatus.volume * 100).rounded()))%")
            case .brightness:
                detail = String(localized: "Brightness \(Int((brightnessStatus.brightness * 100).rounded()))%")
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
            performActionHaptic()
            MediaKeyDispatcher.postMiddleClickAtCurrentCursor()
            appendLog(title: String(localized: "3-Finger Tap"), detail: String(localized: "Middle-click dispatched"), symbolName: "computermouse.fill")
        }
    }

    private func executeCornerAction(corner: CornerPosition, action: CornerAction) {
        switch action {
        case .disabled:
            break
        case .playPause:
            MediaKeyDispatcher.postMediaKey(.playPause)
            showBadgeHUD(symbolName: "playpause.fill", title: String(localized: "Play / Pause"), subtitle: corner.localizedTitle, accentColorName: "accent")
            appendLog(title: String(localized: "\(corner.localizedTitle) Triggered"), detail: String(localized: "Play / Pause"), symbolName: "playpause.fill")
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
            showBadgeHUD(symbolName: "forward.end.fill", title: String(localized: "Next Track"), subtitle: corner.localizedTitle, accentColorName: "accent")
            appendLog(title: String(localized: "\(corner.localizedTitle) Triggered"), detail: String(localized: "Next Track"), symbolName: "forward.end.fill")
        case .previousTrack:
            MediaKeyDispatcher.postMediaKey(.previousTrack)
            showBadgeHUD(symbolName: "backward.end.fill", title: String(localized: "Previous Track"), subtitle: corner.localizedTitle, accentColorName: "accent")
            appendLog(title: String(localized: "\(corner.localizedTitle) Triggered"), detail: String(localized: "Previous Track"), symbolName: "backward.end.fill")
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

    private func triggerStepHaptic(forNormalizedValue value: Double) {
        guard configuration.hapticFeedbackEnabled else { return }
        let bucket = Int((min(max(value, 0), 1) * 16.0).rounded())
        if bucket != lastHapticStepBucket {
            lastHapticStepBucket = bucket
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
    }

    private func performActionHaptic() {
        guard configuration.hapticFeedbackEnabled else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
    }

    private func refreshAccessibilityAndArmTap() {
        isAccessibilityGranted = CursorFreezeEventTap.isAccessibilityGranted
        if isAccessibilityGranted {
            isEventTapActive = eventTap?.startIfAuthorized() ?? false
        } else {
            isEventTapActive = false
        }
    }

    private func startPermissionWatcherIfNeeded() {
        guard !isAccessibilityGranted, permissionPollTask == nil else { return }
        permissionPollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1.5))
                guard let self else { return }
                let granted = CursorFreezeEventTap.isAccessibilityGranted
                if granted {
                    self.refreshAccessibilityAndArmTap()
                    self.appendLog(title: String(localized: "Accessibility Granted"), detail: String(localized: "Cursor freeze and Clean Mode are now active"), symbolName: "checkmark.shield.fill")
                    self.permissionPollTask = nil
                    return
                }
            }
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
