import CoreAudio
import DahliaFoundation

package enum MicrophoneEchoCancellationDecision {
    package static func resolveActiveDeviceID(
        selectedDeviceID: AudioDeviceID?,
        defaultDeviceID: @autoclosure () -> AudioDeviceID?
    ) -> AudioDeviceID? {
        selectedDeviceID ?? defaultDeviceID()
    }

    package static func isEnabled(
        activeDeviceID: AudioDeviceID?,
        forcesEchoCancellationForExternalMicrophone: Bool,
        isBuiltInDevice: (AudioDeviceID) -> Bool = AudioCaptureManager.isBuiltInInputDevice
    ) -> Bool {
        guard let activeDeviceID else {
            return forcesEchoCancellationForExternalMicrophone
        }
        return isBuiltInDevice(activeDeviceID) || forcesEchoCancellationForExternalMicrophone
    }
}
