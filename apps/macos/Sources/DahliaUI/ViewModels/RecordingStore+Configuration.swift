import AppKit
import CoreAudio
import CoreMedia
import DahliaAI
import DahliaCapture
import DahliaDomain
import DahliaFoundation
import DahliaRecordingWorkflow
import Observation
import Speech
import SwiftUI
import UniformTypeIdentifiers

package extension RecordingStore {
    var selectedMicrophoneID: AudioDeviceID? {
        microphoneSelection.resolvedDeviceID(defaultDeviceID: defaultInputDeviceID)
    }

    var selectedBuiltInMicrophoneID: AudioDeviceID? {
        guard let selectedMicrophoneID,
              availableMicrophones.first(where: { $0.id == selectedMicrophoneID })?.isBuiltIn == true else {
            return nil
        }
        return selectedMicrophoneID
    }

    func inputVolumeState(for deviceID: AudioDeviceID) async -> MicrophoneInputVolumeState? {
        await audioHardwareQueryService.inputVolumeState(for: deviceID)
    }

    func setInputVolume(_ volume: Float, for deviceID: AudioDeviceID) async -> Bool {
        await audioHardwareQueryService.setInputVolume(volume, for: deviceID)
    }

    var microphoneCaptureDeviceID: AudioDeviceID? {
        guard case let .device(deviceID) = microphoneSelection else { return nil }
        return deviceID
    }

    var systemDefaultMicrophoneTitle: String {
        Self.systemDefaultMicrophoneTitle(
            microphones: availableMicrophones,
            defaultDeviceID: defaultInputDeviceID
        )
    }

    static func systemDefaultMicrophoneTitle(
        microphones: [MicrophoneDevice],
        defaultDeviceID: AudioDeviceID?
    ) -> String {
        guard let defaultDeviceID,
              let deviceName = microphones.first(where: { $0.id == defaultDeviceID })?.name else {
            return L10n.sameAsSystem
        }
        return L10n.sameAsSystem(deviceName)
    }

    /// 初回の HAL 問い合わせ中は system default を楽観的に有効とみなし、起動操作を妨げない。
    var isMicEnabled: Bool {
        switch microphoneSelection {
        case .systemDefault:
            !hasResolvedDefaultInputDevice || defaultInputDeviceID != nil
        case .device:
            true
        case .none:
            false
        }
    }

    var isBatchRecording: Bool {
        isListening && activeTranscriptionMode == .batch
    }

    var liveRecognitionLocaleIdentifier: String {
        if let appliedLiveRecognitionLocaleIdentifier {
            return appliedLiveRecognitionLocaleIdentifier
        }
        return effectiveTranscriptionMode == .realtime
            ? transcriptionLocale
            : liveSubtitleLocale
    }

    func selectLiveSubtitleLocale(_ localeIdentifier: String) {
        let currentLocaleIdentifier = isListening ? liveRecognitionLocaleIdentifier : nil
        switch effectiveTranscriptionMode {
        case .realtime:
            let previousLocaleIdentifier = currentLocaleIdentifier ?? transcriptionLocale
            guard localeIdentifier != previousLocaleIdentifier else { return }
            if transcriptionLocale != localeIdentifier {
                transcriptionLocale = localeIdentifier
                updateFilteredLocales()
            }
            applyTranscriptionLocaleChange(from: previousLocaleIdentifier, to: localeIdentifier)
        case .batch:
            let previousLocaleIdentifier = currentLocaleIdentifier ?? liveSubtitleLocale
            guard localeIdentifier != previousLocaleIdentifier else { return }
            if liveSubtitleLocale != localeIdentifier {
                liveSubtitleLocale = localeIdentifier
            } else {
                applyLiveSubtitleLocaleChange(from: previousLocaleIdentifier, to: localeIdentifier)
            }
        }
    }

    var effectiveTranscriptionMode: TranscriptionMode {
        if isListening {
            activeTranscriptionMode ?? .batch
        } else {
            .batch
        }
    }

    var showsTranscriptTranslations: Bool {
        let settings = self.settings
        let sourceLocaleIdentifier = isListening
            ? liveRecognitionLocaleIdentifier
            : settings.transcriptionLocale
        return settings.liveSubtitleTranslationEnabled && TranscriptTranslationLanguage.shouldTranslate(
            transcriptionLocaleIdentifier: sourceLocaleIdentifier,
            targetLanguageIdentifier: self.settings.liveSubtitleTranslationTargetLanguage
        )
    }

    /// 少なくとも 1 つの音声ソースが有効か。
    var hasEnabledAudioSource: Bool { isMicEnabled || isSystemAudioEnabled }

    var canSwitchWorkspace: Bool {
        !isRecordingStartPending
            && recordingLifecycle == .idle
            && !isFinalizingRecording
    }

    var canChangeDisplayedMeeting: Bool {
        !isRecordingStartPending && !isFinalizingRecording
    }

    var enabledRecordingAudioSources: Set<RecordingAudioSource> {
        var sources: Set<RecordingAudioSource> = []
        if isMicEnabled {
            sources.insert(.microphone)
        }
        if isSystemAudioEnabled {
            sources.insert(.system)
        }
        return sources
    }

    func applySettings(_ current: RecordingSettingsSnapshot, previous: RecordingSettingsSnapshot?) {
        if previous?.languages != current.languages { updateFilteredLocales() }
        if transcriptionLocale != current.transcriptionLocale {
            let old = transcriptionLocale
            transcriptionLocale = current.transcriptionLocale
            updateFilteredLocales()
            applyTranscriptionLocaleChange(from: old, to: current.transcriptionLocale, persistSetting: false)
        }
        if liveSubtitleLocale != current.liveSubtitleLocale {
            let old = liveSubtitleLocale
            isSynchronizingLiveSubtitleLocale = true
            liveSubtitleLocale = current.liveSubtitleLocale
            isSynchronizingLiveSubtitleLocale = false
            applyLiveSubtitleLocaleChange(from: old, to: current.liveSubtitleLocale, persistSetting: false)
        }
        if previous?.overlayEnabled != current.overlayEnabled {
            handleLiveSubtitleSettingChange(isEnabled: current.overlayEnabled)
        }
        if previous?.retention != current.retention {
            batch.enqueueAudioRetentionOperation { coordinator in
                await coordinator.updateAudioRetentionPeriod(current.retention)
            }
        }
        if previous?.screenshots != current.screenshots { screenshotCapture.updateAutomaticScreenshotProcessingSettings() }
    }

    /// supportedLocales と設定から filteredLocales を再計算する。
    func updateFilteredLocales() {
        let settings = self.settings
        filteredLocales = supportedLocales.filter { locale in
            settings.values.isLanguageEnabled(locale.identifier)
                || locale.identifier == transcriptionLocale
                || locale.identifier == liveSubtitleLocale
        }
    }

    nonisolated static func resolvedSupportedLocaleIdentifier(
        preferredIdentifier: String,
        supportedLocales: [Locale]
    ) -> String {
        TranscriptionLocaleResolver.resolvedSupportedLocaleIdentifier(
            preferredIdentifier: preferredIdentifier,
            supportedLocales: supportedLocales
        )
    }

    func resolvedTranscriptionLocale() -> Locale {
        let resolvedIdentifier = Self.resolvedSupportedLocaleIdentifier(
            preferredIdentifier: transcriptionLocale,
            supportedLocales: supportedLocales
        )
        if transcriptionLocale != resolvedIdentifier {
            transcriptionLocale = resolvedIdentifier
            settings.transcriptionLocale = resolvedIdentifier
        }
        return Locale(identifier: resolvedIdentifier)
    }

    func resolvedLiveRecognitionLocale(mode: TranscriptionMode? = nil) -> Locale {
        if (mode ?? activeTranscriptionMode ?? .batch) == .realtime {
            return resolvedTranscriptionLocale()
        }
        let resolvedIdentifier = Self.resolvedSupportedLocaleIdentifier(
            preferredIdentifier: liveSubtitleLocale,
            supportedLocales: supportedLocales
        )
        if liveSubtitleLocale != resolvedIdentifier {
            isSynchronizingLiveSubtitleLocale = true
            liveSubtitleLocale = resolvedIdentifier
            isSynchronizingLiveSubtitleLocale = false
            settings.liveSubtitleLocale = resolvedIdentifier
        }
        return Locale(identifier: resolvedIdentifier)
    }

    func refreshAvailableMicrophones() async {
        let snapshot = await audioHardwareQueryService.microphoneSnapshot()
        guard !Task.isCancelled else { return }
        let devices = snapshot.devices

        if devices != availableMicrophones {
            availableMicrophones = devices
        }
        if defaultInputDeviceID != snapshot.defaultDeviceID {
            defaultInputDeviceID = snapshot.defaultDeviceID
        }
        hasResolvedDefaultInputDevice = true

        if case let .device(currentMicrophoneID) = microphoneSelection,
           !devices.isEmpty,
           !devices.contains(where: { $0.id == currentMicrophoneID }) {
            microphoneSelection = .systemDefault
        }
    }

    func refreshDefaultInputDevice() async {
        let deviceID = await audioHardwareQueryService.defaultInputDeviceID()
        guard !Task.isCancelled else { return }
        if defaultInputDeviceID != deviceID {
            defaultInputDeviceID = deviceID
        }
        hasResolvedDefaultInputDevice = true
    }

    static let fileDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd_HHmmss"
        return f
    }()

    // MARK: - Analyzer Preparation

    func prepareAnalyzer() {
        hasRequestedAnalyzer = true
        isPreparingAnalyzer = true
        setErrorMessage(nil, meetingId: nil)

        Task {
            do {
                guard SpeechTranscriber.isAvailable else {
                    self.isPreparingAnalyzer = false
                    self.setErrorMessage(L10n.speechRecognitionUnavailable, meetingId: nil)
                    return
                }

                // サポート言語一覧を取得
                let locales = await SpeechSupportedLocales.load()
                self.supportedLocales = locales.sortedByLocalizedName()
                self.updateFilteredLocales()

                // モデルのダウンロードと準備確認
                let locale = self.resolvedLiveRecognitionLocale()
                try await SpeechTranscriberService.ensureModelInstalled(locale: locale)
                self.analyzerReady = true
                self.isPreparingAnalyzer = false
            } catch {
                self.isPreparingAnalyzer = false
                self.setErrorMessage(L10n.speechPreparationFailed(error.localizedDescription), meetingId: nil)
                FeatureErrorReporter.capture(error, context: ["source": "prepareAnalyzer"])
            }
        }
    }

    func handleMicrophoneSelectionChange(from oldSelection: MicrophoneSelection, to newSelection: MicrophoneSelection) {
        guard oldSelection != newSelection else { return }
        if case .starting = recordingLifecycle, let startingMicrophoneSelection {
            if newSelection != startingMicrophoneSelection {
                microphoneSelection = startingMicrophoneSelection
            }
            return
        }
        applyAudioSourceSelectionChange(source: .microphone) { self.microphoneSelection = oldSelection }
    }

    func handleSystemAudioSelectionChange(from oldValue: Bool, to newValue: Bool) {
        guard oldValue != newValue else { return }
        if case .starting = recordingLifecycle, let startingSystemAudioEnabled {
            if newValue != startingSystemAudioEnabled {
                isSystemAudioEnabled = startingSystemAudioEnabled
            }
            return
        }
        applyAudioSourceSelectionChange(source: .system) { self.isSystemAudioEnabled = oldValue }
    }

    func applyTranscriptionLocaleChange(
        from oldLocale: String,
        to newLocale: String,
        persistSetting: Bool = true
    ) {
        guard newLocale != oldLocale || !analyzerReady else { return }
        if case .starting = recordingLifecycle, let startingTranscriptionLocaleIdentifier {
            if newLocale != startingTranscriptionLocaleIdentifier {
                transcriptionLocale = startingTranscriptionLocaleIdentifier
            }
            settings.transcriptionLocale = startingTranscriptionLocaleIdentifier
            return
        }
        if persistSetting, settings.transcriptionLocale != newLocale {
            settings.transcriptionLocale = newLocale
        }

        if isListening {
            enqueueRecordingConfiguration { [weak self] recordingSessionId in
                _ = await self?.rebuildPipelines(
                    reason: .transcriptionLocaleChange,
                    recordingSessionId: recordingSessionId
                )
            }
        }
    }

    func applyLiveSubtitleLocaleChange(
        from oldLocale: String,
        to newLocale: String,
        persistSetting: Bool = true
    ) {
        guard newLocale != oldLocale else { return }
        if case .starting = recordingLifecycle, let startingLiveSubtitleLocaleIdentifier {
            if newLocale != startingLiveSubtitleLocaleIdentifier {
                isSynchronizingLiveSubtitleLocale = true
                liveSubtitleLocale = startingLiveSubtitleLocaleIdentifier
                isSynchronizingLiveSubtitleLocale = false
            }
            settings.liveSubtitleLocale = startingLiveSubtitleLocaleIdentifier
            return
        }
        if persistSetting, settings.liveSubtitleLocale != newLocale {
            settings.liveSubtitleLocale = newLocale
        }
        guard (activeTranscriptionMode ?? .batch) == .batch else { return }
        if isListening {
            enqueueRecordingConfiguration { [weak self] recordingSessionId in
                _ = await self?.rebuildPipelines(
                    reason: .liveSubtitleLocaleChange,
                    recordingSessionId: recordingSessionId
                )
            }
        } else {
            analyzerReady = false
            if hasRequestedAnalyzer { prepareAnalyzer() }
        }
    }

    func applyAudioSourceSelectionChange(
        source: RecordingAudioSource,
        restoreSelection: @escaping @MainActor () -> Void
    ) {
        guard isListening else { return }

        enqueueRecordingConfiguration { [weak self] recordingSessionId in
            guard let self else { return }
            let applied = await self.rebuildPipelines(
                reason: .audioSourceChange(source),
                recordingSessionId: recordingSessionId
            )
            if !applied {
                restoreSelection()
                if self.activeControllerSources.isEmpty {
                    self.stopListening()
                }
            }
        }
    }

    enum PipelineRebuildReason {
        case transcriptionLocaleChange
        case liveSubtitleLocaleChange
        case audioSourceChange(RecordingAudioSource)
    }

    @discardableResult
    func rebuildPipelines(
        reason: PipelineRebuildReason,
        recordingSessionId: UUID
    ) async -> Bool {
        guard recordingLifecycle == .recording(recordingSessionId) else { return false }
        resetAudioLevels(for: reason)
        do {
            let snapshot: RecordingSessionController.Snapshot
            switch reason {
            case .transcriptionLocaleChange:
                let locale = resolvedTranscriptionLocale()
                snapshot = try await recordingSessionController.changeTranscriptionLocale(
                    to: locale,
                    translateSegment: translationHandler(for: locale)
                )
            case .liveSubtitleLocaleChange:
                let locale = resolvedLiveRecognitionLocale(mode: .batch)
                snapshot = try await recordingSessionController.changeLiveRecognitionLocale(
                    to: locale,
                    translateSegment: translationHandler(for: locale)
                )
            case let .audioSourceChange(source):
                let locale = appliedLiveRecognitionLocale()
                snapshot = try await recordingSessionController.setSource(
                    controllerSourceConfiguration(for: source),
                    enabled: enabledRecordingAudioSources.contains(source),
                    translateSegment: translationHandler(for: locale)
                )
            }
            guard snapshot.sessionId == recordingSessionId else { return false }
            resetAudioLevels(for: reason)
            applyControllerSnapshot(snapshot)
            setErrorMessage(nil, meetingId: recordingErrorMeetingId)
            return true
        } catch {
            guard !Task.isCancelled,
                  recordingLifecycle == .recording(recordingSessionId) else { return false }
            if let snapshot = await recordingSessionController.snapshot(),
               snapshot.sessionId == recordingSessionId {
                resetAudioLevels(for: reason)
                applyControllerSnapshot(snapshot)
            }
            setPipelineRebuildError(error, reason: reason)
            return false
        }
    }

    func enqueueRecordingConfiguration(
        _ operation: @escaping @MainActor (UUID) async -> Void
    ) {
        guard case let .recording(recordingSessionId) = recordingLifecycle else { return }

        nextRecordingConfigurationID += 1
        let operationID = nextRecordingConfigurationID
        let previousTask = recordingConfigurationTasks
            .max(by: { $0.key < $1.key })?
            .value
        let task = Task { @MainActor [weak self] in
            await previousTask?.value
            guard let self else { return }
            defer { self.recordingConfigurationTasks[operationID] = nil }
            guard !Task.isCancelled,
                  self.recordingLifecycle == .recording(recordingSessionId) else { return }
            await operation(recordingSessionId)
        }
        recordingConfigurationTasks[operationID] = task
    }

    func setPipelineRebuildError(_ error: Error, reason: PipelineRebuildReason) {
        switch reason {
        case .transcriptionLocaleChange, .liveSubtitleLocaleChange:
            setErrorMessage(L10n.languageChangeFailed(error.localizedDescription), meetingId: recordingErrorMeetingId)
        case .audioSourceChange:
            setErrorMessage(error.localizedDescription, meetingId: recordingErrorMeetingId)
        }
    }

    func resetAudioLevels(for reason: PipelineRebuildReason) {
        switch reason {
        case .transcriptionLocaleChange, .liveSubtitleLocaleChange:
            for source in activeControllerSources {
                recordingAudioLevelStore.reset(source: source)
            }
        case let .audioSourceChange(source):
            recordingAudioLevelStore.reset(source: source)
        }
    }

}
