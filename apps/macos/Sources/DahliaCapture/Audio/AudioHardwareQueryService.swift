import CoreAudio
import DahliaFoundation

package struct MicrophoneInputVolumeState: Equatable, Sendable {
    package let value: Float
    package let isSettable: Bool
    package init(value: Float, isSettable: Bool) {
        self.value = value
        self.isSettable = isSettable
    }

}

package struct MicrophoneDeviceSnapshot {
    package let devices: [MicrophoneDevice]
    package let defaultDeviceID: AudioDeviceID?
    package init(devices: [MicrophoneDevice], defaultDeviceID: AudioDeviceID? = nil) {
        self.devices = devices
        self.defaultDeviceID = defaultDeviceID
    }

}

/// CoreAudio HAL の同期問い合わせを MainActor から隔離し、同時問い合わせを直列化する。
///
/// HAL はデバイス変更時などに XPC 応答や内部 mutex を長時間待つことがあるため、
/// UI や録音制御を担当する MainActor から直接呼び出さない。
package actor AudioHardwareQueryService {

    private let availableInputDevicesProvider: @Sendable () -> [MicrophoneDevice]
    private let defaultInputDeviceIDProvider: @Sendable () -> AudioDeviceID?
    private let inputVolumeStateProvider: @Sendable (AudioDeviceID) -> MicrophoneInputVolumeState?
    private let inputVolumeSetter: @Sendable (Float, AudioDeviceID) -> Bool

    package init(
        availableInputDevicesProvider: @escaping @Sendable () -> [MicrophoneDevice] = AudioCaptureManager.availableInputDevices,
        defaultInputDeviceIDProvider: @escaping @Sendable () -> AudioDeviceID? = AudioCaptureManager.defaultInputDeviceID,
        inputVolumeStateProvider: @escaping @Sendable (AudioDeviceID) -> MicrophoneInputVolumeState? = AudioCaptureManager.inputVolumeState,
        inputVolumeSetter: @escaping @Sendable (Float, AudioDeviceID) -> Bool = AudioCaptureManager.setInputVolume
    ) {
        self.availableInputDevicesProvider = availableInputDevicesProvider
        self.defaultInputDeviceIDProvider = defaultInputDeviceIDProvider
        self.inputVolumeStateProvider = inputVolumeStateProvider
        self.inputVolumeSetter = inputVolumeSetter
    }

    package func microphoneSnapshot() -> MicrophoneDeviceSnapshot {
        guard !Task.isCancelled else {
            return MicrophoneDeviceSnapshot(devices: [], defaultDeviceID: nil)
        }
        return MicrophoneDeviceSnapshot(
            devices: availableInputDevicesProvider(),
            defaultDeviceID: defaultInputDeviceIDProvider()
        )
    }

    package func defaultInputDeviceID() -> AudioDeviceID? {
        guard !Task.isCancelled else { return nil }
        return defaultInputDeviceIDProvider()
    }

    package func inputVolumeState(for deviceID: AudioDeviceID) -> MicrophoneInputVolumeState? {
        guard !Task.isCancelled else { return nil }
        return inputVolumeStateProvider(deviceID)
    }

    package func setInputVolume(_ volume: Float, for deviceID: AudioDeviceID) -> Bool {
        guard !Task.isCancelled else { return false }
        return inputVolumeSetter(volume, deviceID)
    }
}
