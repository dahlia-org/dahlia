import Foundation

public extension L10n {

    // MARK: - Error Messages (Audio)

    static var systemAudioCaptureInterrupted: String { String(localized: "audio.systemCapture.interrupted", bundle: bundle) }

    static var systemAudioCaptureDenied: String { String(localized: "audio.systemCapture.denied", bundle: bundle) }

    static func systemAudioCaptureFailed(_ status: Int32) -> String {
        String(format: String(localized: "audio.systemCapture.failed", bundle: bundle), status)
    }

    static var invalidHardwareFormat: String { String(localized: "Invalid audio hardware format", bundle: bundle) }
    static var converterCreationFailed: String { String(localized: "Failed to create audio format converter", bundle: bundle) }
    static var microphoneDenied: String { String(
        localized: "Microphone access denied. Please allow it in System Settings > Privacy & Security > Microphone.",
        bundle: bundle
    ) }
    static var recordingWithoutMicrophonePermission: String { String(
        localized: "Recording without the microphone because access is denied. Allow it in System Settings > Privacy & Security > Microphone, then turn the microphone off and select it again.",
        bundle: bundle
    ) }
    static var microphoneUnavailable: String { String(localized: "The selected microphone is unavailable", bundle: bundle) }
    static var echoCancellationUnavailable: String { String(localized: "Speaker echo cancellation is unavailable", bundle: bundle) }
    static var echoCancellationBypassed: String { String(
        localized: "Speaker echo cancellation became unavailable. Recording continues with raw microphone audio.",
        bundle: bundle
    ) }
    static var audioInput: String { String(localized: "Audio Input", bundle: bundle) }
    static var adjustMicrophoneInputVolume: String {
        String(localized: "Adjust Microphone Input Volume", bundle: bundle)
    }

    static var builtInMicrophoneInputVolume: String {
        String(localized: "Built-in Microphone Input Volume", bundle: bundle)
    }

    static var builtInMicrophoneInputVolumeDescription: String { String(
        localized: "Use a higher input volume in large meeting rooms. This changes the input volume for all of macOS.",
        bundle: bundle
    ) }

    static var inputVolumeUnavailable: String {
        String(localized: "Input volume cannot be changed from Dahlia on this Mac.", bundle: bundle)
    }

    static var inputVolumeUpdateFailed: String {
        String(localized: "Could not change the input volume.", bundle: bundle)
    }

    static var openSoundSettings: String { String(localized: "Open Sound Settings", bundle: bundle) }
    static var soundSettingsOpenFailed: String {
        String(localized: "Could not open Sound settings.", bundle: bundle)
    }

    static var externalMicrophoneEchoCancellation: String { String(
        localized: "Use Echo Cancellation with External Microphones",
        bundle: bundle
    ) }
    static var externalMicrophoneEchoCancellationDescription: String { String(
        localized: "Enable this when an external microphone can pick up audio from speakers.",
        bundle: bundle
    ) }
    static var builtInMicrophoneEchoCancellationDescription: String { String(
        localized: "Echo cancellation is always enabled for the built-in microphone, regardless of this setting.",
        bundle: bundle
    ) }
    static var diagnosticAudioOutputUnavailable: String { String(localized: "Could not create temporary diagnostic audio", bundle: bundle) }
    static var noAudioSourceSelected: String { String(localized: "Select at least one audio source", bundle: bundle) }
}
