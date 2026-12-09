import DahliaFoundation
import Foundation

/// ウィンドウの表示状態に依存せずライブ字幕オーバーレイを同期する。
@MainActor
package final class LiveSubtitleOverlayCoordinator {
    private let viewModel: RecordingStore
    private let liveSubtitleOverlayService: any LiveSubtitlePresenting

    private var recordingObservation: MainActorObservation<RecordingInputs>?
    private var storeObservation: LiveCaptionStore.OverlayObservation?
    private var settingsObservation: MainActorObservation<SettingsInputs>?
    private let settings: AppSettings
    private var pendingStoreSyncTask: Task<Void, Never>?
    private var nextStoreSyncTime: ContinuousClock.Instant?

    package init(viewModel: RecordingStore, liveSubtitleOverlayService: any LiveSubtitlePresenting) {
        self.settings = viewModel.settings
        self.viewModel = viewModel
        self.liveSubtitleOverlayService = liveSubtitleOverlayService
        bind()
        sync()
    }

    private struct SettingsInputs: Equatable {
        package let enabled: Bool
        package let count: Int
        package let sourceMode: LiveSubtitleSourceMode
        package let translationEnabled: Bool
        package let transcriptionLocale: String
        package let subtitleLocale: String
        package let targetLanguage: String

        @MainActor
        package init(_ settings: AppSettings) {
            enabled = settings.liveSubtitleOverlayEnabled
            count = settings.liveSubtitleOverlaySegmentCount
            sourceMode = settings.liveSubtitleSourceMode
            translationEnabled = settings.liveSubtitleTranslationEnabled
            transcriptionLocale = settings.transcriptionLocale
            subtitleLocale = settings.liveSubtitleLocale
            targetLanguage = settings.liveSubtitleTranslationTargetLanguage
        }
    }

    private struct RecordingInputs {
        package let isListening: Bool
        package let mode: TranscriptionMode?
        package let locale: String

        package init(isListening: Bool, mode: TranscriptionMode? = nil, locale: String) {
            self.isListening = isListening
            self.mode = mode
            self.locale = locale
        }
    }

    private func bind() {
        recordingObservation = MainActorObservation(read: { [viewModel] in
            RecordingInputs(
                isListening: viewModel.isListening,
                mode: viewModel.activeTranscriptionMode,
                locale: viewModel.liveRecognitionLocaleIdentifier
            )
        }, receive: { [weak self] _ in self?.sync() })

        storeObservation = viewModel.liveCaptionStore.observeOverlay { [weak self] change in
            self?.applyStoreChange(change)
        }

        var previousSettings: SettingsInputs?
        settingsObservation = MainActorObservation(read: { [settings] in
            SettingsInputs(settings)
        }, receive: { [weak self] current in
            guard current != previousSettings else { return }
            previousSettings = current
            self?.sync()
        })
    }

    private func applyStoreChange(_ change: LiveCaptionStore.OverlayChange) {
        // A cleared preview is usually followed by its finalized text; waiting one interval avoids a blank flash.
        if case .clearPreview = change {
            scheduleStoreSync(allowsImmediateSync: false)
        } else {
            scheduleStoreSync()
        }
    }

    private func scheduleStoreSync(allowsImmediateSync: Bool = true) {
        let clock = ContinuousClock()
        let now = clock.now
        if !allowsImmediateSync,
           nextStoreSyncTime.map({ now >= $0 }) ?? true {
            nextStoreSyncTime = now.advanced(by: .milliseconds(200))
        }
        guard let nextStoreSyncTime, now < nextStoreSyncTime else {
            pendingStoreSyncTask?.cancel()
            pendingStoreSyncTask = nil
            sync()
            self.nextStoreSyncTime = now.advanced(by: .milliseconds(200))
            return
        }
        guard pendingStoreSyncTask == nil else { return }

        pendingStoreSyncTask = Task { @MainActor [weak self] in
            try? await clock.sleep(until: nextStoreSyncTime)
            guard let self, !Task.isCancelled else { return }
            self.sync()
            self.nextStoreSyncTime = clock.now.advanced(by: .milliseconds(200))
            self.pendingStoreSyncTask = nil
        }
    }

    private func sync() {
        guard viewModel.isListening,
              settings.liveSubtitleOverlayEnabled else {
            liveSubtitleOverlayService.hide()
            return
        }

        let payload = LiveSubtitleOverlayPayload.latest(
            from: viewModel.liveCaptionStore.segments,
            configuration: payloadConfiguration,
            count: settings.liveSubtitleOverlaySegmentCount
        )

        liveSubtitleOverlayService.update(payload: payload)
    }

    private var payloadConfiguration: LiveSubtitleOverlayPayload.Configuration {
        LiveSubtitleOverlayPayload.Configuration(
            sourceMode: settings.liveSubtitleSourceMode,
            transcriptionLocaleIdentifier: viewModel.liveRecognitionLocaleIdentifier,
            translationEnabled: settings.liveSubtitleTranslationEnabled,
            targetLanguageIdentifier: settings.liveSubtitleTranslationTargetLanguage
        )
    }
}
