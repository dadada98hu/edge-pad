import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreGraphics
import Foundation
import os
import QuartzCore

enum TapEventDecision: Equatable, Sendable {
    case passThrough
    case suppress
    case freezeCursorAt(CGPoint)
    case unlockCleanModeAndSuppress
    case unlockCleanModeAndPassThrough
}

/// Lock-protected shared state accessed directly from the CGEventTap C callback
/// without any `@unchecked Sendable` escape hatches or IPC inside spinlocks.
final class CursorFreezeTapState: Sendable {
    private struct Inner {
        var isCursorFrozen = false
        var lastFreezeUpdate: CFTimeInterval = 0
        var frozenAnchor: CGPoint?
        var suppressedLeftMouseDown = false
        var isCleanModeActive = false
        var cleanModeDeadline: CFTimeInterval = 0
        var cleanModeEscPressTimestamps: [CFTimeInterval] = []
        var tapPointerBits: UInt = 0
    }

    static let freezeWatchdogTimeout: CFTimeInterval = 0.16
    static let cleanModeEscWindow: CFTimeInterval = 2.0

    private let lock = OSAllocatedUnfairLock(initialState: Inner())
    private let onCleanModeUnlockRequested: @Sendable () -> Void
    private let onCleanModeEscProgress: (@Sendable ([CFTimeInterval]) -> Void)?
    private let onTapDisabledByUserInput: (@Sendable () -> Void)?

    init(
        onCleanModeUnlockRequested: @escaping @Sendable () -> Void,
        onCleanModeEscProgress: (@Sendable ([CFTimeInterval]) -> Void)? = nil,
        onTapDisabledByUserInput: (@Sendable () -> Void)? = nil
    ) {
        self.onCleanModeUnlockRequested = onCleanModeUnlockRequested
        self.onCleanModeEscProgress = onCleanModeEscProgress
        self.onTapDisabledByUserInput = onTapDisabledByUserInput
    }

    func setTapPointer(_ tap: CFMachPort?) {
        let bits = tap.map { UInt(bitPattern: Unmanaged.passUnretained($0).toOpaque()) } ?? 0
        lock.withLock { $0.tapPointerBits = bits }
    }

    func setCursorFrozen(_ frozen: Bool, timestamp: CFTimeInterval) {
        lock.withLock { state in
            if !frozen {
                state.isCursorFrozen = false
                state.frozenAnchor = nil
            } else {
                // Lazy anchor capture happens in `evaluateEvent` using incoming `event.location`
                // so we never execute WindowServer IPC inside this unfair lock.
                state.isCursorFrozen = true
                state.lastFreezeUpdate = timestamp
            }
        }
    }

    func setCleanModeActive(_ active: Bool, durationSeconds: CFTimeInterval = 60, now: CFTimeInterval = CACurrentMediaTime()) {
        lock.withLock { state in
            state.isCleanModeActive = active
            state.cleanModeDeadline = active ? (now + max(durationSeconds, 1)) : 0
            state.cleanModeEscPressTimestamps.removeAll()
            state.suppressedLeftMouseDown = false
        }
    }

    /// Pure deterministic decision function suitable for unit testing without WindowServer side effects.
    /// Executes in a single unfair-lock acquisition to eliminate TOCTOU windows and halve lock contention.
    func evaluateEvent(
        type: CGEventType,
        now: CFTimeInterval,
        keyCode: Int64 = -1,
        unicodeKeyChar: String? = nil,
        isAutorepeat: Bool = false,
        flags: CGEventFlags = [],
        location: CGPoint = .zero,
        sourceUserData: Int64 = 0
    ) -> TapEventDecision {
        // Always let EdgePad's own synthetic events pass through cleanly.
        if sourceUserData == MediaKeyDispatcher.syntheticEventMagic {
            return .passThrough
        }

        let (decision, escExpiriesToNotify): (TapEventDecision, [CFTimeInterval]?) = lock.withLock { state in
            // 1. Clean Mode deadline & escape hatch check (runs on EVERY event type, including tapDisabledByTimeout).
            if state.isCleanModeActive {
                if state.cleanModeDeadline > 0 && now >= state.cleanModeDeadline {
                    state.isCleanModeActive = false
                    state.cleanModeDeadline = 0
                    state.cleanModeEscPressTimestamps.removeAll()
                    return (.unlockCleanModeAndPassThrough, nil)
                }

                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    return (.passThrough, nil)
                }

                if type == .keyDown {
                    // Cmd + Opt + Q unlocks across QWERTY (ANSI keyCode 12) and international layouts (AZERTY/Dvorak 'q').
                    let isQKey = keyCode == 12 || unicodeKeyChar?.lowercased() == "q"
                    if isQKey && flags.contains(.maskCommand) && flags.contains(.maskAlternate) {
                        state.isCleanModeActive = false
                        state.cleanModeDeadline = 0
                        state.cleanModeEscPressTimestamps.removeAll()
                        return (.unlockCleanModeAndSuppress, nil)
                    }

                    // Triple non-repeat Esc (keyCode 53) within cleanModeEscWindow immediately unlocks.
                    if keyCode == 53 && !isAutorepeat {
                        state.cleanModeEscPressTimestamps.append(now)
                        state.cleanModeEscPressTimestamps.removeAll { (now - $0) > Self.cleanModeEscWindow }
                        let count = state.cleanModeEscPressTimestamps.count
                        if count >= 3 {
                            state.isCleanModeActive = false
                            state.cleanModeDeadline = 0
                            state.cleanModeEscPressTimestamps.removeAll()
                            return (.unlockCleanModeAndSuppress, nil)
                        }
                        let remainingExpiries = state.cleanModeEscPressTimestamps.map {
                            max(0.01, Self.cleanModeEscWindow - (now - $0))
                        }
                        return (.suppress, remainingExpiries)
                    }
                }
                return (.suppress, nil)
            }

            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                return (.passThrough, nil)
            }

            // 2. Edge-slide / corner-tap cursor freeze + Tap-to-Click suppression.
            if type == .mouseMoved || type == .leftMouseDown || type == .leftMouseUp {
                // Always swallow orphaned leftMouseUp paired with a suppressed leftMouseDown.
                if type == .leftMouseUp && state.suppressedLeftMouseDown {
                    state.suppressedLeftMouseDown = false
                    return (.suppress, nil)
                }

                guard state.isCursorFrozen else {
                    if type == .leftMouseDown {
                        state.suppressedLeftMouseDown = false
                    }
                    return (.passThrough, nil)
                }

                if (now - state.lastFreezeUpdate) > Self.freezeWatchdogTimeout {
                    state.isCursorFrozen = false
                    state.frozenAnchor = nil
                    if type == .leftMouseDown {
                        state.suppressedLeftMouseDown = false
                    }
                    return (.passThrough, nil)
                }

                if type == .leftMouseDown {
                    state.suppressedLeftMouseDown = true
                    return (.suppress, nil)
                }

                if type == .leftMouseUp {
                    return (.suppress, nil)
                }

                if state.frozenAnchor == nil {
                    state.frozenAnchor = location
                }
                if let anchor = state.frozenAnchor {
                    return (.freezeCursorAt(anchor), nil)
                }
                return (.suppress, nil)
            }

            return (.passThrough, nil)
        }

        if let expiries = escExpiriesToNotify {
            onCleanModeEscProgress?(expiries)
        }
        return decision
    }

    func handleEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let now = CACurrentMediaTime()

        if type == .tapDisabledByTimeout {
            let bits = lock.withLock { $0.tapPointerBits }
            if bits != 0, let ptr = UnsafeMutableRawPointer(bitPattern: bits) {
                let tap = Unmanaged<CFMachPort>.fromOpaque(ptr).takeUnretainedValue()
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            AppLogger.general.warning("CGEventTap disabled by timeout; re-enabled automatically")
            if evaluateEvent(type: type, now: now) == .unlockCleanModeAndPassThrough {
                onCleanModeUnlockRequested()
            }
            return Unmanaged.passUnretained(event)
        }

        if type == .tapDisabledByUserInput {
            AppLogger.general.warning("CGEventTap disabled by user/system input; syncing status")
            if evaluateEvent(type: type, now: now) == .unlockCleanModeAndPassThrough {
                onCleanModeUnlockRequested()
            }
            onTapDisabledByUserInput?()
            return Unmanaged.passUnretained(event)
        }

        let sourceUserData = event.getIntegerValueField(.eventSourceUserData)
        if sourceUserData == MediaKeyDispatcher.syntheticEventMagic {
            return Unmanaged.passUnretained(event)
        }

        let keyCode: Int64
        let isAutorepeat: Bool
        let flags: CGEventFlags
        let unicodeKeyChar: String?
        if type == .keyDown {
            keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            isAutorepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            flags = event.flags
            if flags.contains(.maskCommand) && flags.contains(.maskAlternate) {
                unicodeKeyChar = Self.extractUnicodeKeyChar(from: event)
            } else {
                unicodeKeyChar = nil
            }
        } else {
            keyCode = -1
            isAutorepeat = false
            flags = []
            unicodeKeyChar = nil
        }

        let eventLocation = type == .mouseMoved ? event.location : .zero

        switch evaluateEvent(
            type: type,
            now: now,
            keyCode: keyCode,
            unicodeKeyChar: unicodeKeyChar,
            isAutorepeat: isAutorepeat,
            flags: flags,
            location: eventLocation,
            sourceUserData: sourceUserData
        ) {
        case .passThrough:
            return Unmanaged.passUnretained(event)
        case .suppress:
            return nil
        case .freezeCursorAt(let anchor):
            // Pair CGWarpMouseCursorPosition with CGAssociateMouseAndMouseCursorPosition(1)
            // to eliminate macOS's default 250ms post-warp local hardware suppression interval.
            if anchor.x.isFinite && anchor.y.isFinite {
                CGWarpMouseCursorPosition(anchor)
                CGAssociateMouseAndMouseCursorPosition(boolean_t(1))
            }
            return nil
        case .unlockCleanModeAndSuppress:
            onCleanModeUnlockRequested()
            return nil
        case .unlockCleanModeAndPassThrough:
            onCleanModeUnlockRequested()
            return Unmanaged.passUnretained(event)
        }
    }

    private static func extractUnicodeKeyChar(from event: CGEvent) -> String? {
        var buffer: (UniChar, UniChar, UniChar, UniChar) = (0, 0, 0, 0)
        var actualLength = 0
        withUnsafeMutablePointer(to: &buffer) { ptr in
            ptr.withMemoryRebound(to: UniChar.self, capacity: 4) { uniPtr in
                event.keyboardGetUnicodeString(
                    maxStringLength: 4,
                    actualStringLength: &actualLength,
                    unicodeString: uniPtr
                )
            }
        }
        guard actualLength > 0 else { return nil }
        let scalars: [UniChar] = [buffer.0, buffer.1, buffer.2, buffer.3]
        return String(utf16CodeUnits: Array(scalars.prefix(min(actualLength, 4))), count: min(actualLength, 4))
    }
}

/// Nonisolated RAII holder so `CFMachPort` / `CFRunLoopSource` are always invalidated
/// before `CursorFreezeTapState` can deallocate, preventing Use-After-Free in the C callback.
private final class EventTapRegistrationBox {
    let sharedState: CursorFreezeTapState
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private(set) var usesCleanModeMask: Bool

    init(tap: CFMachPort, source: CFRunLoopSource, sharedState: CursorFreezeTapState, usesCleanModeMask: Bool) {
        self.tap = tap
        self.source = source
        self.sharedState = sharedState
        self.usesCleanModeMask = usesCleanModeMask
    }

    var isHealthy: Bool {
        guard let tap else { return false }
        return CFMachPortIsValid(tap) && CGEvent.tapIsEnabled(tap: tap)
    }

    func ensureEnabled() -> Bool {
        guard let tap, CFMachPortIsValid(tap) else { return false }
        CGEvent.tapEnable(tap: tap, enable: true)
        return CGEvent.tapIsEnabled(tap: tap)
    }

    func invalidate() {
        sharedState.setTapPointer(nil)
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
            self.tap = nil
        }
        if let source {
            CFRunLoopSourceInvalidate(source)
            self.source = nil
        }
    }

    deinit {
        invalidate()
    }
}

/// Manages the global CGEventTap lifecycle on MainActor while delegating hot-path event filtering
/// to `CursorFreezeTapState`. Uses a minimal pointer-only mask during normal operation and only
/// switches to full keyboard/media suppression while Clean Mode is active.
@MainActor
final class CursorFreezeEventTap {
    let sharedState: CursorFreezeTapState
    private var registration: EventTapRegistrationBox?

    /// Minimal mask used 99.9% of the time: zero keyboard event interception during normal typing.
    private static let normalEventMask: CGEventMask =
        (1 << CGEventType.mouseMoved.rawValue) |
        (1 << CGEventType.leftMouseDown.rawValue) |
        (1 << CGEventType.leftMouseUp.rawValue)

    /// Full input-blocking mask used exclusively while Clean Mode wipe lock is active,
    /// including `otherMouseDragged` and `NX_SYSDEFINED` (rawValue 14) for physical media keys.
    private static let cleanModeEventMask: CGEventMask =
        normalEventMask |
        (1 << CGEventType.rightMouseDown.rawValue) |
        (1 << CGEventType.rightMouseUp.rawValue) |
        (1 << CGEventType.otherMouseDown.rawValue) |
        (1 << CGEventType.otherMouseUp.rawValue) |
        (1 << CGEventType.leftMouseDragged.rawValue) |
        (1 << CGEventType.rightMouseDragged.rawValue) |
        (1 << CGEventType.otherMouseDragged.rawValue) |
        (1 << CGEventType.scrollWheel.rawValue) |
        (1 << CGEventType.keyDown.rawValue) |
        (1 << CGEventType.keyUp.rawValue) |
        (1 << CGEventType.flagsChanged.rawValue) |
        (1 << 14)

    init(
        onCleanModeUnlockRequested: @escaping @Sendable () -> Void,
        onCleanModeEscProgress: (@Sendable ([CFTimeInterval]) -> Void)? = nil,
        onTapDisabledByUserInput: (@Sendable () -> Void)? = nil
    ) {
        self.sharedState = CursorFreezeTapState(
            onCleanModeUnlockRequested: onCleanModeUnlockRequested,
            onCleanModeEscProgress: onCleanModeEscProgress,
            onTapDisabledByUserInput: onTapDisabledByUserInput
        )
    }

    static var isAccessibilityGranted: Bool {
        AXIsProcessTrusted()
    }

    static var isSecureEventInputEnabled: Bool {
        IsSecureEventInputEnabled()
    }

    static func requestAccessibilityPrompt() {
        let key = "AXTrustedCheckOptionPrompt" as CFString
        let options = [key: kCFBooleanTrue as Any] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    var isTapInstalled: Bool {
        registration?.isHealthy ?? false
    }

    @discardableResult
    func startIfAuthorized(cleanMode: Bool = false) -> Bool {
        guard Self.isAccessibilityGranted else {
            stop()
            return false
        }

        if let existing = registration {
            if existing.usesCleanModeMask == cleanMode && existing.ensureEnabled() {
                return true
            }
            existing.invalidate()
            registration = nil
        }

        let mask = cleanMode ? Self.cleanModeEventMask : Self.normalEventMask
        let userInfo = Unmanaged.passUnretained(sharedState).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, refcon in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                let state = Unmanaged<CursorFreezeTapState>.fromOpaque(refcon).takeUnretainedValue()
                return state.handleEvent(type: type, event: event)
            },
            userInfo: userInfo
        ) else {
            AppLogger.general.error("CGEvent.tapCreate failed (cleanMode=\(cleanMode, privacy: .public))")
            return false
        }

        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            CFMachPortInvalidate(tap)
            AppLogger.general.error("CFMachPortCreateRunLoopSource returned nil")
            return false
        }

        sharedState.setTapPointer(tap)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        guard CGEvent.tapIsEnabled(tap: tap) else {
            sharedState.setTapPointer(nil)
            CFRunLoopSourceInvalidate(source)
            CFMachPortInvalidate(tap)
            AppLogger.general.error("CGEvent.tapEnable did not activate tap")
            return false
        }

        registration = EventTapRegistrationBox(
            tap: tap,
            source: source,
            sharedState: sharedState,
            usesCleanModeMask: cleanMode
        )
        return true
    }

    func stop() {
        registration?.invalidate()
        registration = nil
        sharedState.setCursorFrozen(false, timestamp: CACurrentMediaTime())
        sharedState.setCleanModeActive(false)
    }

    @discardableResult
    func setCleanModeActive(_ active: Bool, durationSeconds: CFTimeInterval = 60) -> Bool {
        if active {
            guard startIfAuthorized(cleanMode: true) else {
                sharedState.setCleanModeActive(false)
                return false
            }
            sharedState.setCleanModeActive(true, durationSeconds: durationSeconds)
            return true
        } else {
            sharedState.setCleanModeActive(false)
            if Self.isAccessibilityGranted {
                _ = startIfAuthorized(cleanMode: false)
            } else {
                stop()
            }
            return true
        }
    }
}
