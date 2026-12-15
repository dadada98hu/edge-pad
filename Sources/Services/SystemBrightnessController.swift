import CoreGraphics
import Foundation
import ObjectiveC.runtime

struct BrightnessStatusSnapshot: Equatable, Sendable {
    let brightness: Float
    let backendDescription: String
    let isHardwareReadable: Bool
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
/// Tier 1: DisplayServices.framework (smooth continuous built-in panel control when lid is open),
/// Tier 2: CoreBrightness.framework BrightnessSystemClient (fallback read/write),
/// Tier 3: HID NX_KEYTYPE_BRIGHTNESS_UP/DOWN step pulses (fallback for clamshell/external displays).
@MainActor
final class SystemBrightnessController {
    private typealias CanChangeFn = @convention(c) (CGDirectDisplayID) -> Bool
    private typealias GetBrightnessFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetBrightnessFn = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private var dsHandle: UnsafeMutableRawPointer?
    private var canChangeFn: CanChangeFn?
    private var getFn: GetBrightnessFn?
    private var setFn: SetBrightnessFn?

    private var coreBrightnessBox: CoreBrightnessClientBox?
    private var virtualBrightnessFallback: Float = 0.5
    private var hidStepAccumulator: Float = 0
    private var savedBrightnessBeforeDim: Float?

    init() {
        loadDisplayServices()
        coreBrightnessBox = CoreBrightnessClientBox()
    }

    private func loadDisplayServices() {
        let path = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"
        guard let handle = dlopen(path, RTLD_LAZY) else { return }
        dsHandle = handle
        if let s = dlsym(handle, "DisplayServicesCanChangeBrightness") {
            canChangeFn = unsafeBitCast(s, to: CanChangeFn.self)
        }
        if let s = dlsym(handle, "DisplayServicesGetBrightness") {
            getFn = unsafeBitCast(s, to: GetBrightnessFn.self)
        }
        if let s = dlsym(handle, "DisplayServicesSetBrightness") {
            setFn = unsafeBitCast(s, to: SetBrightnessFn.self)
        }
    }

    private func targetDisplayID() -> CGDirectDisplayID {
        var displayCount: UInt32 = 0
        var displays = [CGDirectDisplayID](repeating: 0, count: 16)
        if CGGetOnlineDisplayList(16, &displays, &displayCount) == .success {
            for idx in 0..<Int(displayCount) {
                if CGDisplayIsBuiltin(displays[idx]) != 0 {
                    return displays[idx]
                }
            }
        }
        return CGMainDisplayID()
    }

    func currentBrightness() -> BrightnessStatusSnapshot {
        let displayID = targetDisplayID()

        // Tier 1: DisplayServices
        if let canChangeFn, let getFn, canChangeFn(displayID) {
            var value: Float = 0
            if getFn(displayID, &value) == 0, value.isFinite {
                let clamped = min(max(value, 0), 1)
                virtualBrightnessFallback = clamped
                return BrightnessStatusSnapshot(
                    brightness: clamped,
                    backendDescription: String(localized: "DisplayServices · Smooth Built-in"),
                    isHardwareReadable: true
                )
            }
        }

        // Tier 2: CoreBrightness BrightnessSystemClient
        if let cbValue = readCoreBrightnessNormalized() {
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
        let clamped = target.isFinite ? min(max(target, 0), 1) : 0.5
        let displayID = targetDisplayID()

        if let canChangeFn, let setFn, canChangeFn(displayID) {
            if setFn(displayID, clamped) == 0 {
                virtualBrightnessFallback = clamped
                return BrightnessStatusSnapshot(
                    brightness: clamped,
                    backendDescription: String(localized: "DisplayServices · Smooth Built-in"),
                    isHardwareReadable: true
                )
            }
        }

        if writeCoreBrightnessNormalized(clamped) {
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
        let status = currentBrightness()
        let next = min(max(status.brightness + delta, 0), 1)

        if status.isHardwareReadable {
            hidStepAccumulator = 0
            return setBrightness(next)
        }

        // Tier 3: Quantize continuous swipe delta into 1/16 HID brightness key pulses.
        hidStepAccumulator += delta
        let stepSize: Float = 1.0 / 16.0
        while hidStepAccumulator >= stepSize {
            MediaKeyDispatcher.postMediaKey(.brightnessUp)
            hidStepAccumulator -= stepSize
        }
        while hidStepAccumulator <= -stepSize {
            MediaKeyDispatcher.postMediaKey(.brightnessDown)
            hidStepAccumulator += stepSize
        }
        virtualBrightnessFallback = next
        return BrightnessStatusSnapshot(
            brightness: next,
            backendDescription: String(localized: "HID Brightness Keys (Stepped)"),
            isHardwareReadable: false
        )
    }

    func toggleDimScreen() -> BrightnessStatusSnapshot {
        let status = currentBrightness()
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
            return setBrightness(max(saved, 0.35))
        } else {
            savedBrightnessBeforeDim = max(status.brightness, 0.35)
            return setBrightness(0.06)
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
            return min(max(num.floatValue, 0), 1)
        }
        if let num = rawObj as? NSNumber {
            return min(max(num.floatValue, 0), 1)
        }
        return nil
    }

    private func writeCoreBrightnessNormalized(_ value: Float) -> Bool {
        guard let client = coreBrightnessBox?.client else { return false }
        let selector = NSSelectorFromString("setProperty:forKey:")
        guard let method = class_getInstanceMethod(type(of: client), selector) else { return false }
        typealias SetPropFn = @convention(c) (AnyObject, Selector, AnyObject, NSString) -> ObjCBool
        let fn = unsafeBitCast(method_getImplementation(method), to: SetPropFn.self)
        let payload: NSDictionary = ["Brightness": NSNumber(value: value)]
        return fn(client, selector, payload, "DisplayBrightness" as NSString).boolValue
    }
}
