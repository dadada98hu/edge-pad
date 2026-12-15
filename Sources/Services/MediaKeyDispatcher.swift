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
    static func postMediaKey(_ key: SystemMediaKey) {
        postKeyEvent(keyCode: key.rawValue, isDown: true)
        postKeyEvent(keyCode: key.rawValue, isDown: false)
    }

    private static func postKeyEvent(keyCode: Int32, isDown: Bool) {
        let flagsRaw: UInt = isDown ? 0x0a00 : 0x0b00
        let data1 = (Int(keyCode) << 16) | Int(flagsRaw)
        guard let event = NSEvent.otherEvent(
            with: .systemDefined,
            location: .zero,
            modifierFlags: NSEvent.ModifierFlags(rawValue: flagsRaw),
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            subtype: 8,
            data1: data1,
            data2: -1
        ), let cgEvent = event.cgEvent else {
            return
        }
        cgEvent.post(tap: .cghidEventTap)
    }

    static func postMiddleClickAtCurrentCursor() {
        guard let location = CGEvent(source: nil)?.location else { return }
        guard let down = CGEvent(
            mouseEventSource: nil,
            mouseType: .otherMouseDown,
            mouseCursorPosition: location,
            mouseButton: .center
        ), let up = CGEvent(
            mouseEventSource: nil,
            mouseType: .otherMouseUp,
            mouseCursorPosition: location,
            mouseButton: .center
        ) else {
            return
        }
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    private static var scrollPixelResidual: Double = 0

    static func resetScrollResidual() {
        scrollPixelResidual = 0
    }

    static func postSmoothVerticalScroll(deltaNormalized: Double) {
        let exact = (deltaNormalized * 420.0) + scrollPixelResidual
        let pixels = Int32(exact.rounded(.towardZero))
        scrollPixelResidual = exact - Double(pixels)
        guard pixels != 0 else { return }
        guard let event = CGEvent(
            scrollWheelEvent2Source: nil,
            units: .pixel,
            wheelCount: 1,
            wheel1: pixels,
            wheel2: 0,
            wheel3: 0
        ) else {
            return
        }
        event.post(tap: .cghidEventTap)
    }
}
