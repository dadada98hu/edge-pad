import AudioToolbox
import CoreAudio
import Foundation
import os

struct AudioStatusSnapshot: Equatable, Sendable {
    let deviceName: String
    let volume: Float
    let isMuted: Bool
    let isControllable: Bool
}

/// Nonisolated RAII holder guaranteeing CoreAudio HAL listener removal in `deinit`.
private final class AudioDeviceListenerBox {
    private var address: AudioObjectPropertyAddress
    private var block: AudioObjectPropertyListenerBlock?

    init(address: AudioObjectPropertyAddress, block: @escaping AudioObjectPropertyListenerBlock) {
        self.address = address
        self.block = block
        let status = AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &self.address,
            DispatchQueue.main,
            block
        )
        if status != noErr {
            self.block = nil
            AppLogger.general.warning("Failed to register CoreAudio default output listener (status=\(status, privacy: .public))")
        }
    }

    func remove() {
        guard let block else { return }
        _ = AudioObjectRemovePropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            DispatchQueue.main,
            block
        )
        self.block = nil
    }

    deinit {
        remove()
    }
}

@MainActor
final class SystemAudioController {
    private enum VolumeControlTarget {
        case virtualMain
        case scalarMain
        case scalarChannels([UInt32])
    }

    private var hidStepAccumulator: Float = 0
    private var cachedDeviceName: (id: AudioDeviceID, name: String)?
    private var defaultDeviceListener: AudioDeviceListenerBox?
    var onOutputDeviceChanged: (() -> Void)?

    init() {
        installDefaultOutputListener()
    }

    private func installDefaultOutputListener() {
        let address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        defaultDeviceListener = AudioDeviceListenerBox(address: address) { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.hidStepAccumulator = 0
                self.cachedDeviceName = nil
                self.onOutputDeviceChanged?()
            }
        }
    }

    private func defaultOutputDeviceID() -> AudioDeviceID? {
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )
        guard status == noErr, deviceID != kAudioObjectUnknown else { return nil }
        return deviceID
    }

    private func outputDeviceName(for deviceID: AudioDeviceID) -> String {
        if let cached = cachedDeviceName, cached.id == deviceID {
            return cached.name
        }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var nameRef: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &nameRef)
        let resolved: String
        if status == noErr, let cfName = nameRef?.takeRetainedValue() {
            resolved = cfName as String
        } else {
            resolved = String(localized: "Output Device #\(deviceID)")
        }
        cachedDeviceName = (deviceID, resolved)
        return resolved
    }

    func outputDeviceName() -> String {
        guard let deviceID = defaultOutputDeviceID() else {
            return String(localized: "Unknown Output Device")
        }
        return outputDeviceName(for: deviceID)
    }

    private func preferredStereoChannels(for deviceID: AudioDeviceID) -> [UInt32] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyPreferredChannelsForStereo,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(deviceID, &address) {
            var channels: [UInt32] = [1, 2]
            var size = UInt32(MemoryLayout<UInt32>.size * 2)
            let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &channels)
            if status == noErr, channels[0] != 0, channels[1] != 0 {
                return Array(Set(channels)).sorted()
            }
        }
        return [1, 2]
    }

    private func isPropertySettable(_ deviceID: AudioDeviceID, address: inout AudioObjectPropertyAddress) -> Bool {
        guard AudioObjectHasProperty(deviceID, &address) else { return false }
        var settable = DarwinBoolean(false)
        return AudioObjectIsPropertySettable(deviceID, &address, &settable) == noErr && settable.boolValue
    }

    private func controllableVolumeTarget(for deviceID: AudioDeviceID) -> VolumeControlTarget? {
        var virtualAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if isPropertySettable(deviceID, address: &virtualAddress) {
            return .virtualMain
        }

        var mainScalarAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if isPropertySettable(deviceID, address: &mainScalarAddress) {
            return .scalarMain
        }

        let channels = preferredStereoChannels(for: deviceID)
        let settableChannels = channels.filter { ch in
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: ch
            )
            return isPropertySettable(deviceID, address: &addr)
        }
        if !settableChannels.isEmpty {
            return .scalarChannels(settableChannels)
        }
        return nil
    }

    private func readVolume(for deviceID: AudioDeviceID, target: VolumeControlTarget) -> Float? {
        var address: AudioObjectPropertyAddress
        switch target {
        case .virtualMain:
            address = AudioObjectPropertyAddress(
                mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
        case .scalarMain:
            address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
        case .scalarChannels(let channels):
            guard let first = channels.first else { return nil }
            address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: first
            )
        }
        var volume: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &volume)
        guard status == noErr, volume.isFinite else { return nil }
        return min(max(volume, 0), 1)
    }

    private func writeVolume(_ clamped: Float, for deviceID: AudioDeviceID, target: VolumeControlTarget) -> Bool {
        var val = Float32(clamped)
        let size = UInt32(MemoryLayout<Float32>.size)
        switch target {
        case .virtualMain:
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            return AudioObjectSetPropertyData(deviceID, &addr, 0, nil, size, &val) == noErr
        case .scalarMain:
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            return AudioObjectSetPropertyData(deviceID, &addr, 0, nil, size, &val) == noErr
        case .scalarChannels(let channels):
            var anySucceeded = false
            for ch in channels {
                var addr = AudioObjectPropertyAddress(
                    mSelector: kAudioDevicePropertyVolumeScalar,
                    mScope: kAudioDevicePropertyScopeOutput,
                    mElement: ch
                )
                if AudioObjectSetPropertyData(deviceID, &addr, 0, nil, size, &val) == noErr {
                    anySucceeded = true
                }
            }
            return anySucceeded
        }
    }

    private func isMuted(for deviceID: AudioDeviceID, knownVolume: Float? = nil) -> Bool {
        var mainMute = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(deviceID, &mainMute) {
            var muted: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            if AudioObjectGetPropertyData(deviceID, &mainMute, 0, nil, &size, &muted) == noErr {
                return muted != 0
            }
        }
        // Fallback to first stereo channel mute if main mute isn't exposed.
        let ch = preferredStereoChannels(for: deviceID).first ?? 1
        var chMute = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: ch
        )
        if AudioObjectHasProperty(deviceID, &chMute) {
            var muted: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            if AudioObjectGetPropertyData(deviceID, &chMute, 0, nil, &size, &muted) == noErr {
                return muted != 0
            }
        }
        return (knownVolume ?? 1.0) <= 0.001
    }

    @discardableResult
    private func setMuted(_ muted: Bool, for deviceID: AudioDeviceID) -> Bool {
        var mainMute = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var val: UInt32 = muted ? 1 : 0
        let size = UInt32(MemoryLayout<UInt32>.size)
        if isPropertySettable(deviceID, address: &mainMute) {
            return AudioObjectSetPropertyData(deviceID, &mainMute, 0, nil, size, &val) == noErr
        }

        let channels = preferredStereoChannels(for: deviceID)
        var anySet = false
        for ch in channels {
            var chMute = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: ch
            )
            if isPropertySettable(deviceID, address: &chMute),
               AudioObjectSetPropertyData(deviceID, &chMute, 0, nil, size, &val) == noErr {
                anySet = true
            }
        }
        return anySet
    }

    func adjustVolume(by delta: Float) -> AudioStatusSnapshot {
        guard delta.isFinite else { return snapshot() }
        guard let deviceID = defaultOutputDeviceID() else {
            return AudioStatusSnapshot(
                deviceName: String(localized: "Unknown Output Device"),
                volume: 0,
                isMuted: false,
                isControllable: false
            )
        }

        let name = outputDeviceName(for: deviceID)
        guard let target = controllableVolumeTarget(for: deviceID),
              let current = readVolume(for: deviceID, target: target) else {
            // Outputs without writable software gain (e.g. HDMI/DP) fall back to HID volume key pulses (capped per frame).
            hidStepAccumulator += delta
            let stepSize: Float = 1.0 / 16.0
            var emitted = 0
            while hidStepAccumulator >= stepSize && emitted < 4 {
                MediaKeyDispatcher.postMediaKey(.soundUp)
                hidStepAccumulator -= stepSize
                emitted += 1
            }
            while hidStepAccumulator <= -stepSize && emitted < 4 {
                MediaKeyDispatcher.postMediaKey(.soundDown)
                hidStepAccumulator += stepSize
                emitted += 1
            }
            if emitted == 4 {
                hidStepAccumulator = 0
            }
            return AudioStatusSnapshot(
                deviceName: name,
                volume: 0,
                isMuted: isMuted(for: deviceID, knownVolume: nil),
                isControllable: false
            )
        }

        hidStepAccumulator = 0
        let wasMuted = isMuted(for: deviceID, knownVolume: current)
        var next = min(max(current + delta, 0), 1)
        if wasMuted && delta > 0 {
            // Ensure upward gestures cleanly unmute even from tiny 120Hz deltas near 0%.
            next = max(next, 0.02)
            _ = setMuted(false, for: deviceID)
        }

        _ = writeVolume(next, for: deviceID, target: target)
        let applied = readVolume(for: deviceID, target: target) ?? next

        let finalMuted: Bool
        if applied <= 0.002 {
            _ = setMuted(true, for: deviceID)
            finalMuted = true
        } else {
            if wasMuted && delta > 0 {
                _ = setMuted(false, for: deviceID)
            }
            finalMuted = isMuted(for: deviceID, knownVolume: applied)
        }

        return AudioStatusSnapshot(
            deviceName: name,
            volume: applied,
            isMuted: finalMuted,
            isControllable: true
        )
    }

    struct MuteToggleResolution: Equatable, Sendable {
        let shouldPostHIDMuteKey: Bool
        let effectiveMuted: Bool
        let resolvedVolume: Float
    }

    static func resolveToggleMute(
        currentVolume: Float?,
        nextMuted: Bool,
        hasVolumeTarget: Bool,
        hardwareMuteChanged: Bool,
        writeFloorVolume: () -> Float?,
        queryFallbackMuted: (Float?) -> Bool
    ) -> MuteToggleResolution {
        var resolvedVol = currentVolume
        var liftedFromZero = false
        if !nextMuted, hasVolumeTarget, let currentVolume, currentVolume <= 0.002 {
            // Unmuting after sliding volume to 0% restores a gentle audible floor (1/16 step),
            // matching macOS's native Mute key without ever overwriting an unreadable (nil) volume
            // and working even on USB DACs without a hardware kAudioDevicePropertyMute control.
            if let applied = writeFloorVolume() {
                resolvedVol = applied
                liftedFromZero = true
            }
        }
        let shouldPostHID = !hardwareMuteChanged && !liftedFromZero
        let effectiveMuted = shouldPostHID
            ? queryFallbackMuted(resolvedVol)
            : nextMuted
        return MuteToggleResolution(
            shouldPostHIDMuteKey: shouldPostHID,
            effectiveMuted: effectiveMuted,
            resolvedVolume: resolvedVol ?? (effectiveMuted ? 0 : 0.5)
        )
    }

    func toggleMute() -> AudioStatusSnapshot {
        guard let deviceID = defaultOutputDeviceID() else {
            MediaKeyDispatcher.postMediaKey(.mute)
            return AudioStatusSnapshot(
                deviceName: String(localized: "Unknown Output Device"),
                volume: 0,
                isMuted: false,
                isControllable: false
            )
        }

        let name = outputDeviceName(for: deviceID)
        let target = controllableVolumeTarget(for: deviceID)
        let currentVol = target.flatMap { readVolume(for: deviceID, target: $0) }
        let currentlyMuted = isMuted(for: deviceID, knownVolume: currentVol)
        let nextMuted = !currentlyMuted

        let changed = setMuted(nextMuted, for: deviceID)
        let resolution = Self.resolveToggleMute(
            currentVolume: currentVol,
            nextMuted: nextMuted,
            hasVolumeTarget: target != nil,
            hardwareMuteChanged: changed,
            writeFloorVolume: {
                guard let target else { return nil }
                let floorVolume: Float = 1.0 / 16.0
                guard writeVolume(floorVolume, for: deviceID, target: target) else { return nil }
                return readVolume(for: deviceID, target: target) ?? floorVolume
            },
            queryFallbackMuted: { vol in
                isMuted(for: deviceID, knownVolume: vol)
            }
        )
        if resolution.shouldPostHIDMuteKey {
            MediaKeyDispatcher.postMediaKey(.mute)
        }
        return AudioStatusSnapshot(
            deviceName: name,
            volume: resolution.resolvedVolume,
            isMuted: resolution.effectiveMuted,
            isControllable: target != nil
        )
    }

    func snapshot() -> AudioStatusSnapshot {
        guard let deviceID = defaultOutputDeviceID() else {
            return AudioStatusSnapshot(
                deviceName: String(localized: "Unknown Output Device"),
                volume: 0,
                isMuted: false,
                isControllable: false
            )
        }
        let name = outputDeviceName(for: deviceID)
        let target = controllableVolumeTarget(for: deviceID)
        let vol = target.flatMap { readVolume(for: deviceID, target: $0) }
        return AudioStatusSnapshot(
            deviceName: name,
            volume: vol ?? 0,
            isMuted: isMuted(for: deviceID, knownVolume: vol),
            isControllable: vol != nil
        )
    }
}
