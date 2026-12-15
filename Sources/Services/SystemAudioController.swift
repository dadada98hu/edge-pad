import AudioToolbox
import CoreAudio
import Foundation

struct AudioStatusSnapshot: Equatable, Sendable {
    let deviceName: String
    let volume: Float
    let isMuted: Bool
    let isControllable: Bool
}

@MainActor
final class SystemAudioController {
    private var hidStepAccumulator: Float = 0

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

    func outputDeviceName() -> String {
        guard let deviceID = defaultOutputDeviceID() else { return String(localized: "Unknown Output Device") }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var nameRef: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &nameRef)
        if status == noErr, let cfName = nameRef?.takeRetainedValue() {
            return cfName as String
        }
        return String(localized: "Output Device #\(deviceID)")
    }

    func currentVolume() -> Float? {
        guard let deviceID = defaultOutputDeviceID() else { return nil }
        var virtualAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(deviceID, &virtualAddress) {
            var volume: Float32 = 0
            var size = UInt32(MemoryLayout<Float32>.size)
            let status = AudioObjectGetPropertyData(deviceID, &virtualAddress, 0, nil, &size, &volume)
            if status == noErr, volume.isFinite {
                return min(max(volume, 0), 1)
            }
        }

        // Fallback to stereo channel 1 volume scalar for devices without VirtualMainVolume.
        var scalarAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: 1
        )
        if AudioObjectHasProperty(deviceID, &scalarAddress) {
            var volume: Float32 = 0
            var size = UInt32(MemoryLayout<Float32>.size)
            let status = AudioObjectGetPropertyData(deviceID, &scalarAddress, 0, nil, &size, &volume)
            if status == noErr, volume.isFinite {
                return min(max(volume, 0), 1)
            }
        }
        return nil
    }

    func isMuted() -> Bool {
        guard let deviceID = defaultOutputDeviceID() else { return false }
        var muteAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &muteAddress) else {
            return (currentVolume() ?? 1.0) <= 0.001
        }
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &muteAddress, 0, nil, &size, &muted)
        return status == noErr && muted != 0
    }

    @discardableResult
    func setMuted(_ muted: Bool) -> Bool {
        guard let deviceID = defaultOutputDeviceID() else { return false }
        var muteAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var settable = DarwinBoolean(false)
        if AudioObjectHasProperty(deviceID, &muteAddress),
           AudioObjectIsPropertySettable(deviceID, &muteAddress, &settable) == noErr,
           settable.boolValue {
            var val: UInt32 = muted ? 1 : 0
            let size = UInt32(MemoryLayout<UInt32>.size)
            return AudioObjectSetPropertyData(deviceID, &muteAddress, 0, nil, size, &val) == noErr
        }
        return false
    }

    @discardableResult
    func setVolume(_ target: Float) -> Float {
        let clamped = target.isFinite ? min(max(target, 0), 1) : 0
        guard let deviceID = defaultOutputDeviceID() else { return clamped }

        var virtualAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var settable = DarwinBoolean(false)
        if AudioObjectHasProperty(deviceID, &virtualAddress),
           AudioObjectIsPropertySettable(deviceID, &virtualAddress, &settable) == noErr,
           settable.boolValue {
            var val = Float32(clamped)
            let size = UInt32(MemoryLayout<Float32>.size)
            let status = AudioObjectSetPropertyData(deviceID, &virtualAddress, 0, nil, size, &val)
            if status == noErr {
                if clamped > 0.005 && isMuted() {
                    _ = setMuted(false)
                }
                return currentVolume() ?? clamped
            }
        }

        // Fallback to channels 1 & 2.
        for channel: UInt32 in [1, 2] {
            var chAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: channel
            )
            var chSettable = DarwinBoolean(false)
            if AudioObjectHasProperty(deviceID, &chAddr),
               AudioObjectIsPropertySettable(deviceID, &chAddr, &chSettable) == noErr,
               chSettable.boolValue {
                var val = Float32(clamped)
                _ = AudioObjectSetPropertyData(deviceID, &chAddr, 0, nil, UInt32(MemoryLayout<Float32>.size), &val)
            }
        }
        if clamped > 0.005 && isMuted() {
            _ = setMuted(false)
        }
        return currentVolume() ?? clamped
    }

    func adjustVolume(by delta: Float) -> AudioStatusSnapshot {
        guard let current = currentVolume() else {
            // Hardware outputs without software gain (e.g. HDMI/DP) fall back to HID volume key steps.
            hidStepAccumulator += delta
            let stepSize: Float = 1.0 / 16.0
            while hidStepAccumulator >= stepSize {
                MediaKeyDispatcher.postMediaKey(.soundUp)
                hidStepAccumulator -= stepSize
            }
            while hidStepAccumulator <= -stepSize {
                MediaKeyDispatcher.postMediaKey(.soundDown)
                hidStepAccumulator += stepSize
            }
            return AudioStatusSnapshot(
                deviceName: outputDeviceName(),
                volume: 0,
                isMuted: isMuted(),
                isControllable: false
            )
        }
        hidStepAccumulator = 0
        let next = min(max(current + delta, 0), 1)
        let applied = setVolume(next)
        if applied <= 0.002 {
            _ = setMuted(true)
        }
        return AudioStatusSnapshot(
            deviceName: outputDeviceName(),
            volume: applied,
            isMuted: isMuted() || applied <= 0.002,
            isControllable: true
        )
    }

    func toggleMute() -> AudioStatusSnapshot {
        let currentlyMuted = isMuted()
        let nextMuted = !currentlyMuted
        let changed = setMuted(nextMuted)
        if !changed {
            // Device doesn't support explicit mute -> toggle via HID mute key.
            MediaKeyDispatcher.postMediaKey(.mute)
        }
        let vol = currentVolume() ?? (nextMuted ? 0 : 0.5)
        return AudioStatusSnapshot(
            deviceName: outputDeviceName(),
            volume: vol,
            isMuted: changed ? nextMuted : isMuted(),
            isControllable: true
        )
    }

    func snapshot() -> AudioStatusSnapshot {
        let vol = currentVolume()
        return AudioStatusSnapshot(
            deviceName: outputDeviceName(),
            volume: vol ?? 0,
            isMuted: isMuted(),
            isControllable: vol != nil
        )
    }
}
