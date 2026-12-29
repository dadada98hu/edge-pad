import AppKit
import CoreFoundation
import Darwin
import EdgePadCore
import Foundation
import OSLog
import QuartzCore

/// Tactile detent profiles for trackpad edge gestures.
/// Each waveform uses a single short tone-free Gaussian pulse so rapid notches feel like
/// crisp mechanical dial clicks rather than a muddy vibration.
enum HapticDetent: CaseIterable, Hashable, Sendable {
    /// Subtle catch confirmation when an edge slide first engages from idle.
    case engage
    /// Crisp mechanical detent crossed at each 1/16th brightness or volume step.
    case notch
    /// Distinct firmer stop for 0% / 100% bounds and discrete tap/click actions.
    case firm

    var amplitude: Double {
        switch self {
        case .engage: return 0.35
        case .notch: return 0.60
        case .firm: return 1.00
        }
    }

    var durationMilliseconds: Double {
        switch self {
        case .engage: return 3.0
        case .notch: return 4.0
        case .firm: return 6.0
        }
    }

    var bypassesNotchThrottle: Bool {
        self == .firm
    }

    var fallbackPattern: NSHapticFeedbackManager.FeedbackPattern {
        switch self {
        case .engage, .notch:
            return .alignment
        case .firm:
            return .levelChange
        }
    }

    func waveformDictionary() -> CFDictionary {
        let dict: [String: Any] = [
            "BaseWaveform": [
                "Type": "Gaussian",
                "Amplitude": amplitude,
                "DurationMS": durationMilliseconds,
            ],
            "Tones": [Any](),
        ]
        return dict as CFDictionary
    }
}

/// Pure step-bucket state machine translating continuous `[0, 1]` meter updates
/// into crisp engage / notch / boundary detents with zero duplicate ticks.
struct HapticStepTracker: Sendable {
    static let stepCount: Int = 16
    private(set) var lastBucket: Int?

    mutating func evaluate(normalizedValue: Double) -> HapticDetent? {
        guard normalizedValue.isFinite else { return nil }
        let clamped = min(max(normalizedValue, 0.0), 1.0)
        let bucket = Int((clamped * Double(Self.stepCount)).rounded())

        guard let previous = lastBucket else {
            lastBucket = bucket
            return .engage
        }

        guard bucket != previous else {
            return nil
        }

        lastBucket = bucket
        return (bucket == 0 || bucket == Self.stepCount) ? .firm : .notch
    }

    mutating func reset() {
        lastBucket = nil
    }
}

/// Pure rate-limit gate preventing rapid slides from blending crisp ticks into a continuous buzz,
/// while letting boundary/action `.firm` detents fire immediately after a `.notch`.
struct HapticThrottleGate: Sendable {
    static let minimumTickInterval: CFTimeInterval = 0.014
    static let minimumFirmInterval: CFTimeInterval = 0.006

    private var lastEmitTime: CFTimeInterval?
    private var lastFirmTime: CFTimeInterval?

    mutating func shouldEmit(_ detent: HapticDetent, now: CFTimeInterval) -> Bool {
        guard now.isFinite else { return false }

        if detent.bypassesNotchThrottle {
            if let lastFirmTime, (now - lastFirmTime) < Self.minimumFirmInterval {
                return false
            }
            lastFirmTime = now
            lastEmitTime = now
            return true
        }

        if let lastEmitTime, (now - lastEmitTime) < Self.minimumTickInterval {
            return false
        }
        lastEmitTime = now
        return true
    }

    mutating func reset() {
        lastEmitTime = nil
        lastFirmTime = nil
    }
}

enum HapticBackendStatus: Equatable, Sendable {
    case directActuator(deviceCount: Int)
    case systemFallback

    var localizedDescription: String {
        switch self {
        case .directActuator(let count):
            return String(localized: "Direct Taptic Engine (\(count) trackpads)")
        case .systemFallback:
            return String(localized: "System Fallback")
        }
    }

    var diagnosticSummary: String {
        switch self {
        case .directActuator(let count):
            return "Direct Taptic Engine (\(count))"
        case .systemFallback:
            return "System Fallback"
        }
    }
}

/// Queue-confined hardware actuator state. All `MTActuator` open / actuate / close operations
/// run strictly serialized on `TrackpadHapticEngine.queue` so an actuator handle can never be
/// closed concurrently with an in-flight actuation call.
private final class TrackpadActuatorWorker: @unchecked Sendable {
    private typealias MTActuatorCreateFromDeviceIDFn = @convention(c) (UInt64) -> Unmanaged<CFTypeRef>?
    private typealias MTActuatorOpenFn = @convention(c) (CFTypeRef) -> Int32
    private typealias MTActuatorCloseFn = @convention(c) (CFTypeRef) -> Int32
    private typealias MTActuationCreateFromDictionaryFn = @convention(c) (CFDictionary, Int32) -> Unmanaged<CFTypeRef>?
    private typealias MTActuationActuateFn = @convention(c) (CFTypeRef, CFTypeRef, UInt32, Float, Float) -> Int32

    private var frameworkHandle: UnsafeMutableRawPointer?
    private var createActuatorFn: MTActuatorCreateFromDeviceIDFn?
    private var openActuatorFn: MTActuatorOpenFn?
    private var closeActuatorFn: MTActuatorCloseFn?
    private var createActuationFn: MTActuationCreateFromDictionaryFn?
    private var actuateFn: MTActuationActuateFn?

    private var waveforms: [HapticDetent: CFTypeRef] = [:]
    private var openActuators: [UInt64: CFTypeRef] = [:]
    private var orderedDeviceIDs: [UInt64] = []
    private var throttleGate = HapticThrottleGate()
    private var didAttemptLoad = false

    private func ensureLoaded() {
        guard !didAttemptLoad else { return }
        didAttemptLoad = true

        let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
        guard let handle = dlopen(path, RTLD_LAZY) else {
            AppLogger.general.warning("TrackpadHapticEngine: MultitouchSupport unavailable; using system haptics")
            return
        }
        frameworkHandle = handle
        createActuatorFn = loadSymbol("MTActuatorCreateFromDeviceID", as: MTActuatorCreateFromDeviceIDFn.self)
        openActuatorFn = loadSymbol("MTActuatorOpen", as: MTActuatorOpenFn.self)
        closeActuatorFn = loadSymbol("MTActuatorClose", as: MTActuatorCloseFn.self)
        createActuationFn = loadSymbol("MTActuationCreateFromDictionary", as: MTActuationCreateFromDictionaryFn.self)
        actuateFn = loadSymbol("MTActuationActuate", as: MTActuationActuateFn.self)

        guard let createActuationFn else { return }
        for detent in HapticDetent.allCases {
            if let actuation = createActuationFn(detent.waveformDictionary(), 0)?.takeRetainedValue() {
                waveforms[detent] = actuation
            }
        }
    }

    private func loadSymbol<T>(_ name: String, as type: T.Type) -> T? {
        guard let handle = frameworkHandle, let sym = dlsym(handle, name) else { return nil }
        return unsafeBitCast(sym, to: T.self)
    }

    func syncDevices(_ descriptors: [TrackpadSurfaceDescriptor]) -> HapticBackendStatus {
        ensureLoaded()
        closeAllActuators()

        guard let createActuatorFn,
              let openActuatorFn,
              actuateFn != nil,
              waveforms.count == HapticDetent.allCases.count else {
            return .systemFallback
        }

        // Order built-in trackpad first as deterministic primary fallback when multiple pads exist.
        let orderedDescriptors = descriptors.sorted { lhs, rhs in
            if lhs.isBuiltIn != rhs.isBuiltIn {
                return lhs.isBuiltIn
            }
            return lhs.deviceID < rhs.deviceID
        }

        for descriptor in orderedDescriptors where descriptor.isValidTrackpad {
            guard openActuators[descriptor.deviceID] == nil,
                  let actuator = createActuatorFn(descriptor.deviceID)?.takeRetainedValue() else {
                continue
            }
            if openActuatorFn(actuator) == 0 {
                openActuators[descriptor.deviceID] = actuator
                orderedDeviceIDs.append(descriptor.deviceID)
            }
        }

        if openActuators.isEmpty {
            return .systemFallback
        }
        return .directActuator(deviceCount: openActuators.count)
    }

    /// Executes actuation synchronously on the dedicated haptic queue (~3–4 ms hardware call).
    /// Returns `true` if directly actuated on hardware, `false` if caller should fall back to system haptics.
    func actuate(detent: HapticDetent, strength: Float, preferredDeviceID: UInt64?, now: CFTimeInterval) -> Bool? {
        guard throttleGate.shouldEmit(detent, now: now) else {
            return nil // throttled: neither hardware nor fallback should fire
        }

        guard let actuateFn,
              let waveform = waveforms[detent],
              let actuator = resolveActuator(preferredDeviceID: preferredDeviceID) else {
            return false
        }

        let status = actuateFn(waveform, actuator, 0, strength, 0)
        return status == 0
    }

    private func resolveActuator(preferredDeviceID: UInt64?) -> CFTypeRef? {
        if let preferredDeviceID, let matched = openActuators[preferredDeviceID] {
            return matched
        }
        guard let primaryID = orderedDeviceIDs.first else { return nil }
        return openActuators[primaryID]
    }

    func closeAllActuators() {
        if let closeActuatorFn {
            for actuator in openActuators.values {
                _ = closeActuatorFn(actuator)
            }
        }
        openActuators.removeAll()
        orderedDeviceIDs.removeAll()
        throttleGate.reset()
    }

    deinit {
        closeAllActuators()
        waveforms.removeAll()
        if let handle = frameworkHandle {
            dlclose(handle)
            frameworkHandle = nil
        }
    }
}

/// Drives Force Touch trackpad Taptic Engines directly for crisp mechanical slide detents,
/// with per-trackpad targeting (built-in & external Magic Trackpad) and transparent fallback
/// to `NSHapticFeedbackManager` whenever direct actuation is unavailable.
@MainActor
final class TrackpadHapticEngine {
    private let queue = DispatchQueue(label: "io.github.dadada98hu.edgepad.haptics", qos: .userInteractive)
    private let worker = TrackpadActuatorWorker()

    static func clampedStrength(_ rawStrength: Double) -> Float {
        let range = EdgePadConfiguration.hapticStrengthRange
        guard rawStrength.isFinite else {
            return Float(EdgePadConfiguration.defaultHapticStrength)
        }
        return Float(min(max(rawStrength, range.lowerBound), range.upperBound))
    }

    func syncDevices(
        _ descriptors: [TrackpadSurfaceDescriptor],
        onStatusUpdated: (@MainActor @Sendable (HapticBackendStatus) -> Void)? = nil
    ) {
        let worker = self.worker
        queue.async {
            let status = worker.syncDevices(descriptors)
            if let onStatusUpdated {
                Task { @MainActor in
                    onStatusUpdated(status)
                }
            }
        }
    }

    func perform(
        _ detent: HapticDetent,
        strength: Double,
        preferredDeviceID: UInt64? = nil
    ) {
        let level = Self.clampedStrength(strength)
        let worker = self.worker
        let fallbackPattern = detent.fallbackPattern
        queue.async {
            let result = worker.actuate(
                detent: detent,
                strength: level,
                preferredDeviceID: preferredDeviceID,
                now: CACurrentMediaTime()
            )
            if result == false {
                Task { @MainActor in
                    NSHapticFeedbackManager.defaultPerformer.perform(fallbackPattern, performanceTime: .now)
                }
            }
        }
    }

    func stop() {
        let worker = self.worker
        queue.async {
            worker.closeAllActuators()
        }
    }
}
