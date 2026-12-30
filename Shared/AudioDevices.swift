import AudioToolbox
import CoreAudio
import Foundation

/// Core Audio helpers shared by the sender (Tandem Speakers) and the receiver (this Mac's output).
enum AudioDevices {
    typealias Listener = (AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)

    static func address(_ selector: AudioObjectPropertySelector,
                        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                        _ element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    static func get<T>(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, initial: T) -> T? {
        var addr = address, value = initial, size = UInt32(MemoryLayout<T>.size)
        return withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(object, &addr, 0, nil, &size, $0)
        } == noErr ? value : nil
    }

    static func isSettable(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress) -> Bool {
        var addr = address, settable: DarwinBoolean = false
        return AudioObjectHasProperty(object, &addr)
            && AudioObjectIsPropertySettable(object, &addr, &settable) == noErr && settable.boolValue
    }

    static func set<T>(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, _ value: T, ifSettable: Bool = false) {
        guard !ifSettable || isSettable(object, address) else { return }
        var addr = address, value = value
        withUnsafePointer(to: &value) {
            _ = AudioObjectSetPropertyData(object, &addr, 0, nil, UInt32(MemoryLayout<T>.size), $0)
        }
    }

    private static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var addr = address(selector), value: Unmanaged<CFString>?, size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &value) == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    static func device(uid: String) -> AudioObjectID? {
        var addr = address(kAudioHardwarePropertyTranslateUIDToDevice), id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size), cfUID = uid as CFString
        let ok = withUnsafeMutablePointer(to: &cfUID) {
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr,
                                       UInt32(MemoryLayout<CFString>.size), $0, &size, &id) == noErr
        }
        return ok && id != kAudioObjectUnknown ? id : nil
    }

    static func uid(of device: AudioObjectID) -> String? { string(device, kAudioDevicePropertyDeviceUID) }

    static var defaultOutput: AudioObjectID? {
        get {
            let id = get(AudioObjectID(kAudioObjectSystemObject), address(kAudioHardwarePropertyDefaultOutputDevice),
                         initial: AudioObjectID(kAudioObjectUnknown))
            return id.flatMap { $0 != kAudioObjectUnknown ? $0 : nil }
        }
        set {
            guard var id = newValue else { return }
            var addr = address(kAudioHardwarePropertyDefaultOutputDevice)
            let status = AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil,
                                                    UInt32(MemoryLayout<AudioObjectID>.size), &id)
            if status != noErr { log("sound: couldn't change the sound output: \(status)") }
        }
    }

    static var defaultOutputUID: String? { defaultOutput.flatMap(uid(of:)) }

    /// This Mac's own speakers (or headphone socket): the first built-in device with an output.
    static var builtInOutput: AudioObjectID? {
        var addr = address(kAudioHardwarePropertyDevices), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr else { return nil }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else { return nil }
        return ids.first { id in
            var streams = address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput), streamsSize: UInt32 = 0
            return get(id, address(kAudioDevicePropertyTransportType), initial: UInt32(0)) == kAudioDeviceTransportTypeBuiltIn
                && AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &streamsSize) == noErr && streamsSize > 0
        }
    }

    static func isRunningSomewhere(_ device: AudioObjectID) -> Bool {
        (get(device, address(kAudioDevicePropertyDeviceIsRunningSomewhere), initial: UInt32(0)) ?? 0) != 0
    }

    static func setBufferSize(_ device: AudioObjectID, frames: UInt32) {
        set(device, address(kAudioDevicePropertyBufferFrameSize), frames)
    }

    static func volume(of device: AudioObjectID, requireSettable: Bool = false) -> Float? {
        let addr = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyScopeOutput)
        guard !requireSettable || isSettable(device, addr),
              let v = get(device, addr, initial: Float32(0)), v.isFinite else { return nil }
        return min(max(v, 0), 1)
    }

    static func setVolume(_ device: AudioObjectID, _ volume: Float) {
        guard volume.isFinite else { return }
        set(device, address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyScopeOutput),
            Float32(min(max(volume, 0), 1)), ifSettable: true)
    }

    static func muted(of device: AudioObjectID, requireSettable: Bool = false) -> Bool? {
        // AppleHDA devices on Intel Macs often expose mute on elements 1 and 2 rather than main (0).
        for element: AudioObjectPropertyElement in [kAudioObjectPropertyElementMain, 1] {
            let addr = address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput, element)
            guard !requireSettable || isSettable(device, addr), let m = get(device, addr, initial: UInt32(0)) else { continue }
            return m != 0
        }
        return nil
    }

    static func setMuted(_ device: AudioObjectID, _ muted: Bool) {
        let v: UInt32 = muted ? 1 : 0
        let main = address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput)
        if isSettable(device, main) {
            set(device, main, v)
        } else {
            for ch: AudioObjectPropertyElement in [1, 2] {
                set(device, address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput, ch), v, ifSettable: true)
            }
        }
    }

    /// This Mac's active output state: prefers the active data source name on built-in audio
    /// (e.g. "Headphones" vs "Internal Speakers" on Intel Macs) and uses the device's macOS name otherwise.
    static func outputState(of device: AudioObjectID) -> SoundState {
        SoundState(output: outputName(of: device),
                   volume: volume(of: device, requireSettable: true),
                   muted: muted(of: device, requireSettable: true))
    }

    private static func outputName(of device: AudioObjectID) -> String? {
        if get(device, address(kAudioDevicePropertyTransportType), initial: UInt32(0)) == kAudioDeviceTransportTypeBuiltIn,
           var sourceID = get(device, address(kAudioDevicePropertyDataSource, kAudioObjectPropertyScopeOutput), initial: UInt32(0)) {
            var cfName: Unmanaged<CFString>?
            var addr = address(kAudioDevicePropertyDataSourceNameForIDCFString, kAudioObjectPropertyScopeOutput)
            let ok = withUnsafeMutablePointer(to: &sourceID) { idPtr in
                withUnsafeMutablePointer(to: &cfName) { namePtr in
                    var tr = AudioValueTranslation(mInputData: idPtr, mInputDataSize: UInt32(MemoryLayout<UInt32>.size),
                                                   mOutputData: namePtr, mOutputDataSize: UInt32(MemoryLayout<Unmanaged<CFString>?>.size))
                    var size = UInt32(MemoryLayout<AudioValueTranslation>.size)
                    return AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &tr) == noErr
                }
            }
            if ok, let cfName {
                let name = cfName.takeRetainedValue() as String
                if !name.isEmpty { return name }
            }
        }
        return string(device, kAudioObjectPropertyName).flatMap { $0.isEmpty ? nil : $0 }
    }

    static func listen(_ object: AudioObjectID, _ addresses: [AudioObjectPropertyAddress],
                       queue: DispatchQueue, _ changed: @escaping () -> Void) -> [Listener] {
        addresses.compactMap { addr in
            var addr = addr
            let block: AudioObjectPropertyListenerBlock = { _, _ in changed() }
            return AudioObjectAddPropertyListenerBlock(object, &addr, queue, block) == noErr ? (object, addr, block) : nil
        }
    }

    static func stopListening(_ listeners: [Listener], queue: DispatchQueue) {
        for (object, addr, block) in listeners {
            var addr = addr
            AudioObjectRemovePropertyListenerBlock(object, &addr, queue, block)
        }
    }
}
