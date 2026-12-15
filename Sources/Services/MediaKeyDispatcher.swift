import AppKit
import CoreGraphics
import Foundation

enum SystemMediaKey: Int32 {
    case soundUp = 0
    case soundDown = 1
    case brightnessUp = 2
    case brightnessDown = 3
    case mute = 7
    case playPause = 16
    case nextTrack = 17
    case previousTrack = 18
}

@MainActor
enum MediaKeyDispatcher {
    /// Custom tag written to `CGEventField.eventSourceUserData` so EdgePad's own
    /// `CursorFreezeEventTap` recognizes and passes through self-generated events.
    nonisolated static let syntheticEventMagic: Int64 = 0x4550_4144_5359_4E43

    static var canPostSyntheticEvents: Bool {
        CGPreflightPostEventAccess()
    }

    private static func makeEventSource() -> CGEventSource? {
        let source = CGEventSource(stateID: .hidSystemState)
        source?.userData = syntheticEventMagic
        return source
    }

    static func postMediaKey(_ key: SystemMediaKey) {
        postKeyEvent(keyCode: key.rawValue, isDown: true)
        postKeyEvent(keyCode: key.rawValue, isDown: false)
    }

    private static func postKeyEvent(keyCode: Int32, isDown: Bool) {
        let stateFlags: Int = isDown ? 0x0a00 : 0x0b00
        let data1 = (Int(keyCode) << 16) | stateFlags
        guard let event = NSEvent.otherEvent(
            with: .systemDefined,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            subtype: 8,
            data1: data1,
            data2: -1
        ), let cgEvent = event.cgEvent else {
            return
        }
        cgEvent.setIntegerValueField(.eventSourceUserData, value: syntheticEventMagic)
        cgEvent.post(tap: .cghidEventTap)
    }

    @discardableResult
    static func postMiddleClickAtCurrentCursor() -> Bool {
        guard let source = makeEventSource(),
              let location = CGEvent(source: nil)?.location,
              let down = CGEvent(
                  mouseEventSource: source,
                  mouseType: .otherMouseDown,
                  mouseCursorPosition: location,
                  mouseButton: .center
              ),
              let up = CGEvent(
                  mouseEventSource: source,
                  mouseType: .otherMouseUp,
                  mouseCursorPosition: location,
                  mouseButton: .center
              ) else {
            return false
        }
        down.setIntegerValueField(.mouseEventClickState, value: 1)
        up.setIntegerValueField(.mouseEventClickState, value: 1)
        down.setIntegerValueField(.eventSourceUserData, value: syntheticEventMagic)
        up.setIntegerValueField(.eventSourceUserData, value: syntheticEventMagic)
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        return true
    }

    private static var scrollPixelResidual: Double = 0
    private static var isScrollStreamActive = false

    static func resetScrollResidual() {
        scrollPixelResidual = 0
        guard isScrollStreamActive else { return }
        isScrollStreamActive = false
        if let source = makeEventSource(),
           let endEvent = CGEvent(
               scrollWheelEvent2Source: source,
               units: .pixel,
               wheelCount: 1,
               wheel1: 0,
               wheel2: 0,
               wheel3: 0
           ) {
            endEvent.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            endEvent.setIntegerValueField(.scrollWheelEventScrollPhase, value: 4) // kCGScrollPhaseEnded
            endEvent.setIntegerValueField(.eventSourceUserData, value: syntheticEventMagic)
            endEvent.post(tap: .cghidEventTap)
        }
    }

    static func postSmoothVerticalScroll(deltaNormalized: Double) {
        guard deltaNormalized.isFinite else { return }
        let rawExact = (deltaNormalized * 420.0) + scrollPixelResidual
        guard rawExact.isFinite else {
            scrollPixelResidual = 0
            return
        }
        let clampedExact = min(max(rawExact, -2000.0), 2000.0)
        let pixels = Int32(clampedExact.rounded(.towardZero))
        scrollPixelResidual = clampedExact - Double(pixels)
        guard pixels != 0 else { return }

        guard let source = makeEventSource(),
              let event = CGEvent(
                  scrollWheelEvent2Source: source,
                  units: .pixel,
                  wheelCount: 1,
                  wheel1: pixels,
                  wheel2: 0,
                  wheel3: 0
              ) else {
            return
        }
        let phase: Int64 = isScrollStreamActive ? 2 : 1 // kCGScrollPhaseChanged : kCGScrollPhaseBegan
        isScrollStreamActive = true
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        event.setIntegerValueField(.eventSourceUserData, value: syntheticEventMagic)
        event.post(tap: .cghidEventTap)
    }
}
