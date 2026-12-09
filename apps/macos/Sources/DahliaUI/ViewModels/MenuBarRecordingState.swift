import DahliaCapture
import DahliaFoundation
import Foundation
import Observation

/// メニューバーを `RecordingStore` 全体の高頻度な更新から隔離する、限定的な UI projection。
@MainActor
@Observable
package final class MenuBarRecordingState {
    @ObservationIgnored private let viewModel: RecordingStore

    package var isListening: Bool { viewModel.isListening }
    package var microphoneSelection: MicrophoneSelection { viewModel.microphoneSelection }
    package var isSystemAudioEnabled: Bool { viewModel.isSystemAudioEnabled }
    package var transcriptionLocale: String { viewModel.transcriptionLocale }
    package var liveSubtitleLocale: String { viewModel.liveSubtitleLocale }
    package var liveRecognitionLocaleIdentifier: String { viewModel.liveRecognitionLocaleIdentifier }
    package var activeTranscriptionMode: TranscriptionMode? { viewModel.activeTranscriptionMode }
    package var availableMicrophones: [MicrophoneDevice] { viewModel.availableMicrophones }
    package var filteredLocales: [Locale] { viewModel.filteredLocales }
    package var availableWindows: [ScreenshotWindowOption] { viewModel.screenshotCapture.availableWindows }
    package var screenshotCaptureSource: ScreenshotCaptureSource { viewModel.screenshotCapture.screenshotCaptureSource }
    package var systemDefaultMicrophoneTitle: String { viewModel.systemDefaultMicrophoneTitle }
    package var canBeginRecording: Bool { viewModel.canBeginRecording }

    package init(viewModel: RecordingStore) { self.viewModel = viewModel }

    package func refreshAvailableMicrophones() async {
        await viewModel.refreshAvailableMicrophones()
    }

    package func refreshAvailableWindows() {
        viewModel.screenshotCapture.refreshAvailableWindows()
    }

    package func selectMicrophone(_ selection: MicrophoneSelection) {
        let oldSelection = viewModel.microphoneSelection
        guard selection != oldSelection else { return }
        viewModel.microphoneSelection = selection
        viewModel.handleMicrophoneSelectionChange(from: oldSelection, to: selection)
    }

    package func setSystemAudioEnabled(_ isEnabled: Bool) {
        let oldValue = viewModel.isSystemAudioEnabled
        guard isEnabled != oldValue else { return }
        viewModel.isSystemAudioEnabled = isEnabled
        viewModel.handleSystemAudioSelectionChange(from: oldValue, to: isEnabled)
    }

    package func selectLiveSubtitleLocale(_ localeIdentifier: String) {
        viewModel.selectLiveSubtitleLocale(localeIdentifier)
    }

    package func selectScreenshotSource(_ source: ScreenshotCaptureSource) {
        viewModel.screenshotCapture.selectScreenshotSource(source)
    }

}
