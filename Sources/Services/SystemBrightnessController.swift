import AppKit
import CoreGraphics
import Foundation
import ObjectiveC.runtime
import os

struct BrightnessStatusSnapshot: Equatable, Sendable {
    let brightness: Float
    let backendDescription: String
    let isHardwareReadable: Bool
}

private enum DisplayServicesLoader {
    typealias CanChangeFn = @convention(c) (CGDirectDisplayID) -> UInt8
    typealias GetBrightnessFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    typealias SetBrightnessFn = @convention(c) (CGDirectDisplayID, Float) -> Int32

    struct Symbols: Sendable {
        let canChange: CanChangeFn?
        let getBrightness: GetBrightnessFn?
        let setBrightness: SetBrightnessFn?
    }

    static let symbols: Symbols = {
        let path = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"
        guard let handle = dlopen(path, RTLD_LAZY) else {
            return Symbols(canChange: nil, getBrightness: nil, setBrightness: nil)
        }
        let canChange = dlsym(handle, "DisplayServicesCanChangeBrightness").map { unsafeBitCast($0, to: CanChangeFn.self) }
        let getFn = dlsym(handle, "DisplayServicesGetBrightness").map { unsafeBitCast($0, to: GetBrightnessFn.self) }
        let setFn = dlsym(handle, "DisplayServicesSetBrightness").map { unsafeBitCast($0, to: SetBrightnessFn.self) }
        return Symbols(canChange: canChange, getBrightness: getFn, setBrightness: setFn)
    }()
}

private final class CoreBrightnessClientBox {
    let client: NSObject

    init?() {
        let bundle = Bundle(path: "/System/Library/PrivateFrameworks/CoreBrightness.framework")
        guard bundle?.load() == true,
              let cls = NSClassFromString("BrightnessSystemClient") as? NSObject.Type else {
            return nil
        }
        self.client = cls.init()
    }

    deinit {
        let selector = NSSelectorFromString("cancel")
        if let method = class_getInstanceMethod(type(of: client), selector) {
            typealias CancelFn = @convention(c) (AnyObject, Selector) -> Void
            let fn = unsafeBitCast(method_getImplementation(method), to: CancelFn.self)
            fn(client, selector)
        }
    }
}

/// 3-tier resilient macOS brightness controller:
/// Tier 1: DisplayServices.framework (smooth continuous control for active controllable display),
/// Tier 2: CoreBrightness.framework BrightnessSystemClient (only when an active awake built-in display exists),
/// Tier 3: HID NX_KEYTYPE_BRIGHTNESS_UP/DOWN step pulses (fallback for clamshell/external displays).
@MainActor
final class SystemBrightnessController {
    private struct TargetDisplayInfo {
        let displayID: CGDirectDisplayID
        let hasAwakeBuiltIn: Bool
        let targetIsBuiltIn: Bool
    }

    private var coreBrightnessBox: CoreBrightnessClientBox?
    private var virtualBrightnessFallback: Float = 0.5
    private var hidStepAccumulator: Float = 0
    private var savedBrightnessBeforeDim: Float?

    private let appObservers = NotificationObserverBox(center: NotificationCenter.default)
    private let workspaceObservers = NotificationObserverBox(center: NSWorkspace.shared.notificationCenter)
    var onDisplaysChanged: (() -> Void)?

    init() {
        coreBrightnessBox = CoreBrightnessClientBox()
        installDisplayObservers()
    }

    private func installDisplayObservers() {
        let screenToken = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleDisplayTopologyChanged()
            }
        }
        appObservers.add(screenToken)

        let wakeToken = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleDisplayTopologyChanged()
            }
        }
        workspaceObservers.add(wakeToken)
    }

    private func handleDisplayTopologyChanged() {
        hidStepAccumulator = 0
        savedBrightnessBeforeDim = nil
        coreBrightnessBox = CoreBrightnessClientBox()
        onDisplaysChanged?()
    }

    private func canChangeDisplayServices(_ displayID: CGDirectDisplayID) -> Bool {
        guard let fn = DisplayServicesLoader.symbols.canChange else { return false }
        return fn(displayID) != 0
    }

    private func targetDisplayInfo() -> TargetDisplayInfo {
        var displayCount: UInt32 = 0
        var displays = [CGDirectDisplayID](repeating: 0, count: 16)
        var activeIDs: [CGDirectDisplayID] = []
        if CGGetActiveDisplayList(16, &displays, &displayCount) == .success {
            for idx in 0..<Int(displayCount) {
                let id = displays[idx]
                if CGDisplayIsAsleep(id) == 0 {
                    activeIDs.append(id)
                }
            }
        }

        let awakeBuiltIn = activeIDs.first { CGDisplayIsBuiltin($0) != 0 }
        let mainID = CGMainDisplayID()

        // Prefer controllable active main display (e.g., Apple Studio Display or built-in main screen).
        if activeIDs.contains(mainID) && canChangeDisplayServices(mainID) {
            return TargetDisplayInfo(
                displayID: mainID,
                hasAwakeBuiltIn: awakeBuiltIn != nil,
                targetIsBuiltIn: CGDisplayIsBuiltin(mainID) != 0
            )
        }
        if let builtIn = awakeBuiltIn {
            return TargetDisplayInfo(
                displayID: builtIn,
                hasAwakeBuiltIn: true,
                targetIsBuiltIn: true
            )
        }
        return TargetDisplayInfo(
            displayID: activeIDs.first ?? mainID,
            hasAwakeBuiltIn: false,
            targetIsBuiltIn: false
        )
    }

    func currentBrightness() -> BrightnessStatusSnapshot {
        currentBrightness(using: targetDisplayInfo())
    }

    private func currentBrightness(using info: TargetDisplayInfo) -> BrightnessStatusSnapshot {
        // Tier 1: DisplayServices
        if canChangeDisplayServices(info.displayID),
           let getFn = DisplayServicesLoader.symbols.getBrightness {
            var value: Float = 0
            if getFn(info.displayID, &value) == 0, value.isFinite {
                let clamped = min(max(value, 0), 1)
                virtualBrightnessFallback = clamped
                return BrightnessStatusSnapshot(
                    brightness: clamped,
                    backendDescription: String(localized: "DisplayServices · Smooth Built-in"),
                    isHardwareReadable: true
                )
            }
        }

        // Tier 2: CoreBrightness (only when an awake built-in panel exists; never hijack clamshell external monitors)
        if info.hasAwakeBuiltIn && info.targetIsBuiltIn,
           let cbValue = readCoreBrightnessNormalized() {
            virtualBrightnessFallback = cbValue
            return BrightnessStatusSnapshot(
                brightness: cbValue,
                backendDescription: String(localized: "CoreBrightness · Fallback"),
                isHardwareReadable: true
            )
        }

        // Tier 3: HID step fallback
        return BrightnessStatusSnapshot(
            brightness: virtualBrightnessFallback,
            backendDescription: String(localized: "HID Brightness Keys (Stepped)"),
            isHardwareReadable: false
        )
    }

    @discardableResult
    func setBrightness(_ target: Float) -> BrightnessStatusSnapshot {
        setBrightness(target, using: targetDisplayInfo())
    }

    @discardableResult
    private func setBrightness(_ target: Float, using info: TargetDisplayInfo) -> BrightnessStatusSnapshot {
        let clamped = target.isFinite ? min(max(target, 0), 1) : 0.5

        if canChangeDisplayServices(info.displayID),
           let setFn = DisplayServicesLoader.symbols.setBrightness,
           setFn(info.displayID, clamped) == 0 {
            virtualBrightnessFallback = clamped
            return BrightnessStatusSnapshot(
                brightness: clamped,
                backendDescription: String(localized: "DisplayServices · Smooth Built-in"),
                isHardwareReadable: true
            )
        }

        if info.hasAwakeBuiltIn && info.targetIsBuiltIn && writeCoreBrightnessNormalized(clamped) {
            virtualBrightnessFallback = clamped
            return BrightnessStatusSnapshot(
                brightness: clamped,
                backendDescription: String(localized: "CoreBrightness · Fallback"),
                isHardwareReadable: true
            )
        }

        virtualBrightnessFallback = clamped
        return BrightnessStatusSnapshot(
            brightness: clamped,
            backendDescription: String(localized: "HID Brightness Keys (Stepped)"),
            isHardwareReadable: false
        )
    }

    func adjustBrightness(by delta: Float) -> BrightnessStatusSnapshot {
        guard delta.isFinite else { return currentBrightness() }
        let info = targetDisplayInfo()
        let status = currentBrightness(using: info)
        let next = min(max(status.brightness + delta, 0), 1)

        if status.isHardwareReadable {
            hidStepAccumulator = 0
            return setBrightness(next, using: info)
        }

        // Tier 3: Quantize continuous swipe delta into 1/16 HID brightness key pulses (capped per frame).
        hidStepAccumulator += delta
        let stepSize: Float = 1.0 / 16.0
        var emitted = 0
        while hidStepAccumulator >= stepSize && emitted < 4 {
            MediaKeyDispatcher.postMediaKey(.brightnessUp)
            hidStepAccumulator -= stepSize
            emitted += 1
        }
        while hidStepAccumulator <= -stepSize && emitted < 4 {
            MediaKeyDispatcher.postMediaKey(.brightnessDown)
            hidStepAccumulator += stepSize
            emitted += 1
        }
        if emitted == 4 {
            hidStepAccumulator = 0
        }
        virtualBrightnessFallback = next
        return BrightnessStatusSnapshot(
            brightness: next,
            backendDescription: String(localized: "HID Brightness Keys (Stepped)"),
            isHardwareReadable: false
        )
    }

    func toggleDimScreen() -> BrightnessStatusSnapshot {
        let info = targetDisplayInfo()
        let status = currentBrightness(using: info)
        if !status.isHardwareReadable {
            // Tier 3 HID mode: pulse actual brightness keys so the screen genuinely dims/restores.
            if savedBrightnessBeforeDim != nil && virtualBrightnessFallback <= 0.12 {
                savedBrightnessBeforeDim = nil
                for _ in 0..<10 {
                    MediaKeyDispatcher.postMediaKey(.brightnessUp)
                }
                virtualBrightnessFallback = 0.65
            } else {
                savedBrightnessBeforeDim = max(virtualBrightnessFallback, 0.5)
                for _ in 0..<14 {
                    MediaKeyDispatcher.postMediaKey(.brightnessDown)
                }
                virtualBrightnessFallback = 0.06
            }
            return BrightnessStatusSnapshot(
                brightness: virtualBrightnessFallback,
                backendDescription: status.backendDescription,
                isHardwareReadable: false
            )
        }
        if let saved = savedBrightnessBeforeDim, status.brightness <= 0.12 {
            savedBrightnessBeforeDim = nil
            return setBrightness(max(saved, 0.35), using: info)
        } else {
            savedBrightnessBeforeDim = max(status.brightness, 0.35)
            return setBrightness(0.06, using: info)
        }
    }

    private func readCoreBrightnessNormalized() -> Float? {
        guard let client = coreBrightnessBox?.client else { return nil }
        let selector = NSSelectorFromString("copyPropertyForKey:")
        guard let method = class_getInstanceMethod(type(of: client), selector) else { return nil }
        typealias CopyPropFn = @convention(c) (AnyObject, Selector, NSString) -> Unmanaged<AnyObject>?
        let fn = unsafeBitCast(method_getImplementation(method), to: CopyPropFn.self)
        guard let unmanaged = fn(client, selector, "DisplayBrightness" as NSString) else { return nil }
        let rawObj = unmanaged.takeRetainedValue()
        if let dict = rawObj as? [String: Any], let num = dict["Brightness"] as? NSNumber {
            let v = num.floatValue
            guard v.isFinite else { return nil }
            return min(max(v, 0), 1)
        }
        if let num = rawObj as? NSNumber {
            let v = num.floatValue
            guard v.isFinite else { return nil }
            return min(max(v, 0), 1)
        }
        return nil
    }

    private func writeCoreBrightnessNormalized(_ value: Float) -> Bool {
        guard value.isFinite, let client = coreBrightnessBox?.client else { return false }
        let selector = NSSelectorFromString("setProperty:forKey:")
        guard let method = class_getInstanceMethod(type(of: client), selector) else { return false }
        typealias SetPropFn = @convention(c) (AnyObject, Selector, AnyObject, NSString) -> ObjCBool
        let fn = unsafeBitCast(method_getImplementation(method), to: SetPropFn.self)
        let payload: NSDictionary = ["Brightness": NSNumber(value: value)]
        return fn(client, selector, payload, "DisplayBrightness" as NSString).boolValue
    }
}
