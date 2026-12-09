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

    // MARK: - Pipeline Construction

    func handleTranscriptProjectionEvent(_ event: TranscriptionEvent) {
        guard let plan = activeTranscriptionPlan else { return }
        ApplicationDiagnostics.measure(.transcript) {
            TranscriptionEventRouter.routeTranscriptProjection(
                event,
                plan: plan,
                transcriptStore: activeTranscriptStore
            )
        }
    }

    func handleObservedTranscriptionEvent(_ event: TranscriptionEvent) {
        guard let plan = activeTranscriptionPlan else { return }
        ApplicationDiagnostics.measure(.liveSubtitle) {
            TranscriptionEventRouter.routeLiveCaption(
                event,
                plan: plan,
                liveCaptionStore: liveCaptionStore
            )
        }
        guard case let .failure(_, _, sourceLabel, message) = event else { return }

        let source = RecordingAudioSource(audioSource: sourceLabel)
        setErrorMessage(message, meetingId: recordingErrorMeetingId)
        if case .starting = recordingLifecycle {
            if plan.finalMode == .realtime {
                pendingRealtimeRecognitionFailure = (source, message)
            } else {
                addPendingStartWarning(message)
            }
        }
    }

    func addPendingStartWarning(_ message: String) {
        guard !pendingStartWarnings.contains(message) else { return }
        pendingStartWarnings.append(message)
    }

    func controllerSourceConfiguration(
        for source: RecordingAudioSource
    ) -> RecordingSessionController.SourceConfiguration {
        RecordingSessionController.SourceConfiguration(
            source: source,
            captureDeviceID: source == .microphone ? microphoneCaptureDeviceID : nil,
            forcesEchoCancellationForExternalMicrophone: source == .microphone
                && settings.forceEchoCancellationForExternalMicrophone
        )
    }

    func controllerSourceConfigurations() -> [RecordingSessionController.SourceConfiguration] {
        enabledRecordingAudioSources.map { source in
            controllerSourceConfiguration(for: source)
        }
    }

    func handleControllerRuntimeFailure(
        source: RecordingAudioSource?,
        message: String,
        isFatal: Bool,
        recordingSessionId: UUID
    ) {
        guard activeRecordingSessionId == recordingSessionId else { return }
        setErrorMessage(message, meetingId: recordingErrorMeetingId)
        if case .starting = recordingLifecycle {
            if isFatal {
                pendingRealtimeRecognitionFailure = (source, message)
            } else {
                addPendingStartWarning(message)
            }
            return
        }

        Task { @MainActor [weak self] in
            guard let self,
                  self.activeRecordingSessionId == recordingSessionId else { return }
            let snapshot = await self.recordingSessionController.snapshot()
            if let snapshot, snapshot.sessionId == recordingSessionId {
                self.applyControllerSnapshot(snapshot)
            }
            if isFatal {
                if var telemetry = self.activeRecordingTelemetryContext {
                    let sourceWasRemoved = source.map { snapshot?.enabledSources.contains($0) == false } ?? false
                    telemetry.recordingFailureStage = sourceWasRemoved ? .capture : .stop
                    if telemetry.mode == .realtime {
                        telemetry.transcriptionFailureStage = .transcription
                    }
                    self.activeRecordingTelemetryContext = telemetry
                }
                self.stopListening()
            }
        }
    }

    func handleControllerAudioLevel(
        source: RecordingAudioSource,
        level: Double,
        recordingSessionId: UUID
    ) {
        guard activeRecordingSessionId == recordingSessionId,
              recordingLifecycle == .starting(recordingSessionId) ||
              recordingLifecycle == .recording(recordingSessionId) else { return }
        recordingAudioLevelStore.update(source: source, level: level)
    }

    func setActiveControllerSources(_ sources: Set<RecordingAudioSource>) {
        activeControllerSources = sources
        recordingAudioLevelStore.retain(sources: sources)
        if sources.isEmpty {
            appliedLiveRecognitionLocaleIdentifier = nil
        }
    }

    func applyControllerSnapshot(_ snapshot: RecordingSessionController.Snapshot) {
        setActiveControllerSources(snapshot.enabledSources)
        appliedLiveRecognitionLocaleIdentifier = snapshot.liveRecognitionLocaleIdentifier
    }

    func appliedLiveRecognitionLocale() -> Locale {
        Locale(identifier: liveRecognitionLocaleIdentifier)
    }

    func handleLiveSubtitleSettingChange(isEnabled: Bool) {
        guard var plan = activeTranscriptionPlan,
              let recordingSessionId = activeRecordingSessionId else { return }
        guard plan.liveSubtitlesEnabled != isEnabled else { return }
        let previousValue = plan.liveSubtitlesEnabled
        let captionStoreWasActive = liveCaptionStore.activeSessionId == recordingSessionId

        switch recordingLifecycle {
        case let .starting(sessionId) where sessionId == recordingSessionId:
            plan.liveSubtitlesEnabled = isEnabled
            activeTranscriptionPlan = plan
            if isEnabled {
                liveCaptionStore.start(sessionId: recordingSessionId)
            }
            return
        case let .recording(sessionId) where sessionId == recordingSessionId:
            break
        default:
            return
        }

        plan.liveSubtitlesEnabled = isEnabled
        activeTranscriptionPlan = plan

        if isEnabled {
            liveCaptionStore.start(sessionId: recordingSessionId)
            if plan.persistsRealtimeTranscript {
                liveCaptionStore.seed(activeTranscriptStore.segments, sessionId: recordingSessionId)
            }
        }

        enqueueRecordingConfiguration { [weak self] _ in
            guard let self,
                  self.activeTranscriptionPlan?.liveSubtitlesEnabled == isEnabled else { return }
            do {
                let locale = self.appliedLiveRecognitionLocale()
                let snapshot = try await self.recordingSessionController.setLiveSubtitlesEnabled(
                    isEnabled,
                    translateSegment: self.translationHandler(for: locale)
                )
                self.applyControllerSnapshot(snapshot)
            } catch {
                self.setErrorMessage(error.localizedDescription, meetingId: self.recordingErrorMeetingId)
                self.restoreLiveSubtitleSetting(
                    previousValue,
                    recordingSessionId: recordingSessionId,
                    clearsNewCaptionStore: isEnabled && !captionStoreWasActive
                )
            }
        }
    }

    func restoreLiveSubtitleSetting(
        _ isEnabled: Bool,
        recordingSessionId: UUID,
        clearsNewCaptionStore: Bool
    ) {
        guard activeRecordingSessionId == recordingSessionId,
              var plan = activeTranscriptionPlan else { return }
        plan.liveSubtitlesEnabled = isEnabled
        activeTranscriptionPlan = plan
        settings.liveSubtitleOverlayEnabled = isEnabled

        if isEnabled {
            liveCaptionStore.start(sessionId: recordingSessionId)
        } else if clearsNewCaptionStore {
            liveCaptionStore.clear()
        }
    }

    func reconcileStartingPlan(
        _ initialPlan: TranscriptionSessionPlan,
        recordingSessionId: UUID
    ) async throws -> TranscriptionSessionPlan {
        var plan = initialPlan
        while recordingLifecycle == .starting(recordingSessionId) {
            let desiredSubtitles = activeTranscriptionPlan?.liveSubtitlesEnabled
                ?? settings.liveSubtitleOverlayEnabled
            guard plan.liveSubtitlesEnabled != desiredSubtitles else { return plan }

            try ensureSessionIsActive(recordingSessionId)
            guard activeTranscriptionPlan?.liveSubtitlesEnabled == desiredSubtitles else { continue }

            plan.liveSubtitlesEnabled = desiredSubtitles
            return plan
        }
        throw CancellationError()
    }

    func reconcileStartingLiveConfiguration(
        _ initialPlan: TranscriptionSessionPlan,
        recordingSessionId: UUID
    ) async throws -> TranscriptionSessionPlan {
        var appliedPlan = initialPlan
        while recordingLifecycle == .starting(recordingSessionId) {
            guard let latestPlan = activeTranscriptionPlan else { throw CancellationError() }
            if appliedPlan.liveSubtitlesEnabled != latestPlan.liveSubtitlesEnabled {
                let locale = appliedLiveRecognitionLocale()
                let snapshot = try await recordingSessionController.setLiveSubtitlesEnabled(
                    latestPlan.liveSubtitlesEnabled,
                    translateSegment: translationHandler(for: locale)
                )
                applyControllerSnapshot(snapshot)
                appliedPlan = snapshot.plan
            }

            guard activeTranscriptionPlan?.liveSubtitlesEnabled == latestPlan.liveSubtitlesEnabled else {
                continue
            }
            return latestPlan
        }
        throw CancellationError()
    }

    func translationHandler(for locale: Locale) -> SpeechTranscriberService.SegmentTranslationHandler? {
        let sourceLocaleIdentifier = locale.identifier
        let translationService = transcriptTranslationService
        return { segment in
            let configuration = await MainActor.run {
                (
                    isEnabled: self.settings.liveSubtitleTranslationEnabled,
                    targetLanguageIdentifier: self.settings.liveSubtitleTranslationTargetLanguage
                )
            }
            guard configuration.isEnabled,
                  TranscriptTranslationLanguage.shouldTranslate(
                      transcriptionLocaleIdentifier: sourceLocaleIdentifier,
                      targetLanguageIdentifier: configuration.targetLanguageIdentifier
                  )
            else {
                return nil
            }
            return await translationService.translate(
                segment.text,
                from: sourceLocaleIdentifier,
                to: configuration.targetLanguageIdentifier
            )
        }
    }

    // MARK: - Private Helpers

    func ensureSessionIsActive(_ recordingSessionId: UUID) throws {
        guard isSessionActive(recordingSessionId), !isTerminationRequested, !Task.isCancelled else {
            throw CancellationError()
        }
    }

    func isSessionActive(_ recordingSessionId: UUID) -> Bool {
        switch recordingLifecycle {
        case let .starting(sessionId), let .recording(sessionId):
            sessionId == recordingSessionId
        case .idle, .stopping:
            false
        }
    }
}
