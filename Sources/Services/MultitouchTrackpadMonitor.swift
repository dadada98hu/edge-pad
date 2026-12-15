import AppKit
import CoreFoundation
import EdgePadCore
import Foundation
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

/// Real-time lock-protected runtime bridge evaluated directly on the HID callback thread
/// so cursor freezing reacts in microseconds before mouseMoved events reach apps.
/// Isolates gesture state per hardware trackpad (`deviceKey`) so built-in and external
/// Magic Trackpads never clobber one another.
final class GestureRuntimeBridge: Sendable {
    struct State {
        var enginesByDevice: [UInt: TrackpadGestureEngine] = [:]
        var frozenByDevice: [UInt: Bool] = [:]
        var configuration = EdgePadConfiguration.default
        var isPausedByExcludedApp = false
        var isCleanModeActive = false
        var isVisualizerVisible = false
        var lastDispatchedPhase: EnginePhase = .idle
        var frameCount: UInt64 = 0
    }

    private let lock = OSAllocatedUnfairLock(initialState: State())
    private let onEvaluation: @Sendable (FrameEvaluation, [TouchSample]) -> Void
    private let onFreezeChanged: @Sendable (Bool, CFTimeInterval) -> Void

    init(
        onFreezeChanged: @escaping @Sendable (Bool, CFTimeInterval) -> Void,
        onEvaluation: @escaping @Sendable (FrameEvaluation, [TouchSample]) -> Void
    ) {
        self.onFreezeChanged = onFreezeChanged
        self.onEvaluation = onEvaluation
    }

    func updateConfiguration(_ configuration: EdgePadConfiguration) {
        let sanitized = configuration.clamped()
        lock.withLock { state in
            state.configuration = sanitized
            if !sanitized.isEnabled {
                state.enginesByDevice.removeAll()
                state.frozenByDevice.removeAll()
            }
        }
        if !sanitized.isEnabled {
            onFreezeChanged(false, CACurrentMediaTime())
        }
    }

    func setVisualizerVisible(_ visible: Bool) {
        lock.withLock { $0.isVisualizerVisible = visible }
    }

    func setPausedByExcludedApp(_ paused: Bool) {
        lock.withLock { state in
            state.isPausedByExcludedApp = paused
            if paused {
                state.enginesByDevice.removeAll()
                state.frozenByDevice.removeAll()
            }
        }
        if paused {
            onFreezeChanged(false, CACurrentMediaTime())
        }
    }

    func setCleanModeActive(_ active: Bool) {
        lock.withLock { state in
            state.isCleanModeActive = active
            if active {
                state.enginesByDevice.removeAll()
                state.frozenByDevice.removeAll()
            }
        }
        if active {
            onFreezeChanged(false, CACurrentMediaTime())
        }
    }

    func resetEngine() {
        lock.withLock { state in
            state.enginesByDevice.removeAll()
            state.frozenByDevice.removeAll()
            state.lastDispatchedPhase = .idle
        }
        onFreezeChanged(false, CACurrentMediaTime())
    }

    func handleRawTouches(deviceKey: UInt = 0, _ samples: [TouchSample], timestamp: Double) {
        let now = CACurrentMediaTime()
        let result: (evaluation: FrameEvaluation, anyFrozen: Bool, shouldNotifyMain: Bool) = lock.withLock { state in
            state.frameCount &+= 1
            if state.isCleanModeActive || state.isPausedByExcludedApp {
                state.enginesByDevice.removeAll()
                state.frozenByDevice.removeAll()
                let idle = FrameEvaluation(
                    phase: .idle,
                    shouldFreezeCursor: false,
                    outputs: [],
                    activeZone: nil,
                    filteredTouches: []
                )
                let changed = state.lastDispatchedPhase != .idle
                state.lastDispatchedPhase = .idle
                return (idle, false, changed || state.isVisualizerVisible)
            }

            var engine = state.enginesByDevice[deviceKey] ?? TrackpadGestureEngine()
            let eval = engine.processFrame(
                touches: samples,
                timestamp: timestamp,
                configuration: state.configuration
            )
            state.enginesByDevice[deviceKey] = engine
            state.frozenByDevice[deviceKey] = eval.shouldFreezeCursor
            let anyFrozen = state.frozenByDevice.values.contains(true)

            let phaseChanged = eval.phase != state.lastDispatchedPhase
            let shouldNotify = !eval.outputs.isEmpty || state.isVisualizerVisible || phaseChanged
            if shouldNotify {
                state.lastDispatchedPhase = eval.phase
            }
            return (eval, anyFrozen, shouldNotify)
        }

        // Update cursor freeze state synchronously on HID thread to eliminate pointer drift.
        onFreezeChanged(result.anyFrozen, now)
        if result.shouldNotifyMain {
            onEvaluation(result.evaluation, samples)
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
    private var wakeObserver: (any NSObjectProtocol)?
    private var wakeRefreshTask: Task<Void, Never>?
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
        installWakeObserver()
    }

    func refreshDevices() {
        guard !isStopped else { return }
        onBeforeRefresh?()
        attachmentStore.detachAll()
        attachDevices()
    }

    func stop() {
        isStopped = true
        wakeRefreshTask?.cancel()
        wakeRefreshTask = nil
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        attachmentStore.detachAll()
        MultitouchCallbackRouter.shared.setReceiver(nil)
        isRunning = false
        lastStatusMessage = String(localized: "Stopped")
    }

    private func installWakeObserver() {
        guard wakeObserver == nil else { return }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isStopped else { return }
                self.wakeRefreshTask?.cancel()
                self.wakeRefreshTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(600))
                    guard !Task.isCancelled, let self, !self.isStopped else { return }
                    self.refreshDevices()
                }
            }
        }
    }

    private func attachDevices() {
        attachmentStore.detachAll()

        guard let createListFn, let registerFn, let startFn else {
            isRunning = false
            lastStatusMessage = String(localized: "MultitouchSupport symbols unavailable")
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
            _ = getIDFn?(devRef, &devID)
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
            lastStatusMessage = String(localized: "Attached \(validDescriptors.count) trackpad(s)")
        } else {
            lastStatusMessage = String(localized: "No valid trackpad found (filtered \(skippedDescriptors.count) non-trackpad sensor(s))")
        }
        onDevicesChanged?(validDescriptors, skippedDescriptors)
    }
}
