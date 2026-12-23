import DahliaCapture
import DahliaDomain
import DahliaFoundation
import Foundation
import os
import Speech

private struct BatchRecordingFailure: LocalizedError {
    package let message: String

    package var errorDescription: String? { message }

    package init(message: String) {
        self.message = message
    }
}

private struct BatchLanguageFallbacksObserved: LocalizedError {
    package let count: Int

    package var errorDescription: String? { "Batch language detection used fallback for \(count) CAF files" }

    package init(count: Int) {
        self.count = count
    }
}

actor BatchLanguageFallbackCollector {
    private var fallbacks: [BatchLanguageFallback] = []

    package func record(_ fallback: BatchLanguageFallback) {
        fallbacks.append(fallback)
    }

    package func snapshot() -> [BatchLanguageFallback] {
        fallbacks
    }
}

/// 未完了のバッチセッションを直列実行し、成功結果だけをDBへ反映する。
package actor BatchTranscriptionCoordinator {
    package typealias StateHandler = @Sendable (BatchTranscriptionUpdate) async -> Void
    package typealias LanguageFallbackReporter = @Sendable (
        [BatchLanguageFallback],
        BatchLanguageDetectionCandidateSnapshot
    ) async -> Void

    static let signposter = OSSignposter(subsystem: "com.dahlia", category: "BatchTranscription")

    package typealias Job = BatchTranscriptionPersistenceStore.Job

    private let reportError: @Sendable (any Error, [String: String]) -> Void
    let persistence: BatchTranscriptionPersistenceStore
    let recordingArchiveService: RecordingArchiveService
    let recordingAudioStore: RecordingAudioStore?
    let languageDetector: any BatchLanguageDetecting
    let speechRecognizer: any BatchSpeechRecognizing
    let supportedLocalesProvider: @Sendable () async -> [Locale]
    package let languageFallbackReporter: LanguageFallbackReporter
    package let onStateChange: StateHandler
    private var pendingSessionIds: [UUID] = []
    private var runningSessionId: UUID?
    var runningProgress: BatchTranscriptionProgress?
    private var processorTask: Task<Void, Never>?
    var pendingProgressUpdate: BatchTranscriptionUpdate?
    var progressNotificationTask: Task<Void, Never>?
    private var audioRetentionPeriod: BatchAudioRetentionPeriod
    private var audioRetentionTask: Task<Void, Never>?
    private let startupDate = Date.now
    private var isShuttingDown = false
    private var shutdownInterruptionSessionIds: Set<UUID> = []
    private var activeConfirmationCount = 0
    private var confirmationDrainWaiters: [CheckedContinuation<Void, Never>] = []

    package init(
        persistence: BatchTranscriptionPersistenceStore,
        reportError: @escaping @Sendable (any Error, [String: String]) -> Void = { _, _ in },
        managedRootURL: URL = BatchAudioStorage.managedRootURL,
        languageDetector: any BatchLanguageDetecting = WhisperKitBatchLanguageDetector(
            modelDownloadBaseURL: DahliaApplicationSupport.currentDirectoryURL
                .appending(path: "Models", directoryHint: .isDirectory)
                .appending(path: "WhisperKit", directoryHint: .isDirectory)
        ),
        speechRecognizer: any BatchSpeechRecognizing = AppleBatchSpeechRecognizer(),
        audioRetentionPeriod: BatchAudioRetentionPeriod = .defaultValue,
        supportedLocalesProvider: @escaping @Sendable () async -> [Locale] = {
            await SpeechSupportedLocales.load()
        },
        languageFallbackReporter: LanguageFallbackReporter? = nil,
        onStateChange: @escaping StateHandler
    ) {
        self.reportError = reportError
        self.persistence = persistence
        recordingArchiveService = RecordingArchiveService(metadata: persistence.audioMetadata, root: managedRootURL)
        recordingAudioStore = try? RecordingAudioStore(
            metadata: persistence.audioMetadata,
            managedRootURL: managedRootURL
        )
        self.languageDetector = SerializedBatchLanguageDetector(detector: languageDetector)
        self.speechRecognizer = AdaptiveBatchSpeechRecognizer(recognizer: speechRecognizer)
        self.audioRetentionPeriod = audioRetentionPeriod
        self.supportedLocalesProvider = supportedLocalesProvider
        self.languageFallbackReporter = languageFallbackReporter ?? { fallbacks, candidates in
            reportError(
                BatchLanguageFallbacksObserved(count: fallbacks.count), Self.languageFallbackReportContext(fallbacks, candidates: candidates)
            )
        }
        self.onStateChange = onStateChange
    }

    package func recoverAndEnqueue() async throws {
        let cutoff = startupDate
        try await persistence.recoverInterruptedTranscripts(cutoff: cutoff)
        _ = await recordingAudioStore?.reconcileStartup()
        await purgeExpiredAudio()
        restartAudioRetentionTask()
        try await markPreviouslyQueuedSessionsInterrupted()
    }

    package func enqueue(sessionId: UUID) async {
        guard !isShuttingDown else {
            shutdownInterruptionSessionIds.insert(sessionId)
            return
        }
        guard runningSessionId != sessionId, !pendingSessionIds.contains(sessionId) else { return }
        do {
            guard try await claimForQueue(sessionId: sessionId) else { return }
        } catch {
            reportError(error, ["source": "batchTranscriptionQueue"])
            return
        }
        guard !isShuttingDown else {
            shutdownInterruptionSessionIds.insert(sessionId)
            return
        }
        pendingSessionIds.append(sessionId)
        guard processorTask == nil else { return }
        processorTask = Task { [weak self] in
            await self?.processQueue()
        }
    }

    package func cancel(sessionId: UUID) async {
        pendingSessionIds.removeAll { $0 == sessionId }
        guard runningSessionId == sessionId else { return }
        let task = processorTask
        task?.cancel()
        await task?.value
        if processorTask == nil, !pendingSessionIds.isEmpty {
            processorTask = Task { [weak self] in await self?.processQueue() }
        }
    }

    package func runningState(sessionId: UUID) -> BatchTranscriptionState? {
        guard runningSessionId == sessionId else { return nil }
        return .running(sessionId: sessionId, progress: runningProgress)
    }

    package func recordRecordingFailure(sessionId: UUID, message: String) async {
        await persistFailureIfPossible(
            sessionId: sessionId,
            message: message,
            kind: .recordingStorage
        )
        reportError(
            BatchRecordingFailure(message: message),
            ["source": "batchRecording"]
        )
    }

    private func processQueue() async {
        repeat {
            while !pendingSessionIds.isEmpty, !Task.isCancelled {
                let sessionId = pendingSessionIds.removeFirst()
                runningSessionId = sessionId
                runningProgress = nil
                do {
                    try await markAttemptStarted(sessionId: sessionId)
                    let meetingId = try meetingId(for: sessionId)
                    await notify(meetingId: meetingId, state: .running(sessionId: sessionId))
                    try await process(sessionId: sessionId)
                    await notify(meetingId: meetingId, state: .completed(sessionId: sessionId))
                } catch is CancellationError {
                    // Shutdown and explicit discard persist their own terminal state.
                } catch {
                    await recordFailure(sessionId: sessionId, error: error)
                }
                runningSessionId = nil
                runningProgress = nil
            }
            await languageDetector.unload()
            await speechRecognizer.unload()
            if Task.isCancelled { break }
        } while !pendingSessionIds.isEmpty
        processorTask = nil
    }

    package func shutdown() async throws {
        isShuttingDown = true
        await waitForConfirmationDrain()
        shutdownInterruptionSessionIds.formUnion(pendingSessionIds)
        if let runningSessionId {
            shutdownInterruptionSessionIds.insert(runningSessionId)
        }
        pendingSessionIds.removeAll()
        let task = processorTask
        task?.cancel()
        await task?.value
        let retentionTask = audioRetentionTask
        retentionTask?.cancel()
        await retentionTask?.value
        audioRetentionTask = nil

        var firstError: (any Error)?
        for sessionId in Array(shutdownInterruptionSessionIds) {
            do {
                try await persistInterrupted(sessionId: sessionId)
                shutdownInterruptionSessionIds.remove(sessionId)
            } catch {
                firstError = firstError ?? error
            }
        }
        if let firstError {
            isShuttingDown = false
            restartAudioRetentionTask()
            throw firstError
        }
    }

    #if DEBUG
        package func isWaitingForConfirmationDrainForTesting() -> Bool {
            isShuttingDown && activeConfirmationCount > 0
        }
    #endif

    private func markPreviouslyQueuedSessionsInterrupted() async throws {
        let sessionIds = try await persistence.interruptQueuedSessions()
        for sessionId in sessionIds {
            guard let context = try? failureNotificationContext(for: sessionId) else { continue }
            await notify(
                meetingId: context.meetingId,
                state: .interrupted(sessionId: sessionId, isRetranscription: context.isRetranscription)
            )
        }
    }

    private func persistInterrupted(sessionId: UUID) async throws {
        try await persistFailure(
            sessionId: sessionId,
            message: L10n.batchTranscriptionInterrupted,
            kind: .transcriptionInterrupted
        )
    }

    private func waitForConfirmationDrain() async {
        guard activeConfirmationCount > 0 else { return }
        await withCheckedContinuation { continuation in
            confirmationDrainWaiters.append(continuation)
        }
    }

    private func beginConfirmation() throws {
        guard !isShuttingDown else { throw CancellationError() }
        activeConfirmationCount += 1
    }

    private func finishConfirmation() {
        activeConfirmationCount -= 1
        guard activeConfirmationCount == 0 else { return }
        let waiters = confirmationDrainWaiters
        confirmationDrainWaiters.removeAll()
        for waiter in waiters {
            waiter.resume()
        }
    }

    private func process(sessionId: UUID) async throws {
        let state = Self.signposter.beginInterval("Batch transcription")
        defer { Self.signposter.endInterval("Batch transcription", state) }
        let job = try fetchJob(sessionId: sessionId)
        try await persistence.ensureTranscript(meetingId: job.meeting.id)
        let input = try await persistence.transcriptionInput(job: job)
        let jobs = try input.sessions.map { try fetchJob(sessionId: $0.id) }
        var records: [TranscriptContent] = []
        var runs: [TranscriptMetadata.Run] = []
        for item in jobs {
            try Task.checkCancellation()
            let startedAt = Date.now
            let result = try await transcribe(job: item)
            records
                .append(contentsOf: result.segments.map { TranscriptContent(from: $0, meetingId: job.meeting.id, defaultSessionId: item.session.id) })
            let locale = item.session.batchSelectedLocaleIdentifier
            runs.append(.init(
                startedAt: startedAt,
                completedAt: .now,
                language: .init(
                    mode: item.session.batchLanguageDetectionMode == .automatic ? "auto" : "fixed",
                    locales: locale.map { [$0] } ?? []
                ),
                recognitionLocales: result.locales,
                recordingSessionId: item.session.id
            ))
        }
        try Task.checkCancellation()
        try persistence.complete(
            sessionId: job.session.id, meetingId: job.meeting.id, records: records, completedAt: .now,
            replacingMeeting: input.replacingMeeting, expectedTranscriptId: input.id, expectedSessions: input.sessions, runs: runs
        )
        for session in input.sessions where session.id != job.session.id {
            await notify(meetingId: job.meeting.id, state: .completed(sessionId: session.id))
        }
        await performPostProcessing(for: job)
    }

    private func performPostProcessing(for job: Job) async {
        do {
            try await persistence.withTranscriptContent(meetingId: job.meeting.id) {
                try await self.exportTranscript(for: job)
            }
        } catch {
            reportError(error, ["source": "batchTranscriptExport"])
        }
        await purgeExpiredAudio()
    }

    private func markAttemptStarted(sessionId: UUID) async throws {
        let attemptDate = Date.now
        try await persistence.markAttemptStarted(sessionId: sessionId, attemptDate: attemptDate)
    }

    private func claimForQueue(sessionId: UUID) async throws -> Bool {
        let now = Date.now
        return try await persistence.claimForQueue(sessionId: sessionId, now: now)
    }

    struct TranscriptionResult: Sendable {
        package let segments: [TranscriptSegment]
        package let locales: [String]

        package init(segments: [TranscriptSegment], locales: [String]) {
            self.segments = segments
            self.locales = locales
        }
    }

    private func fetchJob(sessionId: UUID) throws -> Job {
        try persistence.job(sessionId: sessionId)
    }

    private func exportTranscript(for job: Job) throws {
        guard let workspaceURL = job.workspace.url else { return }
        let detail = try persistence.exportContext(meetingId: job.meeting.id)
        _ = try TranscriptExportService.exportTranscript(
            workspaceURL: workspaceURL,
            meetingId: job.meeting.id,
            projectName: job.projectName,
            createdAt: job.meeting.effectiveRecordingStartedAt,
            segments: detail.0.map(TranscriptSegment.init(from:)),
            recordingSessions: detail.1.map(RecordingSessionTimeline.init)
        )
    }

    func meetingId(for sessionId: UUID) throws -> UUID {
        try persistence.meetingId(sessionId: sessionId)
    }

    private func recordFailure(sessionId: UUID, error: Error) async {
        let message = error.localizedDescription
        let kind: BatchFailureKind = if case .analysisStalled = error as? BatchSpeechTranscriberError {
            .transcriptionStalled
        } else {
            switch error as? RecordingAudioStoreError {
            case .ambiguousFiles, .integrityMismatch, .invalidPath, .invalidState, .missingFile:
                .recordingAudioPermanent
            default:
                .transcription
            }
        }
        let failedIds = await (try? persistence.failedSessionIDs(sessionId: sessionId)) ?? [sessionId]
        for id in failedIds {
            await persistFailureIfPossible(sessionId: id, message: message, kind: kind)
        }
        var context = [
            "source": "batchTranscription",
            "failureKind": kind.rawValue,
        ]
        if let transcriptionError = error as? BatchSpeechTranscriberError {
            context["errorCode"] = transcriptionError.diagnosticCode
            if case let .unsupportedDetectedLanguage(languageIdentifier) = transcriptionError {
                context["detectedLanguage"] = languageIdentifier
            }
        }
        reportError(error, context)
    }

    private func persistFailure(sessionId: UUID, message: String, kind: BatchFailureKind? = nil) async throws {
        let didPersist = try await persistence.persistFailure(sessionId: sessionId, message: message, kind: kind)
        if didPersist, let result = try? failureNotificationContext(for: sessionId) {
            let state: BatchTranscriptionState = if kind == .transcriptionInterrupted {
                .interrupted(sessionId: sessionId, isRetranscription: result.isRetranscription)
            } else if result.isRetranscription {
                .retranscriptionFailed(sessionId: sessionId, message: message)
            } else {
                .failed(sessionId: sessionId, message: message)
            }
            await notify(meetingId: result.meetingId, state: state)
        }
    }

    private func persistFailureIfPossible(
        sessionId: UUID,
        message: String,
        kind: BatchFailureKind? = nil
    ) async {
        do {
            try await persistFailure(sessionId: sessionId, message: message, kind: kind)
        } catch {
            reportError(
                error,
                ["source": "batchTranscriptionFailurePersistence"]
            )
        }
    }

}

package extension BatchTranscriptionCoordinator {
    func updateAudioRetentionPeriod(_ period: BatchAudioRetentionPeriod, now: Date = .now) async {
        audioRetentionPeriod = period
        restartAudioRetentionTask()
        await purgeExpiredAudio(now: now)
    }

    func refreshExpiredAudio(now: Date = .now) async {
        await purgeExpiredAudio(now: now)
    }

    private func restartAudioRetentionTask() {
        audioRetentionTask?.cancel()
        audioRetentionTask = nil
        guard !isShuttingDown else { return }
        audioRetentionTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(60 * 60))
                } catch {
                    return
                }
                guard let self else { return }
                await self.purgeExpiredAudio()
            }
        }
    }

    private func purgeExpiredAudio(now: Date = .now) async {
        guard let recordingAudioStore,
              let retentionInterval = audioRetentionPeriod.retentionInterval else { return }
        let cutoff = now.addingTimeInterval(-retentionInterval)
        let sessionIds = await (try? persistence.expiredAudioSessionIDs(cutoff: cutoff)) ?? []
        for sessionId in sessionIds {
            do {
                try await recordingAudioStore.requestRetentionPurge(sessionId: sessionId, cutoff: cutoff)
            } catch {
                reportError(error, ["source": "batchAudioRetention"])
            }
        }
    }

    func confirmAndEnqueue(
        sessionId: UUID,
        processing: RecordingProcessing? = nil,
        expectedProcessingJobID: UUID? = nil,
        languageSelection: BatchTranscriptionLanguageSelection,
        automaticLanguageCandidates: BatchLanguageDetectionCandidateSnapshot?,
        onConfirmed: @Sendable (BatchTranscriptionConfirmationService.Result) async throws -> Void
    ) async throws {
        try beginConfirmation()
        defer { finishConfirmation() }
        let result = try await persistence.confirm(
            sessionId: sessionId,
            processing: processing,
            expectedProcessingJobID: expectedProcessingJobID,
            languageSelection: languageSelection,
            automaticLanguageCandidates: automaticLanguageCandidates
        )
        try await onConfirmed(result)
        for confirmedSessionId in result.sessionIds {
            await notify(meetingId: result.meetingId, state: .queued(sessionId: confirmedSessionId))
            await enqueue(sessionId: confirmedSessionId)
        }
    }

    func confirmRetranscriptionAndEnqueue(
        sessionIds: [UUID],
        processing: RecordingProcessing? = nil,
        processingSessionID: UUID? = nil,
        languageSelection: BatchTranscriptionLanguageSelection,
        automaticLanguageCandidates: BatchLanguageDetectionCandidateSnapshot?,
        onConfirmed: @Sendable (BatchTranscriptionConfirmationService.Result) async -> Void
    ) async throws {
        try beginConfirmation()
        defer { finishConfirmation() }
        let result = try await persistence.confirmRetranscription(
            sessionIds: sessionIds,
            processing: processing,
            processingSessionID: processingSessionID,
            languageSelection: languageSelection,
            automaticLanguageCandidates: automaticLanguageCandidates
        )
        await onConfirmed(result)
        for sessionId in result.sessionIds {
            await notify(meetingId: result.meetingId, state: .queued(sessionId: sessionId))
        }
        // A retranscription publishes the whole meeting once, after every recording succeeds.
        if let sessionId = result.sessionIds.first { await enqueue(sessionId: sessionId) }
    }

    private func failureNotificationContext(for sessionId: UUID) throws -> (meetingId: UUID, isRetranscription: Bool) {
        try persistence.failureNotificationContext(sessionId: sessionId)
    }
}

func sortedTranscriptSegments(_ segments: [TranscriptSegment]) -> [TranscriptSegment] {
    segments.sorted { lhs, rhs in
        if lhs.startTime == rhs.startTime {
            return (lhs.audioSource ?? "") < (rhs.audioSource ?? "")
        }
        return lhs.startTime < rhs.startTime
    }
}

actor BatchTranscriptionFileProgressTracker {
    private struct Portion: Hashable {
        package let workItemIndex: Int
        package let fileIndex: Int

        package init(workItemIndex: Int, fileIndex: Int) {
            self.workItemIndex = workItemIndex
            self.fileIndex = fileIndex
        }
    }

    private var remainingWorkItemCountByFile: [Int: Int] = [:]
    private var consumedPortions: Set<Portion> = []
    var completedFileCount = 0

    package init(workItems: [BatchTranscriptionCoordinator.TranscriptionWorkItem]) {
        for workItem in workItems {
            for fileIndex in workItem.fileIndices {
                remainingWorkItemCountByFile[fileIndex, default: 0] += 1
            }
        }
    }

    package func consume(workItemIndex: Int, fileIndex: Int) -> Int? {
        let portion = Portion(workItemIndex: workItemIndex, fileIndex: fileIndex)
        guard consumedPortions.insert(portion).inserted,
              let remainingCount = remainingWorkItemCountByFile[fileIndex] else {
            return nil
        }
        if remainingCount == 1 {
            remainingWorkItemCountByFile[fileIndex] = nil
            completedFileCount += 1
            return completedFileCount
        }
        remainingWorkItemCountByFile[fileIndex] = remainingCount - 1
        return nil
    }
}
