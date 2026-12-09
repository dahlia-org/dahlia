import DahliaCapture
import DahliaDomain
import DahliaFoundation
import Foundation
import os
import Speech

extension BatchTranscriptionCoordinator {
    func transcribe(job: Job) async throws -> TranscriptionResult {
        guard let recordingAudioStore else {
            throw RecordingAudioStoreError.storageUnavailable
        }
        let useArchive = try await persistence.needsArchive(sessionId: job.session.id)
        if useArchive {
            let progress = BatchTranscriptionProgress(isDownloadingArchive: true, completedFileCount: 0, totalFileCount: 0)
            runningProgress = progress
            await onStateChange(.init(meetingId: job.session.meetingId, state: .running(sessionId: job.session.id, progress: progress)))
            return try await recordingArchiveService.withArchivedSegments(sessionId: job.session.id) { verified in
                try await self.transcribe(verifiedSegments: verified, job: job)
            }
        }
        return try await recordingAudioStore.withVerifiedTranscribableSegments(sessionId: job.session.id) { verified in
            try await self.transcribe(
                verifiedSegments: verified,
                job: job
            )
        }
    }

    func transcribe(
        verifiedSegments: [RecordingAudioStore.VerifiedSegment],
        job: Job
    ) async throws -> TranscriptionResult {
        let supportedLocales: [Locale] = if job.session.batchLanguageDetectionMode == .automatic {
            await supportedLocalesProvider()
        } else {
            []
        }
        let automaticLanguageCandidates: BatchLanguageDetectionCandidateSnapshot? = if job.session
            .batchLanguageDetectionMode == .automatic {
            try automaticLanguageCandidates(for: job.session)
        } else {
            nil
        }
        let totalFileCount = verifiedSegments.count
        await notifyProgress(
            meetingId: job.meeting.id,
            sessionId: job.session.id,
            completedFileCount: 0,
            totalFileCount: totalFileCount
        )
        let fallbackCollector = BatchLanguageFallbackCollector()
        let workItems = try await prepareTranscriptionWorkItems(
            verifiedSegments: verifiedSegments,
            job: job,
            supportedLocales: supportedLocales,
            automaticLanguageCandidates: automaticLanguageCandidates,
            fallbackCollector: fallbackCollector
        )
        let recognitionState = Self.signposter.beginInterval("Recognize audio runs")
        let workResults: [TranscriptionWorkResult]
        do {
            workResults = try await transcribeConcurrently(
                workItems: workItems,
                meetingId: job.meeting.id,
                sessionId: job.session.id,
                totalFileCount: totalFileCount
            )
            .sorted { $0.index < $1.index }
            Self.signposter.endInterval("Recognize audio runs", recognitionState)
        } catch {
            Self.signposter.endInterval("Recognize audio runs", recognitionState)
            await reportLanguageFallbacks(
                fallbackCollector.snapshot(),
                candidates: automaticLanguageCandidates
            )
            throw error
        }
        await reportLanguageFallbacks(
            fallbackCollector.snapshot(),
            candidates: automaticLanguageCandidates
        )
        return TranscriptionResult(
            segments: sortedTranscriptSegments(workResults.flatMap(\.segments)),
            locales: Array(Set(workResults.map(\.localeIdentifier))).sorted()
        )
    }

    private func prepareTranscriptionWorkItems(
        verifiedSegments: [RecordingAudioStore.VerifiedSegment],
        job: Job,
        supportedLocales: [Locale],
        automaticLanguageCandidates: BatchLanguageDetectionCandidateSnapshot?,
        fallbackCollector: BatchLanguageFallbackCollector
    ) async throws -> [TranscriptionWorkItem] {
        let candidateLocales = automaticLanguageCandidates.map {
            BatchLanguageDetectionCandidateResolver.candidates(snapshot: $0, supportedLocales: supportedLocales).locales
        }
        do {
            return try await transcriptionWorkItems(
                verifiedSegments: verifiedSegments,
                job: job,
                automaticConfiguration: AutomaticTranscriptionConfiguration(
                    supportedLocales: supportedLocales,
                    candidateLocales: candidateLocales,
                    allowedLanguageIdentifiers: automaticLanguageCandidates?.identifierSet,
                    languageDetector: languageDetector,
                    onLanguageFallback: { fallback in
                        await fallbackCollector.record(fallback)
                    }
                )
            )
        } catch {
            await reportLanguageFallbacks(
                fallbackCollector.snapshot(),
                candidates: automaticLanguageCandidates
            )
            throw error
        }
    }

    func automaticLanguageCandidates(
        for session: RecordingSessionRecord
    ) throws -> BatchLanguageDetectionCandidateSnapshot {
        guard let encoded = session.batchAutomaticLanguageCandidatesJSON,
              let candidates = try? BatchLanguageDetectionCandidateSnapshot.decode(encoded),
              !candidates.languageIdentifiers.isEmpty else {
            throw BatchSpeechTranscriberError.noAutomaticLanguageCandidates
        }
        return candidates
    }

    func transcribe(
        workItem: TranscriptionWorkItem,
        onFileConsumed: @escaping @Sendable (Int) async -> Void
    ) async throws -> TranscriptionWorkResult {
        let result: BatchSpeechTranscriptionResult
        switch workItem.request {
        case let .run(run):
            result = try await BatchTranscriptionRunService.transcribe(
                run,
                speechRecognizer: speechRecognizer,
                onFileConsumed: onFileConsumed
            )
        case let .noAudio(localeIdentifier):
            result = BatchSpeechTranscriptionResult(
                segments: [],
                localeIdentifier: localeIdentifier,
                languageFallback: nil
            )
            for fileIndex in workItem.fileIndices {
                await onFileConsumed(fileIndex)
            }
        }
        return TranscriptionWorkResult(
            index: workItem.index,
            segments: result.segments,
            localeIdentifier: result.localeIdentifier
        )
    }

}
