import CoreAudio
import Foundation

struct Microphone: Encodable {
    let id: String
    let name: String
    let isDefault: Bool
    let builtInVolume: InputVolume?
}

struct InputVolume: Encodable {
    let value: Float?
    let adjustable: Bool

    private static var address: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioObjectPropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    static func read(_ device: AudioDeviceID) -> InputVolume {
        var address = Self.address
        var volume: Float = 0
        var size = UInt32(MemoryLayout.size(ofValue: volume))
        guard AudioObjectHasProperty(device, &address),
              AudioObjectGetPropertyData(device, &address, 0, nil, &size, &volume) == noErr,
              (0 ... 1).contains(volume) else { return InputVolume(value: nil, adjustable: false) }
        var writable = DarwinBoolean(false)
        let adjustable = AudioObjectIsPropertySettable(device, &address, &writable) == noErr && writable.boolValue
        return InputVolume(value: volume, adjustable: adjustable)
    }

    static func write(_ change: InputVolumeChange) throws {
        #if DAHLIA_AUDIO_FIXTURE
        throw NativeError("合成入力の音量は変更できません。")
        #else
        let device = try microphoneDevice(uid: change.id)
        guard let microphone = microphone(device, defaultID: try? AudioHardwareSystem.shared.defaultInputDevice?.id),
              change.matches(microphone) else { throw NativeError("マイクまたは入力音量が変わりました。") }
        var address = Self.address
        var volume = change.value
        guard AudioObjectSetPropertyData(device.id, &address, 0, nil, UInt32(MemoryLayout.size(ofValue: volume)), &volume) == noErr
        else { throw NativeError("入力音量を変更できませんでした。") }
        #endif
    }
}

struct InputVolumeChange: Decodable {
    let id: String
    let useDefault: Bool
    let expected: Float
    let value: Float

    func matches(_ device: Microphone) -> Bool {
        !id.isEmpty && device.id == id && (!useDefault || device.isDefault) &&
            device.builtInVolume?.adjustable == true && device.builtInVolume?.value == expected &&
            (0 ... 1).contains(expected) && (0 ... 1).contains(value)
    }
}

private func microphone(_ device: AudioHardwareDevice, defaultID: AudioDeviceID?) -> Microphone? {
    guard hasInput(device), let uid = try? device.uid, let name = try? device.name else { return nil }
    let builtIn = (try? device.transportType) == kAudioDeviceTransportTypeBuiltIn
    return Microphone(id: uid, name: name, isDefault: device.id == defaultID, builtInVolume: builtIn ? .read(device.id) : nil)
}

func microphones() throws -> [Microphone] {
    let defaultID = try? AudioHardwareSystem.shared.defaultInputDevice?.id
    return try AudioHardwareSystem.shared.devices.compactMap { microphone($0, defaultID: defaultID) }
}
