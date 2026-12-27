import CoreAudio
import Foundation

/// Where the Mac's sound goes, as far as Bluetooth devices are concerned.
/// CoreAudio names them after their address: `AA-BB-CC-DD-EE-FF:output`.
@MainActor
enum SoundOutput {
    /// How long a device may take to offer itself for sound after connecting.
    private static let longestWait: TimeInterval = 8

    /// The name CoreAudio has for the current output.
    static var current: String? {
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = property(kAudioHardwarePropertyDefaultOutputDevice)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &device) == noErr else { return nil }
        return name(of: device)
    }

    static func belongs(_ name: String, to bluetoothAddress: String) -> Bool {
        !bluetoothAddress.isEmpty
            && name.replacingOccurrences(of: ":", with: "-").lowercased()
                .hasPrefix(bluetoothAddress.replacingOccurrences(of: ":", with: "-").lowercased() + "-")
    }

    /// Sends the sound to the device once it is there. A device without sound
    /// is no error.
    static func use(_ bluetoothAddress: String, _ completion: @escaping () -> Void) {
        attempt(bluetoothAddress, until: Date().addingTimeInterval(longestWait), completion)
    }

    private static func attempt(_ address: String, until end: Date, _ completion: @escaping () -> Void) {
        if let device = outputs.first(where: { name(of: $0).map { belongs($0, to: address) } ?? false }) {
            var device = device
            var property = property(kAudioHardwarePropertyDefaultOutputDevice)
            AudioObjectSetPropertyData(system, &property, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &device)
            return completion()
        }
        guard Date() < end else { return completion() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { attempt(address, until: end, completion) }
    }

    /// Calls `changed` on the main thread, from now on.
    static func onChange(_ changed: @escaping () -> Void) {
        var address = property(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(system, &address, .main) { _, _ in changed() }
    }

    private static let system = AudioObjectID(kAudioObjectSystemObject)

    private static func property(
        _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    /// Without those that only record, such as the microphone of a headset.
    private static var outputs: [AudioDeviceID] {
        var address = property(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        var devices = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &devices) == noErr else { return [] }
        return devices.filter {
            var streams = property(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput)
            var size: UInt32 = 0
            return AudioObjectGetPropertyDataSize($0, &streams, 0, nil, &size) == noErr && size > 0
        }
    }

    private static func name(of device: AudioDeviceID) -> String? {
        var address = property(kAudioDevicePropertyDeviceUID)
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &name) == noErr else { return nil }
        return name?.takeRetainedValue() as String?
    }
}
