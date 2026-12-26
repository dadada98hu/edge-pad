import AppKit
import CoreFoundation
import EdgePadCore
import Foundation
import IOKit
import os
import QuartzCore

/// Decodes Apple's 96-byte 64-bit `MTTouch` C struct array using explicit byte offsets
/// so decoding is immune to Swift struct field layout reordering across optimization modes.
///
/// 64-bit macOS `MTTouch` ABI offsets:
/// - `frame: Int32`            @ +0
/// - `timestamp: Double`       @ +8  (4B alignment padding at +4)
/// - `identifier: Int32`       @ +16
/// - `state: Int32`            @ +20 (0-based MTTouchState: 2=Hover, 3=MakeTouch, 4=Touching, 5=BreakTouch)
/// - `fingerID: Int32`         @ +24
/// - `handID: Int32`           @ +28
/// - `normalized.pos.x: Float` @ +32
/// - `normalized.pos.y: Float` @ +36
/// - `size: Float`             @ +48
/// - total stride              = 96 bytes
enum RawMTTouchDecoder {
    static let stride = 96
    static let identifierOffset = 16
    static let stateOffset = 20
    static let normalizedXOffset = 32
    static let normalizedYOffset = 36
    static let sizeOffset = 48

    static func decode(
        from basePointer: UnsafeRawPointer,
        count: Int,
        timestamp: Double
    ) -> [TouchSample] {
        let safeCount = min(max(count, 0), 16)
        guard safeCount > 0, timestamp.isFinite else { return [] }
        var samples: [TouchSample] = []
        samples.reserveCapacity(safeCount)

        for index in 0..<safeCount {
            let entryOffset = index * stride
            let identifier = basePointer.loadUnaligned(fromByteOffset: entryOffset + identifierOffset, as: Int32.self)
            let stateRaw = basePointer.loadUnaligned(fromByteOffset: entryOffset + stateOffset, as: Int32.self)
            let posX = basePointer.loadUnaligned(fromByteOffset: entryOffset + normalizedXOffset, as: Float.self)
            let posY = basePointer.loadUnaligned(fromByteOffset: entryOffset + normalizedYOffset, as: Float.self)
            let size = basePointer.loadUnaligned(fromByteOffset: entryOffset + sizeOffset, as: Float.self)

            // Reject malformed NaN/Inf sensor samples so downstream UI/math can never trap.
            guard posX.isFinite, posY.isFinite, size.isFinite else { continue }

            samples.append(
                TouchSample(
                    id: identifier,
                    x: Double(posX),
                    y: Double(posY),
                    size: max(0, Double(size)),
                    phase: TouchPhase(rawMTState: stateRaw),
                    timestamp: timestamp
                )
            )
        }
        return samples
    }
}

struct VisualizerFrameSnapshot: Sendable {
    let phase: EnginePhase
    let activeZone: TrackpadZone?
    let touches: [TouchSample]
    let totalFramesProcessed: UInt64
}

/// Real-time lock-protected runtime bridge evaluated directly on the HID callback thread
/// so cursor freezing reacts in microseconds before mouseMoved events reach apps.
/// Isolates gesture state per hardware trackpad (`deviceKey`), expires disconnected devices,
/// and splits lossless gesture outputs from visualizer-only telemetry so background touches
/// incur zero unnecessary main-thread wakeups.
final class GestureRuntimeBridge: Sendable {
    private struct DeviceFreezeRecord {
        var frozen: Bool
        var lastSeen: CFTimeInterval
    }

    private struct DeviceVisualState {
        var phase: EnginePhase
        var activeZone: TrackpadZone?
        var touches: [TouchSample]
        var lastSeen: CFTimeInterval
    }

    private struct State {
        var enginesByDevice: [UInt: TrackpadGestureEngine] = [:]
        var frozenByDevice: [UInt: DeviceFreezeRecord] = [:]
        var visualByDevice: [UInt: DeviceVisualState] = [:]
        var configuration = EdgePadConfiguration.default
        var isPausedByExcludedApp = false
        var isCleanModeActive = false
        var isVisualizerVisible = false
        var lastAnyFrozen = false
        var frameCount: UInt64 = 0

        mutating func clearAllAndCollectEndedSlides() -> [GestureOutput] {
            var ended: [GestureOutput] = []
            for engine in enginesByDevice.values {
                if case .edgeActive(let side, _, let action) = engine.phase {
                    ended.append(.edgeSlideEnded(side: side, action: action))
                }
            }
            enginesByDevice.removeAll()
            frozenByDevice.removeAll()
            visualByDevice.removeAll()
            lastAnyFrozen = false
            return ended
        }
    }

    /// Any device that stops sending HID frames for longer than this interval (e.g., Bluetooth disconnect)
    /// automatically releases its cursor freeze vote so it can never defeat the EventTap watchdog.
    static let staleDeviceFreezeExpiry: CFTimeInterval = 0.25

    private let lock = OSAllocatedUnfairLock(initialState: State())
    private let onFreezeChanged: @Sendable (Bool, CFTimeInterval) -> Void
    private let onOutputs: @Sendable ([GestureOutput]) -> Void
    private let onVisualizerFrame: (@Sendable (VisualizerFrameSnapshot) -> Void)?

    init(
        onFreezeChanged: @escaping @Sendable (Bool, CFTimeInterval) -> Void,
        onOutputs: @escaping @Sendable ([GestureOutput]) -> Void,
        onVisualizerFrame: (@Sendable (VisualizerFrameSnapshot) -> Void)? = nil
    ) {
        self.onFreezeChanged = onFreezeChanged
        self.onOutputs = onOutputs
        self.onVisualizerFrame = onVisualizerFrame
    }

    /// Convenience initializer preserving compatibility with evaluation-based test probes.
    convenience init(
        onFreezeChanged: @escaping @Sendable (Bool, CFTimeInterval) -> Void,
        onEvaluation: @escaping @Sendable (FrameEvaluation, [TouchSample]) -> Void
    ) {
        self.init(
            onFreezeChanged: onFreezeChanged,
            onOutputs: { outputs in
                if !outputs.isEmpty {
                    onEvaluation(
                        FrameEvaluation(
                            phase: .idle,
                            shouldFreezeCursor: false,
                            outputs: outputs,
                            activeZone: nil,
                            filteredTouches: []
                        ),
                        []
                    )
                }
            },
            onVisualizerFrame: { snap in
                onEvaluation(
                    FrameEvaluation(
                        phase: snap.phase,
                        shouldFreezeCursor: false,
                        outputs: [],
                        activeZone: snap.activeZone,
                        filteredTouches: snap.touches
                    ),
                    snap.touches
                )
            }
        )
    }

    func updateConfiguration(_ configuration: EdgePadConfiguration) {
        let sanitized = configuration.clamped()
        let (shouldUnfreeze, endedOutputs) = lock.withLock { state -> (Bool, [GestureOutput]) in
            state.configuration = sanitized
            if !sanitized.isEnabled {
                let wasFrozen = state.lastAnyFrozen
                let ended = state.clearAllAndCollectEndedSlides()
                return (wasFrozen, ended)
            }
            return (false, [])
        }
        if shouldUnfreeze || !sanitized.isEnabled {
            onFreezeChanged(false, CACurrentMediaTime())
        }
        if !endedOutputs.isEmpty {
            onOutputs(endedOutputs)
        }
    }

    func setVisualizerVisible(_ visible: Bool) {
        lock.withLock { state in
            state.isVisualizerVisible = visible
            if !visible {
                state.visualByDevice.removeAll()
            }
        }
    }

    func setPausedByExcludedApp(_ paused: Bool) {
        let endedOutputs = lock.withLock { state -> [GestureOutput] in
            state.isPausedByExcludedApp = paused
            return paused ? state.clearAllAndCollectEndedSlides() : []
        }
        if paused {
            onFreezeChanged(false, CACurrentMediaTime())
        }
        if !endedOutputs.isEmpty {
            onOutputs(endedOutputs)
        }
    }

    func setCleanModeActive(_ active: Bool) {
        let endedOutputs = lock.withLock { state -> [GestureOutput] in
            state.isCleanModeActive = active
            return active ? state.clearAllAndCollectEndedSlides() : []
        }
        if active {
            onFreezeChanged(false, CACurrentMediaTime())
        }
        if !endedOutputs.isEmpty {
            onOutputs(endedOutputs)
        }
    }

    func resetEngine() {
        let endedOutputs = lock.withLock { state -> [GestureOutput] in
            state.clearAllAndCollectEndedSlides()
        }
        onFreezeChanged(false, CACurrentMediaTime())
        if !endedOutputs.isEmpty {
            onOutputs(endedOutputs)
        }
    }

    func handleRawTouches(
        deviceKey: UInt = 0,
        _ samples: [TouchSample],
        timestamp: Double,
        now: CFTimeInterval = CACurrentMediaTime()
    ) {
        let result: (
            outputs: [GestureOutput],
            anyFrozen: Bool,
            shouldNotifyFreeze: Bool,
            visualizerSnapshot: VisualizerFrameSnapshot?
        ) = lock.withLock { state in
            state.frameCount &+= 1
            let framesTotal = state.frameCount

            if !state.configuration.isEnabled || state.isCleanModeActive || state.isPausedByExcludedApp {
                let wasFrozen = state.lastAnyFrozen
                let ended = state.clearAllAndCollectEndedSlides()
                let snap: VisualizerFrameSnapshot? = state.isVisualizerVisible
                    ? VisualizerFrameSnapshot(phase: .idle, activeZone: nil, touches: [], totalFramesProcessed: framesTotal)
                    : nil
                return (ended, false, wasFrozen, snap)
            }

            // In-place mutation avoids copying TrackpadGestureEngine out and back every 8ms frame.
            let eval = state.enginesByDevice[deviceKey, default: TrackpadGestureEngine()].processFrame(
                touches: samples,
                timestamp: timestamp,
                configuration: state.configuration
            )

            state.frozenByDevice[deviceKey] = DeviceFreezeRecord(frozen: eval.shouldFreezeCursor, lastSeen: now)

            // Prune disconnected/stale devices so a vanished Bluetooth pad can never hold cursor frozen
            // or leave an active edge slide (e.g. continuous scroll stream) unclosed.
            var outputs = eval.outputs
            var anyFrozen = false
            var staleKeys: [UInt] = []
            for (key, rec) in state.frozenByDevice {
                if (now - rec.lastSeen) > Self.staleDeviceFreezeExpiry {
                    staleKeys.append(key)
                } else if rec.frozen {
                    anyFrozen = true
                }
            }
            for staleKey in staleKeys {
                state.frozenByDevice.removeValue(forKey: staleKey)
                if let staleEngine = state.enginesByDevice.removeValue(forKey: staleKey),
                   case .edgeActive(let side, _, let action) = staleEngine.phase {
                    outputs.append(.edgeSlideEnded(side: side, action: action))
                }
                state.visualByDevice.removeValue(forKey: staleKey)
            }

            // Only acquire CursorFreezeTapState.lock when frozen or transitioning out of frozen.
            let shouldNotifyFreeze = anyFrozen || state.lastAnyFrozen
            state.lastAnyFrozen = anyFrozen

            var visualizerSnapshot: VisualizerFrameSnapshot?
            if state.isVisualizerVisible {
                let activeSamples = samples.filter(\.isContactActive)
                state.visualByDevice[deviceKey] = DeviceVisualState(
                    phase: eval.phase,
                    activeZone: eval.activeZone,
                    touches: activeSamples,
                    lastSeen: now
                )
                let aggregated = Self.aggregateVisualizerState(from: state.visualByDevice, totalFrames: framesTotal)
                visualizerSnapshot = aggregated
            }

            return (outputs, anyFrozen, shouldNotifyFreeze, visualizerSnapshot)
        }

        if result.shouldNotifyFreeze {
            onFreezeChanged(result.anyFrozen, now)
        }
        if !result.outputs.isEmpty {
            AppLogger.signposter.emitEvent("GestureOutputDispatched")
            onOutputs(result.outputs)
        }
        if let snap = result.visualizerSnapshot {
            onVisualizerFrame?(snap)
        }
    }

    private static func aggregateVisualizerState(
        from states: [UInt: DeviceVisualState],
        totalFrames: UInt64
    ) -> VisualizerFrameSnapshot {
        var bestPhase: EnginePhase = .idle
        var bestPriority = -1
        var bestZone: TrackpadZone?
        var bestTouches: [TouchSample] = []

        for entry in states.values {
            let prio = phasePriority(entry.phase, touchCount: entry.touches.count)
            if prio > bestPriority {
                bestPriority = prio
                bestPhase = entry.phase
                bestZone = entry.activeZone
                bestTouches = entry.touches
            }
        }

        return VisualizerFrameSnapshot(
            phase: bestPhase,
            activeZone: bestZone,
            touches: bestTouches,
            totalFramesProcessed: totalFrames
        )
    }

    private static func phasePriority(_ phase: EnginePhase, touchCount: Int) -> Int {
        switch phase {
        case .edgeActive: return 50 + touchCount
        case .edgeArmed, .cornerCandidate, .threeFingerCandidate: return 40 + touchCount
        case .disarmed: return 20 + touchCount
        case .idle: return touchCount > 0 ? 10 + touchCount : 0
        }
    }

    var totalFramesProcessed: UInt64 {
        lock.withLock { $0.frameCount }
    }
}

/// Concrete Sendable receiver protocol so `MultitouchCallbackRouter` NEVER stores a closure
/// directly as generic `State` inside `OSAllocatedUnfairLock` (which in Swift 6 triggers
/// `inout` re-abstraction thunk wrapping on every read, causing +2 stack frames per touch frame
/// and SIGBUS stack overflow on `MultitouchSupport`'s private HID thread).
protocol MultitouchFrameReceiver: AnyObject, Sendable {
    func receiveRawTouches(deviceKey: UInt, samples: [TouchSample], timestamp: Double)
}

extension GestureRuntimeBridge: MultitouchFrameReceiver {
    func receiveRawTouches(deviceKey: UInt, samples: [TouchSample], timestamp: Double) {
        handleRawTouches(deviceKey: deviceKey, samples, timestamp: timestamp)
    }
}

private typealias MTDeviceRef = UnsafeMutableRawPointer
private typealias MTContactFrameCallback = @convention(c) (
    MTDeviceRef?,
    UnsafeMutableRawPointer?,
    Int32,
    Double,
    Int32
) -> Int32

final class MultitouchCallbackRouter: Sendable {
    private struct RouterState: Sendable {
        weak var receiver: (any MultitouchFrameReceiver)?
    }

    static let shared = MultitouchCallbackRouter()
    private let lock = OSAllocatedUnfairLock(initialState: RouterState())

    func setReceiver(_ receiver: (any MultitouchFrameReceiver)?) {
        lock.withLock { $0.receiver = receiver }
    }

    func dispatch(deviceKey: UInt, touches: [TouchSample], timestamp: Double) {
        let receiver = lock.withLock { $0.receiver }
        receiver?.receiveRawTouches(deviceKey: deviceKey, samples: touches, timestamp: timestamp)
    }
}

private let mtGlobalContactCallback: MTContactFrameCallback = { devRef, rawData, count, timestamp, _ in
    let deviceKey = devRef.map { UInt(bitPattern: $0) } ?? 0
    let samples: [TouchSample]
    if let rawData, count > 0 {
        samples = RawMTTouchDecoder.decode(
            from: UnsafeRawPointer(rawData),
            count: Int(count),
            timestamp: timestamp
        )
    } else {
        samples = []
    }
    MultitouchCallbackRouter.shared.dispatch(deviceKey: deviceKey, touches: samples, timestamp: timestamp)
    return 0
}

private final class MTDeviceAttachmentStore {
    typealias MTUnregisterCallbackFn = @convention(c) (MTDeviceRef, MTContactFrameCallback) -> Void
    typealias MTDeviceStopFn = @convention(c) (MTDeviceRef) -> Void

    var attachedDevices: [MTDeviceRef] = []
    var stopFn: MTDeviceStopFn?
    var unregisterFn: MTUnregisterCallbackFn?

    func detachAll() {
        for devRef in attachedDevices {
            // Unregister callback first so no late frame fires during stop/release.
            unregisterFn?(devRef, mtGlobalContactCallback)
            stopFn?(devRef)
            Unmanaged<AnyObject>.fromOpaque(devRef).release()
        }
        attachedDevices.removeAll()
    }

    deinit {
        detachAll()
    }
}

/// Nonisolated IOKit hotplug observer for `AppleMultitouchDevice` attach/detach events.
/// Observes only I/O Registry service lifecycle (does NOT open IOHIDManager; zero Input Monitoring prompt).
private final class MultitouchHotplugBox {
    private var notificationPort: IONotificationPortRef?
    private var matchedIterator: io_iterator_t = 0
    private var terminatedIterator: io_iterator_t = 0
    private var callbackContext: Unmanaged<HotplugCallbackTarget>?

    final class HotplugCallbackTarget {
        let onDeviceTopologyChanged: () -> Void
        init(onDeviceTopologyChanged: @escaping () -> Void) {
            self.onDeviceTopologyChanged = onDeviceTopologyChanged
        }
    }

    func start(onDeviceTopologyChanged: @escaping () -> Void) {
        stop()
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else {
            AppLogger.general.warning("IONotificationPortCreate returned nil; hotplug auto-refresh disabled")
            return
        }
        guard let runLoopSource = IONotificationPortGetRunLoopSource(port)?.takeUnretainedValue() else {
            IONotificationPortDestroy(port)
            return
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)

        let target = HotplugCallbackTarget(onDeviceTopologyChanged: onDeviceTopologyChanged)
        let retained = Unmanaged.passRetained(target)
        let refcon = retained.toOpaque()

        let callback: IOServiceMatchingCallback = { refcon, iterator in
            var changed = false
            while true {
                let service = IOIteratorNext(iterator)
                if service == 0 { break }
                IOObjectRelease(service)
                changed = true
            }
            guard changed, let refcon else { return }
            let box = Unmanaged<HotplugCallbackTarget>.fromOpaque(refcon).takeUnretainedValue()
            box.onDeviceTopologyChanged()
        }

        var matched: io_iterator_t = 0
        if let matchDict = IOServiceMatching("AppleMultitouchDevice") {
            let kr = IOServiceAddMatchingNotification(
                port,
                kIOFirstMatchNotification,
                matchDict,
                callback,
                refcon,
                &matched
            )
            if kr == KERN_SUCCESS {
                // Drain initial existing devices to arm future notifications.
                while true {
                    let s = IOIteratorNext(matched)
                    if s == 0 { break }
                    IOObjectRelease(s)
                }
                matchedIterator = matched
            }
        }

        var terminated: io_iterator_t = 0
        if let termDict = IOServiceMatching("AppleMultitouchDevice") {
            let kr = IOServiceAddMatchingNotification(
                port,
                kIOTerminatedNotification,
                termDict,
                callback,
                refcon,
                &terminated
            )
            if kr == KERN_SUCCESS {
                while true {
                    let s = IOIteratorNext(terminated)
                    if s == 0 { break }
                    IOObjectRelease(s)
                }
                terminatedIterator = terminated
            }
        }

        if matchedIterator == 0 && terminatedIterator == 0 {
            retained.release()
            IONotificationPortDestroy(port)
            return
        }

        notificationPort = port
        callbackContext = retained
    }

    func stop() {
        if matchedIterator != 0 {
            IOObjectRelease(matchedIterator)
            matchedIterator = 0
        }
        if terminatedIterator != 0 {
            IOObjectRelease(terminatedIterator)
            terminatedIterator = 0
        }
        if let port = notificationPort {
            IONotificationPortDestroy(port)
            notificationPort = nil
        }
        callbackContext?.release()
        callbackContext = nil
    }

    deinit {
        stop()
    }
}

@MainActor
final class MultitouchTrackpadMonitor {
    private typealias MTDeviceCreateListFn = @convention(c) () -> Unmanaged<CFArray>?
    private typealias MTRegisterCallbackFn = @convention(c) (MTDeviceRef, MTContactFrameCallback) -> Void
    private typealias MTUnregisterCallbackFn = @convention(c) (MTDeviceRef, MTContactFrameCallback) -> Void
    private typealias MTDeviceStartFn = @convention(c) (MTDeviceRef, Int32) -> Void
    private typealias MTDeviceStopFn = @convention(c) (MTDeviceRef) -> Void
    private typealias MTDeviceIsBuiltInFn = @convention(c) (MTDeviceRef) -> Int32
    private typealias MTDeviceGetDimensionsFn = @convention(c) (MTDeviceRef, UnsafeMutablePointer<Int32>, UnsafeMutablePointer<Int32>) -> Int32
    private typealias MTDeviceGetIDFn = @convention(c) (MTDeviceRef, UnsafeMutablePointer<UInt64>) -> Int32

    private var frameworkHandle: UnsafeMutableRawPointer?
    private var createListFn: MTDeviceCreateListFn?
    private var registerFn: MTRegisterCallbackFn?
    private var startFn: MTDeviceStartFn?
    private var isBuiltInFn: MTDeviceIsBuiltInFn?
    private var getDimensionsFn: MTDeviceGetDimensionsFn?
    private var getIDFn: MTDeviceGetIDFn?

    private let attachmentStore = MTDeviceAttachmentStore()
    private let workspaceObservers = NotificationObserverBox(center: NSWorkspace.shared.notificationCenter)
    private let hotplugBox = MultitouchHotplugBox()
    private var debouncedRefreshTask: Task<Void, Never>?
    private var isStopped = true

    private(set) var detectedTrackpads: [TrackpadSurfaceDescriptor] = []
    private(set) var ignoredSensors: [TrackpadSurfaceDescriptor] = []
    private(set) var isRunning = false
    private(set) var lastStatusMessage = String(localized: "Not started")

    var onDevicesChanged: (([TrackpadSurfaceDescriptor], [TrackpadSurfaceDescriptor]) -> Void)?
    var onBeforeRefresh: (() -> Void)?

    init() {
        loadFramework()
    }

    private func loadFramework() {
        let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
        guard let handle = dlopen(path, RTLD_LAZY) else {
            lastStatusMessage = String(localized: "Unable to load MultitouchSupport framework")
            AppLogger.general.error("dlopen MultitouchSupport failed")
            return
        }
        frameworkHandle = handle
        createListFn = loadSymbol("MTDeviceCreateList", as: MTDeviceCreateListFn.self)
        registerFn = loadSymbol("MTRegisterContactFrameCallback", as: MTRegisterCallbackFn.self)
        attachmentStore.unregisterFn = loadSymbol("MTUnregisterContactFrameCallback", as: MTUnregisterCallbackFn.self)
        startFn = loadSymbol("MTDeviceStart", as: MTDeviceStartFn.self)
        attachmentStore.stopFn = loadSymbol("MTDeviceStop", as: MTDeviceStopFn.self)
        isBuiltInFn = loadSymbol("MTDeviceIsBuiltIn", as: MTDeviceIsBuiltInFn.self)
        getDimensionsFn = loadSymbol("MTDeviceGetSensorSurfaceDimensions", as: MTDeviceGetDimensionsFn.self)
        getIDFn = loadSymbol("MTDeviceGetDeviceID", as: MTDeviceGetIDFn.self)
    }

    private func loadSymbol<T>(_ name: String, as type: T.Type) -> T? {
        guard let handle = frameworkHandle, let sym = dlsym(handle, name) else { return nil }
        return unsafeBitCast(sym, to: T.self)
    }

    func start(receiver: any MultitouchFrameReceiver) {
        isStopped = false
        MultitouchCallbackRouter.shared.setReceiver(receiver)
        attachDevices()
        installSystemObservers()
        hotplugBox.start { [weak self] in
            MainActor.assumeIsolated {
                self?.scheduleDebouncedRefresh(delayMilliseconds: 350)
            }
        }
    }

    func refreshDevices() {
        guard !isStopped else { return }
        onBeforeRefresh?()
        attachmentStore.detachAll()
        attachDevices()
    }

    func stop() {
        isStopped = true
        debouncedRefreshTask?.cancel()
        debouncedRefreshTask = nil
        workspaceObservers.removeAll()
        hotplugBox.stop()
        attachmentStore.detachAll()
        MultitouchCallbackRouter.shared.setReceiver(nil)
        isRunning = false
        lastStatusMessage = String(localized: "Stopped")
    }

    private func scheduleDebouncedRefresh(delayMilliseconds: Int) {
        guard !isStopped else { return }
        debouncedRefreshTask?.cancel()
        debouncedRefreshTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(delayMilliseconds), tolerance: .milliseconds(50))
            } catch {
                return
            }
            guard !Task.isCancelled, let self, !self.isStopped else { return }
            self.refreshDevices()
        }
    }

    private func installSystemObservers() {
        workspaceObservers.removeAll()
        let center = NSWorkspace.shared.notificationCenter

        let wakeToken = center.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.scheduleDebouncedRefresh(delayMilliseconds: 600)
            }
        }
        workspaceObservers.add(wakeToken)

        let screenWakeToken = center.addObserver(
            forName: NSWorkspace.screensDidWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.scheduleDebouncedRefresh(delayMilliseconds: 400)
            }
        }
        workspaceObservers.add(screenWakeToken)

        let sessionResignToken = center.addObserver(
            forName: NSWorkspace.sessionDidResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.onBeforeRefresh?()
            }
        }
        workspaceObservers.add(sessionResignToken)
    }

    private func attachDevices() {
        attachmentStore.detachAll()

        guard let createListFn,
              let registerFn,
              let startFn,
              attachmentStore.stopFn != nil,
              attachmentStore.unregisterFn != nil else {
            isRunning = false
            lastStatusMessage = String(localized: "MultitouchSupport symbols unavailable")
            AppLogger.general.error("Required MultitouchSupport symbols are missing")
            return
        }

        guard let cfArray = createListFn()?.takeRetainedValue() else {
            detectedTrackpads = []
            ignoredSensors = []
            isRunning = false
            lastStatusMessage = String(localized: "No trackpad detected")
            onDevicesChanged?([], [])
            return
        }

        let count = CFArrayGetCount(cfArray)
        var validDescriptors: [TrackpadSurfaceDescriptor] = []
        var skippedDescriptors: [TrackpadSurfaceDescriptor] = []

        for idx in 0..<count {
            guard let rawPtr = CFArrayGetValueAtIndex(cfArray, idx) else { continue }
            let devRef = UnsafeMutableRawPointer(mutating: rawPtr)

            var width: Int32 = 0
            var height: Int32 = 0
            _ = getDimensionsFn?(devRef, &width, &height)

            var devID: UInt64 = UInt64(bitPattern: Int64(idx + 1))
            if let getIDFn {
                var queriedID: UInt64 = 0
                if getIDFn(devRef, &queriedID) == 0 && queriedID != 0 {
                    devID = queriedID
                }
            }
            let builtIn = (isBuiltInFn?(devRef) ?? 0) != 0

            let descriptor = TrackpadSurfaceDescriptor(
                deviceID: devID,
                widthHundredthsMM: width,
                heightHundredthsMM: height,
                isBuiltIn: builtIn
            )

            if descriptor.isValidTrackpad {
                _ = Unmanaged<AnyObject>.fromOpaque(devRef).retain()
                registerFn(devRef, mtGlobalContactCallback)
                startFn(devRef, 0)
                attachmentStore.attachedDevices.append(devRef)
                validDescriptors.append(descriptor)
            } else {
                skippedDescriptors.append(descriptor)
            }
        }

        detectedTrackpads = validDescriptors
        ignoredSensors = skippedDescriptors
        isRunning = !attachmentStore.attachedDevices.isEmpty
        if isRunning {
            lastStatusMessage = String(localized: "Connected \(validDescriptors.count) trackpads")
            AppLogger.general.info("Connected \(validDescriptors.count, privacy: .public) trackpad(s), filtered \(skippedDescriptors.count, privacy: .public)")
        } else {
            lastStatusMessage = String(localized: "No valid trackpad found (filtered \(skippedDescriptors.count) non-trackpad sensors)")
            AppLogger.general.warning("No valid trackpad found; filtered \(skippedDescriptors.count, privacy: .public) sensor(s)")
        }
        onDevicesChanged?(validDescriptors, skippedDescriptors)
    }
}
