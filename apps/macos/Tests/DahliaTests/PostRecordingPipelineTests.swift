import DahliaCapture
import DahliaFoundation
import DahliaRecordingWorkflow
import DahliaStorage
import Foundation
import GRDB
@testable import Dahlia
@testable import DahliaDomain
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    struct PostRecordingPipelineTests {
        @Test
        func completedTranscriptionResumesSummaryWithoutAView() async throws {
            let fixture = try BatchAudioTestFixture(name: "HeadlessRecovery", endedAt: .now, batchCompletedAt: .now)
            defer { fixture.removeFiles() }
            let processing = Self.processing(stage: .transcribing)
            try await fixture.database.dbQueue.write { db in
                try processing.save(sessionID: fixture.session.id, in: db)
            }
            let recovered = RecoveryProbe()
            let pipeline = PostRecordingPipeline(persistence: PostRecordingRecoveryStore(database: fixture.database.dbQueue))
            try await pipeline.recoverOnLaunch(onUnreadable: { _ in Issue.record("Unexpected invalid processing") }) {
                await recovered.append($0)
            }
            let snapshot = try #require(await recovered.snapshot().first)
            #expect(snapshot.processing.id == processing.id)
            #expect(snapshot.action == .summary)
            #expect(snapshot.sessionIDs == [fixture.session.id])
            #expect(snapshot.completedSessionIDs == [fixture.session.id])
            #expect(snapshot.workspaceURL == fixture.workspaceURL)
        }

        @Test
        func injectedSummaryTriggerReceivesCapturedSettingsWithoutAView() async throws {
            let fixture = try BatchAudioTestFixture(name: "HeadlessSummary", endedAt: .now, batchCompletedAt: .now)
            defer { fixture.removeFiles() }
            let processing = Self.processing(stage: .saving)
            try await fixture.database.dbQueue.write { db in
                try processing.save(sessionID: fixture.session.id, in: db)
            }
            let trigger = SummaryTriggerProbe()
            let pipeline = PostRecordingPipeline(persistence: PostRecordingRecoveryStore(database: fixture.database.dbQueue), summaryTrigger: trigger)
            try await pipeline.recoverOnLaunch(onUnreadable: { _ in Issue.record("Unexpected invalid processing") }) { _ in }
            let requests = await trigger.requests
            let request = try #require(requests.first)
            #expect(requests.count == 1)
            #expect(request.jobID == processing.id)
            #expect(request.sessionID == fixture.session.id)
            #expect(request.meetingID == fixture.meeting.id)
            #expect(request.workspaceURL == fixture.workspaceURL)
            #expect(request.options == processing.options)
            #expect(request.generationSettings == processing.generationSettings)
        }

        @Test(arguments: [false, true])
        func headlessAutomaticProcessingConfirmsCapturedLanguageAndContinuesToSummary(onLaunch: Bool) async throws {
            let fixture = try BatchAudioTestFixture(name: "HeadlessConfirmation", endedAt: .now)
            defer { fixture.removeFiles() }
            try await fixture.recordMicrophoneAudio()
            var captured = Self.processing(stage: .recorded)
            captured.automaticLanguageDetection = true
            captured.automaticLanguageCandidates = .init(scope: .selected, languageIdentifiers: ["en"], localeIdentifiers: ["en_US"])
            let processing = captured
            try await fixture.database.dbQueue.write { db in try processing.save(sessionID: fixture.session.id, in: db) }
            let trigger = SummaryTriggerProbe()
            let queue = TranscriptionQueueProbe(database: fixture.database.dbQueue)
            let pipeline = PostRecordingPipeline(
                persistence: PostRecordingRecoveryStore(database: fixture.database.dbQueue), batchCoordinator: queue, summaryTrigger: trigger,
                confirmationContext: {
                    BatchTranscriptionPreferencesContext(
                        supportedLocales: [Locale(identifier: "en_US"), Locale(identifier: "fr_FR")],
                        fallbackCandidates: .init(scope: .selected, languageIdentifiers: ["fr"], localeIdentifiers: ["fr_FR"])
                    )
                }
            )
            if onLaunch {
                try await pipeline.recoverOnLaunch(onUnreadable: { _ in Issue.record("Unexpected invalid processing") })
            } else {
                try await pipeline.resumeAfterRecording(
                    sessionID: fixture.session.id,
                    onUnreadable: { _ in Issue.record("Unexpected invalid processing") }
                )
            }
            let confirmed = try #require(try await fixture.database.dbQueue.read { db in
                try RecordingSessionRecord.fetchOne(db, key: fixture.session.id)
            })
            #expect(confirmed.batchLanguageDetectionMode == .automatic)
            let candidates = try #require(confirmed.batchAutomaticLanguageCandidatesJSON)
            #expect(try BatchLanguageDetectionCandidateSnapshot.decode(candidates).identifierSet == ["en"])
            #expect(await queue.enqueued == [fixture.session.id])
            #expect(await trigger.requests.isEmpty)
            try await fixture.database.dbQueue.write { db in
                try db.execute(sql: "UPDATE recording_sessions SET batchCompletedAt = ? WHERE id = ?", arguments: [Date.now, fixture.session.id])
            }
            try await pipeline.handleBatchUpdate(.init(meetingId: fixture.meeting.id, state: .completed(sessionId: fixture.session.id)))
            let requests = await trigger.requests
            #expect(requests.count == 1)
            #expect(requests.first?.generationSettings == processing.generationSettings)
        }

        @Test
        func missingTranscriptionQueueDoesNotDelegateAutomaticConfirmationToTheUI() async throws {
            let fixture = try BatchAudioTestFixture(name: "MissingAutomaticQueue", endedAt: .now)
            defer { fixture.removeFiles() }
            let processing = Self.processing(stage: .recorded)
            try await fixture.database.dbQueue.write { db in try processing.save(sessionID: fixture.session.id, in: db) }
            let pipeline = PostRecordingPipeline(persistence: PostRecordingRecoveryStore(database: fixture.database.dbQueue))
            await #expect(throws: CocoaError.self) {
                try await pipeline.resumeAfterRecording(sessionID: fixture.session.id, onUnreadable: { _ in }) { _ in
                    Issue.record("UI projection must not own automatic confirmation")
                }
            }
            #expect(try await fixture.database.dbQueue.read { db in
                try RecordingProcessing.load(sessionID: fixture.session.id, in: db)?.stage
            } == .recorded)
        }

        @Test
        func normalConfirmationContinuesToSummaryWithoutAView() async throws {
            let fixture = try BatchAudioTestFixture(name: "HeadlessNormalConfirmation", endedAt: .now)
            defer { fixture.removeFiles() }
            try await fixture.recordMicrophoneAudio()
            let processing = Self.processing(stage: .transcribing)
            let trigger = SummaryTriggerProbe()
            let queue = TranscriptionQueueProbe(database: fixture.database.dbQueue)
            let pipeline = PostRecordingPipeline(
                persistence: PostRecordingRecoveryStore(database: fixture.database.dbQueue),
                batchCoordinator: queue,
                summaryTrigger: trigger
            )
            try await pipeline.confirmTranscription(
                sessionID: fixture.session.id, processing: processing, expectedProcessingJobID: nil,
                languageSelection: .manual(localeIdentifier: "ja_JP"), automaticLanguageCandidates: nil
            )
            await #expect(throws: CancellationError.self) {
                try await pipeline.confirmTranscription(
                    sessionID: fixture.session.id, processing: processing, expectedProcessingJobID: processing.id,
                    languageSelection: .manual(localeIdentifier: "ja_JP"), automaticLanguageCandidates: nil
                )
            }
            #expect(await queue.enqueued == [fixture.session.id])
            try await fixture.database.dbQueue.write { db in
                try db.execute(sql: "UPDATE recording_sessions SET batchCompletedAt = ? WHERE id = ?", arguments: [Date.now, fixture.session.id])
            }
            try await pipeline.handleBatchUpdate(.init(meetingId: fixture.meeting.id, state: .completed(sessionId: fixture.session.id)))
            let requests = await trigger.requests
            #expect(requests.count == 1)
            #expect(requests.first?.jobID == processing.id)
        }

        @Test
        func normalConfirmationRejectsAReplacedJobWithoutEnqueueing() async throws {
            let fixture = try BatchAudioTestFixture(name: "StaleNormalConfirmation", endedAt: .now)
            defer { fixture.removeFiles() }
            try await fixture.recordMicrophoneAudio()
            let previous = Self.processing(stage: .recorded)
            let replacement = Self.processing(stage: .recorded)
            try await fixture.database.dbQueue.write { db in try replacement.save(sessionID: fixture.session.id, in: db) }
            let queue = TranscriptionQueueProbe(database: fixture.database.dbQueue)
            let pipeline = PostRecordingPipeline(persistence: PostRecordingRecoveryStore(database: fixture.database.dbQueue), batchCoordinator: queue)
            await #expect(throws: CancellationError.self) {
                try await pipeline.confirmTranscription(
                    sessionID: fixture.session.id, processing: previous, expectedProcessingJobID: previous.id,
                    languageSelection: .manual(localeIdentifier: "ja_JP"), automaticLanguageCandidates: nil
                )
            }
            #expect(await queue.enqueued.isEmpty)
            #expect(try await fixture.database.dbQueue.read { db in
                try RecordingProcessing.load(sessionID: fixture.session.id, in: db)?.id
            } == replacement.id)
        }

        @Test
        func cancellationAfterConfirmationCommitPreventsEnqueueing() async throws {
            let fixture = try BatchAudioTestFixture(name: "CancelledConfirmedContinuation", endedAt: .now)
            defer { fixture.removeFiles() }
            try await fixture.recordMicrophoneAudio()
            let processing = Self.processing(stage: .recorded)
            let queue = TranscriptionQueueProbe(database: fixture.database.dbQueue)
            let pipeline = PostRecordingPipeline(persistence: PostRecordingRecoveryStore(database: fixture.database.dbQueue), batchCoordinator: queue)
            await #expect(throws: CancellationError.self) {
                try await pipeline.confirmTranscription(
                    sessionID: fixture.session.id, processing: processing, expectedProcessingJobID: nil,
                    languageSelection: .manual(localeIdentifier: "ja_JP"), automaticLanguageCandidates: nil
                ) { recovery in
                    _ = try await pipeline.cancel(sessionID: recovery.session.id, expectedJobID: recovery.processing.id)
                }
            }
            #expect(await queue.enqueued.isEmpty)
            #expect(try await fixture.database.dbQueue.read { db in
                try RecordingProcessing.load(sessionID: fixture.session.id, in: db)?.stage
            } == .cancelled)
        }

        @Test
        func cancellationWhileReadingConfirmationSettingsCannotBeOverwritten() async throws {
            let fixture = try BatchAudioTestFixture(name: "CancelledConfirmation", endedAt: .now)
            defer { fixture.removeFiles() }
            try await fixture.recordMicrophoneAudio()
            let processing = Self.processing(stage: .recorded)
            try await fixture.database.dbQueue.write { db in try processing.save(sessionID: fixture.session.id, in: db) }
            let queue = TranscriptionQueueProbe(database: fixture.database.dbQueue)
            let pipeline = PostRecordingPipeline(
                persistence: PostRecordingRecoveryStore(database: fixture.database.dbQueue), batchCoordinator: queue,
                confirmationContext: {
                    try await fixture.database.dbQueue.write { db in
                        var cancelled = processing
                        cancelled.stage = .cancelled
                        try cancelled.save(sessionID: fixture.session.id, in: db)
                    }
                    return BatchTranscriptionPreferencesContext(
                        supportedLocales: [], fallbackCandidates: .init(scope: .all, languageIdentifiers: [])
                    )
                }
            )
            await #expect(throws: CancellationError.self) {
                try await pipeline.recoverOnLaunch(onUnreadable: { _ in })
            }
            #expect(await queue.enqueued.isEmpty)
            #expect(try await fixture.database.dbQueue.read { db in
                try RecordingProcessing.load(sessionID: fixture.session.id, in: db)?.stage
            } == .cancelled)
        }

        @Test
        func headlessRecoveryWaitsForEveryDurableTranscriptionAndStartsSummaryOnce() async throws {
            let fixture = try BatchAudioTestFixture(name: "HeadlessTranscription", endedAt: .now)
            defer { fixture.removeFiles() }
            let second = RecordingSessionRecord(
                id: .v7(), meetingId: fixture.meeting.id, startedAt: fixture.now.addingTimeInterval(60),
                endedAt: fixture.now.addingTimeInterval(120), duration: 60, offsetSeconds: 60,
                createdAt: fixture.now, updatedAt: fixture.now, transcriptionMode: .batch
            )
            var captured = Self.processing(stage: .transcribing)
            captured.sessionIDs = [fixture.session.id, second.id]
            let processing = captured
            try await fixture.database.dbQueue.write { db in
                try second.insert(db)
                try processing.save(sessionID: fixture.session.id, in: db)
            }
            let queue = TranscriptionQueueProbe()
            let trigger = SummaryTriggerProbe()
            let pipeline = PostRecordingPipeline(
                persistence: PostRecordingRecoveryStore(database: fixture.database.dbQueue),
                batchCoordinator: queue,
                summaryTrigger: trigger
            )
            try await pipeline.recoverOnLaunch(onUnreadable: { _ in Issue.record("Unexpected invalid processing") })
            #expect(await queue.enqueued == processing.sessionIDs)
            try await pipeline.recoverOnLaunch(onUnreadable: { _ in })
            #expect(await queue.enqueued == processing.sessionIDs)
            try await fixture.database.dbQueue.write { db in
                try db.execute(sql: "UPDATE recording_sessions SET batchCompletedAt = ? WHERE id = ?", arguments: [Date.now, fixture.session.id])
            }
            try await pipeline.transcriptionCompleted(sessionID: fixture.session.id)
            #expect(await trigger.requests.isEmpty)
            try await fixture.database.dbQueue.write { db in
                try db.execute(sql: "UPDATE recording_sessions SET batchCompletedAt = ? WHERE id = ?", arguments: [Date.now, second.id])
            }
            async let first: Void = pipeline.transcriptionCompleted(sessionID: second.id)
            async let duplicate: Void = pipeline.transcriptionCompleted(sessionID: second.id)
            _ = try await (first, duplicate)
            let requests = await trigger.requests
            #expect(requests.count == 1)
            #expect(requests.first?.jobID == processing.id)
            #expect(requests.first?.generationSettings == processing.generationSettings)
        }

        @Test
        func headlessTranscriptionFailureIsDurableAndNeverStartsSummary() async throws {
            let fixture = try BatchAudioTestFixture(name: "HeadlessFailure", endedAt: .now)
            defer { fixture.removeFiles() }
            let processing = Self.processing(stage: .transcribing)
            try await fixture.database.dbQueue.write { db in try processing.save(sessionID: fixture.session.id, in: db) }
            let trigger = SummaryTriggerProbe()
            let pipeline = PostRecordingPipeline(
                persistence: PostRecordingRecoveryStore(database: fixture.database.dbQueue), batchCoordinator: TranscriptionQueueProbe(),
                summaryTrigger: trigger
            )
            try await pipeline.recoverOnLaunch(onUnreadable: { _ in })
            let failure = BatchTranscriptionUpdate(
                meetingId: fixture.meeting.id,
                state: .failed(sessionId: fixture.session.id, message: "Saved failure")
            )
            try await pipeline.handleBatchUpdate(failure)
            try await pipeline.handleBatchUpdate(failure)
            let saved = try #require(try await fixture.database.dbQueue.read { db in
                try RecordingProcessing.load(sessionID: fixture.session.id, in: db)
            })
            #expect(saved.stage == .failed)
            #expect(saved.failedStage == .transcribing)
            #expect(saved.error == "Saved failure")
            #expect(await trigger.requests.isEmpty)
        }

        @Test
        func cancellationDuringRecoveryProjectionDoesNotStartSummary() async throws {
            let fixture = try BatchAudioTestFixture(name: "CancelledRecovery", endedAt: .now, batchCompletedAt: .now)
            defer { fixture.removeFiles() }
            let processing = Self.processing(stage: .transcribing)
            try await fixture.database.dbQueue.write { db in try processing.save(sessionID: fixture.session.id, in: db) }
            let trigger = SummaryTriggerProbe()
            let pipeline = PostRecordingPipeline(persistence: PostRecordingRecoveryStore(database: fixture.database.dbQueue), summaryTrigger: trigger)
            try await pipeline.recoverOnLaunch(onUnreadable: { _ in }) { recovery in
                _ = try await pipeline.cancel(sessionID: recovery.session.id, expectedJobID: recovery.processing.id)
            }
            #expect(await trigger.requests.isEmpty)
        }

        @Test
        func retryAtomicallyReplacesIdentityAndRejectsOldNotificationActions() async throws {
            let fixture = try BatchAudioTestFixture(name: "HeadlessRetry", endedAt: .now)
            defer { fixture.removeFiles() }
            var processing = Self.processing(stage: .failed)
            processing.failureDismissed = true
            let original = processing
            try await fixture.database.dbQueue.write { db in try original.save(sessionID: fixture.session.id, in: db) }
            let pipeline = PostRecordingPipeline(persistence: PostRecordingRecoveryStore(database: fixture.database.dbQueue))
            let settings = SummaryGenerationSettings(
                modelID: "retry-model", reasoningEffort: "high", detailLevelInstruction: "detail", languageDisplayName: "Japanese"
            )
            try await pipeline.retry(sessionID: fixture.session.id, expectedJobID: original.id, generationSettings: settings)
            await #expect(throws: CancellationError.self) {
                try await pipeline.dismissFailure(sessionID: fixture.session.id, expectedJobID: original.id)
            }
            await #expect(throws: CancellationError.self) {
                try await pipeline.retry(sessionID: fixture.session.id, expectedJobID: original.id, generationSettings: settings)
            }
            let replacement = try #require(try await fixture.database.dbQueue.read { db in
                try RecordingProcessing.load(sessionID: fixture.session.id, in: db)
            })
            #expect(replacement.id != original.id)
            #expect(replacement.stage == .transcribing)
            #expect(replacement.failureDismissed == nil)
            #expect(replacement.generationSettings == settings)
        }

        @Test
        func manualAndDismissedProcessingAreNotResumedAutomatically() async throws {
            let fixture = try BatchAudioTestFixture(name: "DeferredRecovery", endedAt: .now)
            defer { fixture.removeFiles() }
            let pipeline = PostRecordingPipeline(persistence: PostRecordingRecoveryStore(database: fixture.database.dbQueue))
            for (automatic, stage, dismissed) in [(false, RecordingProcessing.Stage.recorded, false), (true, .failed, true)] {
                var processing = Self.processing(stage: stage, automatic: automatic)
                processing.failureDismissed = dismissed
                let saved = processing
                try await fixture.database.dbQueue.write { db in try saved.save(sessionID: fixture.session.id, in: db) }
                try await pipeline.recoverOnLaunch(onUnreadable: { _ in }) { _ in
                    Issue.record("A deferred operation must remain deferred")
                }
            }
        }

        @Test
        func unreadableProcessingIsReportedAndPreserved() async throws {
            let fixture = try BatchAudioTestFixture(name: "UnreadableRecovery", endedAt: .now)
            defer { fixture.removeFiles() }
            try await fixture.database.dbQueue.write { db in
                try db.execute(sql: "UPDATE recording_sessions SET processingJSON = ? WHERE id = ?", arguments: ["invalid", fixture.session.id])
            }
            let probe = RecoveryProbe()
            let pipeline = PostRecordingPipeline(persistence: PostRecordingRecoveryStore(database: fixture.database.dbQueue))
            try await pipeline.recoverOnLaunch(onUnreadable: { await probe.reportUnreadable($0) }) { _ in
                Issue.record("Invalid processing must not run")
            }
            #expect(await probe.unreadable == [fixture.meeting.id])
            #expect(try await fixture.database.dbQueue.read { db in
                try RecordingSessionRecord.fetchOne(db, key: fixture.session.id)?.processingJSON
            } == "invalid")
        }

        @Test
        func cancellationChecksIdentityBeforeChangingPersistedWork() async throws {
            let fixture = try BatchAudioTestFixture(name: "HeadlessCancel", endedAt: .now)
            defer { fixture.removeFiles() }
            let processing = Self.processing(stage: .transcribing)
            try await fixture.database.dbQueue.write { db in try processing.save(sessionID: fixture.session.id, in: db) }
            let pipeline = PostRecordingPipeline(persistence: PostRecordingRecoveryStore(database: fixture.database.dbQueue))
            await #expect(throws: CancellationError.self) {
                _ = try await pipeline.cancel(sessionID: fixture.session.id, expectedJobID: .v7())
            }
            #expect(try await fixture.database.dbQueue.read { db in
                try RecordingProcessing.load(sessionID: fixture.session.id, in: db)?.stage
            } == .transcribing)
            #expect(try await pipeline.cancel(sessionID: fixture.session.id, expectedJobID: processing.id) == false)
            let saved = try #require(try await fixture.database.dbQueue.read { db in
                try RecordingSessionRecord.fetchOne(db, key: fixture.session.id)
            })
            #expect(saved.batchLastError == L10n.processingCancelled)
            #expect(saved.batchDiscardedAt == nil)
            #expect(try await fixture.database.dbQueue.read { db in
                try RecordingProcessing.load(sessionID: fixture.session.id, in: db)?.stage
            } == .cancelled)
        }

        @Test
        func staleAttemptCannotChangeAReplacementAndCancellationIsTerminal() async throws {
            let fixture = try BatchAudioTestFixture(name: "StaleRecovery", endedAt: .now)
            defer { fixture.removeFiles() }
            let processing = Self.processing(stage: .generating)
            try await fixture.database.dbQueue.write { db in try processing.save(sessionID: fixture.session.id, in: db) }
            let pipeline = PostRecordingPipeline(persistence: PostRecordingRecoveryStore(database: fixture.database.dbQueue))
            await #expect(throws: CancellationError.self) {
                try await pipeline.update(sessionID: fixture.session.id, expectedJobID: .v7(), stage: .succeeded)
            }
            try await pipeline.update(sessionID: fixture.session.id, expectedJobID: processing.id, stage: .cancelled)
            try await pipeline.update(sessionID: fixture.session.id, expectedJobID: processing.id, stage: .succeeded)
            let saved = try await fixture.database.dbQueue.read { db in
                try RecordingProcessing.load(sessionID: fixture.session.id, in: db)
            }
            #expect(saved?.id == processing.id)
            #expect(saved?.stage == .cancelled)
        }

        private static func processing(stage: RecordingProcessing.Stage, automatic: Bool = true) -> RecordingProcessing {
            RecordingProcessing(
                id: .v7(), automatic: automatic, liveDraft: false, localeIdentifier: "ja_JP", method: .transcript,
                options: .manual,
                generationSettings: .init(
                    modelID: "saved-model", reasoningEffort: "low",
                    detailLevelInstruction: SummaryDetailLevel.max.instruction, languageDisplayName: "English"
                ),
                stage: stage
            )
        }
    }

    private actor TranscriptionQueueProbe: PostRecordingTranscriptionQueue {
        private(set) var enqueued: [UUID] = []
        private let database: (any DatabaseWriter)?
        init(database: (any DatabaseWriter)? = nil) { self.database = database }
        func enqueue(sessionId: UUID) { enqueued.append(sessionId) }
        func cancel(sessionId _: UUID) {}
        func confirmAndEnqueue(
            sessionId: UUID,
            processing: RecordingProcessing?,
            expectedProcessingJobID: UUID?,
            languageSelection: BatchTranscriptionLanguageSelection,
            automaticLanguageCandidates: BatchLanguageDetectionCandidateSnapshot?,
            onConfirmed: @Sendable (BatchTranscriptionConfirmationService.Result) async throws -> Void
        ) async throws {
            guard let database else { throw CocoaError(.featureUnsupported) }
            let result = try await BatchTranscriptionConfirmationService.confirm(
                sessionId: sessionId, processing: processing, expectedProcessingJobID: expectedProcessingJobID,
                languageSelection: languageSelection, automaticLanguageCandidates: automaticLanguageCandidates, dbQueue: database
            )
            try await onConfirmed(result)
            enqueued += result.sessionIds
        }
    }

    private actor SummaryTriggerProbe: PostRecordingSummaryTrigger {
        private(set) var requests: [PostRecordingSummaryRequest] = []
        func triggerSummary(_ request: PostRecordingSummaryRequest) { requests.append(request) }
    }

    private actor RecoveryProbe {
        private var recoveries: [PostRecordingPipeline.Recovery] = []
        private(set) var unreadable: [UUID] = []
        func append(_ recovery: PostRecordingPipeline.Recovery) { recoveries.append(recovery) }
        func reportUnreadable(_ meetingID: UUID) { unreadable.append(meetingID) }
        func snapshot() -> [PostRecordingPipeline.Recovery] { recoveries }
    }
#endif
