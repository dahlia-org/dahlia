import CoreAudio
import DahliaFoundation
import Foundation

package struct MicrophoneCaptureDiagnosticSnapshot: Identifiable, Equatable {
    package let id: UUID
    package let captureID: UUID
    package let timestamp: Date
    package let context: MicrophoneCaptureContext
    package let stage: MicrophoneCaptureDiagnosticStage
    package let selectedDeviceID: AudioDeviceID?
    package let defaultDeviceID: AudioDeviceID?
    package let activeDeviceID: AudioDeviceID?
    package let activeDeviceName: String?
    package let deviceRunningBeforeCapture: Bool?
    package let inputHardwareFormat: String?
    package let inputClientFormat: String?
    package let targetFormat: String?
    package let detail: String?
    package init(
        id: UUID,
        captureID: UUID,
        timestamp: Date,
        context: MicrophoneCaptureContext,
        stage: MicrophoneCaptureDiagnosticStage,
        selectedDeviceID: AudioDeviceID? = nil,
        defaultDeviceID: AudioDeviceID? = nil,
        activeDeviceID: AudioDeviceID? = nil,
        activeDeviceName: String? = nil,
        deviceRunningBeforeCapture: Bool? = nil,
        inputHardwareFormat: String? = nil,
        inputClientFormat: String? = nil,
        targetFormat: String? = nil,
        detail: String? = nil
    ) {
        self.id = id
        self.captureID = captureID
        self.timestamp = timestamp
        self.context = context
        self.stage = stage
        self.selectedDeviceID = selectedDeviceID
        self.defaultDeviceID = defaultDeviceID
        self.activeDeviceID = activeDeviceID
        self.activeDeviceName = activeDeviceName
        self.deviceRunningBeforeCapture = deviceRunningBeforeCapture
        self.inputHardwareFormat = inputHardwareFormat
        self.inputClientFormat = inputClientFormat
        self.targetFormat = targetFormat
        self.detail = detail
    }

}
