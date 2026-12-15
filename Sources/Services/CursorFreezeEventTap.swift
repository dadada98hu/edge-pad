import AppKit
import ApplicationServices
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

    private let lock = OSAllocatedUnfairLock(initialState: Inner())
    private let onCleanModeUnlockRequested: @Sendable () -> Void

    init(onCleanModeUnlockRequested: @escaping @Sendable () -> Void) {
        self.onCleanModeUnlockRequested = onCleanModeUnlockRequested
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
        }
    }

    /// Pure deterministic decision function suitable for unit testing without WindowServer side effects.
    func evaluateEvent(
        type: CGEventType,
        now: CFTimeInterval,
        keyCode: Int64 = -1,
        isAutorepeat: Bool = false,
        flags: CGEventFlags = [],
        location: CGPoint = .zero
    ) -> TapEventDecision {
        // 1. Clean Mode deadline & escape hatch check (runs on EVERY event type, including tapDisabledByTimeout).
        let cleanDecision: TapEventDecision? = lock.withLock { state in
            guard state.isCleanModeActive else { return nil }

            // Independent tap-level safety deadline guarantees unlock even under Secure Event Input.
            if state.cleanModeDeadline > 0 && now >= state.cleanModeDeadline {
                state.isCleanModeActive = false
                state.cleanModeDeadline = 0
                state.cleanModeEscPressTimestamps.removeAll()
                return .unlockCleanModeAndPassThrough
            }

            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                return nil
            }

            if type == .keyDown {
                // Cmd + Opt + Q (keyCode 12) immediately unlocks.
                if keyCode == 12 && flags.contains(.maskCommand) && flags.contains(.maskAlternate) {
                    state.isCleanModeActive = false
                    state.cleanModeDeadline = 0
                    state.cleanModeEscPressTimestamps.removeAll()
                    return .unlockCleanModeAndSuppress
                }
                // Triple non-repeat Esc (keyCode 53) within 1.4s immediately unlocks.
                if keyCode == 53 && !isAutorepeat {
                    state.cleanModeEscPressTimestamps.append(now)
                    state.cleanModeEscPressTimestamps.removeAll { (now - $0) > 1.4 }
                    if state.cleanModeEscPressTimestamps.count >= 3 {
                        state.isCleanModeActive = false
                        state.cleanModeDeadline = 0
                        state.cleanModeEscPressTimestamps.removeAll()
                        return .unlockCleanModeAndSuppress
                    }
                }
            }
            return .suppress
        }

        if let cleanDecision {
            return cleanDecision
        }

        // 2. Edge-slide / corner-tap cursor freeze + Tap-to-Click suppression.
        if type == .mouseMoved || type == .leftMouseDown || type == .leftMouseUp {
            return lock.withLock { state in
                // Always swallow orphaned leftMouseUp paired with a suppressed leftMouseDown.
                if type == .leftMouseUp && state.suppressedLeftMouseDown {
                    state.suppressedLeftMouseDown = false
                    return .suppress
                }

                guard state.isCursorFrozen else {
                    return .passThrough
                }

                if (now - state.lastFreezeUpdate) > Self.freezeWatchdogTimeout {
                    state.isCursorFrozen = false
                    state.frozenAnchor = nil
                    return .passThrough
                }

                if type == .leftMouseDown {
                    state.suppressedLeftMouseDown = true
                    return .suppress
                }

                if type == .leftMouseUp {
                    return .suppress
                }

                if state.frozenAnchor == nil {
                    state.frozenAnchor = location
                }
                if let anchor = state.frozenAnchor {
                    return .freezeCursorAt(anchor)
                }
                return .suppress
            }
        }

        return .passThrough
    }

    func handleEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let now = CACurrentMediaTime()

        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            let bits = lock.withLock { $0.tapPointerBits }
            if bits != 0, let ptr = UnsafeMutableRawPointer(bitPattern: bits) {
                let tap = Unmanaged<CFMachPort>.fromOpaque(ptr).takeUnretainedValue()
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            if evaluateEvent(type: type, now: now) == .unlockCleanModeAndPassThrough {
                onCleanModeUnlockRequested()
            }
            return Unmanaged.passUnretained(event)
        }

        let keyCode = type == .keyDown ? event.getIntegerValueField(.keyboardEventKeycode) : -1
        let isAutorepeat = type == .keyDown ? (event.getIntegerValueField(.keyboardEventAutorepeat) != 0) : false
        let flags = type == .keyDown ? event.flags : []
        let eventLocation = type == .mouseMoved ? event.location : .zero

        switch evaluateEvent(
            type: type,
            now: now,
            keyCode: keyCode,
            isAutorepeat: isAutorepeat,
            flags: flags,
            location: eventLocation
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
}

/// Manages the global CGEventTap lifecycle on MainActor while delegating hot-path event filtering
/// to `CursorFreezeTapState`.
@MainActor
final class CursorFreezeEventTap {
    let sharedState: CursorFreezeTapState
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    init(onCleanModeUnlockRequested: @escaping @Sendable () -> Void) {
        self.sharedState = CursorFreezeTapState(onCleanModeUnlockRequested: onCleanModeUnlockRequested)
    }

    static var isAccessibilityGranted: Bool {
        AXIsProcessTrusted()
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
        eventTap != nil
    }

    @discardableResult
    func startIfAuthorized() -> Bool {
        guard Self.isAccessibilityGranted else {
            stop()
            return false
        }
        if let existing = eventTap {
            CGEvent.tapEnable(tap: existing, enable: true)
            return true
        }

        let mask: CGEventMask =
            (1 << CGEventType.mouseMoved.rawValue) |
            (1 << CGEventType.leftMouseDown.rawValue) |
            (1 << CGEventType.leftMouseUp.rawValue) |
            (1 << CGEventType.rightMouseDown.rawValue) |
            (1 << CGEventType.rightMouseUp.rawValue) |
            (1 << CGEventType.otherMouseDown.rawValue) |
            (1 << CGEventType.otherMouseUp.rawValue) |
            (1 << CGEventType.leftMouseDragged.rawValue) |
            (1 << CGEventType.rightMouseDragged.rawValue) |
            (1 << CGEventType.scrollWheel.rawValue) |
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.keyUp.rawValue) |
            (1 << CGEventType.flagsChanged.rawValue)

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
            return false
        }

        sharedState.setTapPointer(tap)
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        eventTap = tap
        runLoopSource = source
        return true
    }

    func stop() {
        sharedState.setTapPointer(nil)
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        eventTap = nil
        runLoopSource = nil
        sharedState.setCursorFrozen(false, timestamp: CACurrentMediaTime())
        sharedState.setCleanModeActive(false)
    }

    func setCleanModeActive(_ active: Bool, durationSeconds: CFTimeInterval = 60) {
        sharedState.setCleanModeActive(active, durationSeconds: durationSeconds)
    }
}
