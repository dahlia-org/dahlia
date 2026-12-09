import DahliaAI
import DahliaCapture
import DahliaFoundation
import DahliaRecordingWorkflow
import DahliaStorage
import Foundation
import GRDB
import Synchronization
@testable import DahliaDomain
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    @MainActor
    struct CaptionViewModelBatchRetryTests {
        @Test
        func anOpenConfirmationCannotReplaceARetriedJob() async throws {
            let batch = try BatchAudioTestFixture(name: "stale-open-confirmation", endedAt: .now)
            defer { batch.removeFiles() }
            try await batch.recordMicrophoneAudio()
            let previous = RecordingProcessing(
                id: .v7(), automatic: false, liveDraft: false, localeIdentifier: "ja_JP", method: .transcript,
                options: .manual,
                generationSettings: .init(modelID: "saved", reasoningEffort: "low", detailLevelInstruction: "detail", languageDisplayName: "English"),
                stage: .recorded
            )
            try await batch.database.dbQueue.write { db in try previous.save(sessionID: batch.session.id, in: db) }
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: { _ in
                    Issue.record("A stale confirmation must not generate a summary")
                    throw CancellationError()
                }
            )
            let coordinator = BatchTranscriptionCoordinator(
                persistence: BatchTranscriptionPersistenceStore(database: batch.database.dbQueue), managedRootURL: batch.managedRootURL,
                speechRecognizer: TestBatchSpeechRecognizer(), supportedLocalesProvider: { testSupportedSpeechLocales }
            ) { _ in }
            viewModel.setBatchTranscriptionCoordinatorForTesting(coordinator)
            await viewModel.batch.presentManualBatchTranscription(
                sessionId: batch.session.id,
                meetingId: batch.meeting.id,
                dbQueue: batch.database.dbQueue
            )
            #expect(viewModel.batch.pendingBatchTranscriptionConfirmation?.processingJobID == previous.id)
            var replacement = previous
            replacement.prepareRetry()
            let retried = replacement
            try await batch.database.dbQueue.write { db in try retried.save(sessionID: batch.session.id, in: db) }

            viewModel.batch.confirmBatchTranscription(
                languageSelection: .manual(localeIdentifier: "ja_JP"),
                generatesSummary: true,
                summaryGenerationOptions: .manual
            )

            #expect(await waitUntil { viewModel.batch.pendingBatchTranscriptionConfirmation != nil })
            let saved = try #require(try await batch.database.dbQueue.read { db in
                try RecordingProcessing.load(sessionID: batch.session.id, in: db)
            })
            #expect(saved.id == retried.id)
            #expect(saved.stage == retried.stage)
            #expect(saved.generationSettings == retried.generationSettings)
            #expect(try await batch.database.dbQueue.read { db in
                try RecordingSessionRecord.fetchOne(db, key: batch.session.id)?.batchLastAttemptAt
            } == nil)
            try await coordinator.shutdown()
        }

        @Test
        func startupRecoveryRefreshesOffscreenUnprocessedRecordings() async throws {
            let batch = try BatchAudioTestFixture(
                name: "offscreen-startup-recovery",
                endedAt: Date(timeIntervalSince1970: 1_776_384_001),
                duration: 1
            )
            defer { batch.removeFiles() }
            try await batch.recordMicrophoneAudio()
            try await batch.database.dbQueue.write { db in
                guard var session = try RecordingSessionRecord.fetchOne(db, key: batch.session.id) else {
                    throw CocoaError(.fileNoSuchFile)
                }
                session.batchLastAttemptAt = batch.now
                try session.update(db)
                try db.execute(sql: """
                CREATE TRIGGER fail_startup_batch_recovery
                BEFORE UPDATE OF batchLastError ON recording_sessions
                BEGIN
                    SELECT RAISE(ABORT, 'forced startup recovery failure');
                END
                """)
            }
            var recoveredState: BackupPreflightItem.State?
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )

            viewModel.batch.configureBatchTranscription(
                dbQueue: batch.database.dbQueue,
                managedRootURL: batch.managedRootURL
            ) {
                recoveredState = try? await BackupService(dbQueue: batch.database.dbQueue)
                    .preflightItems(workspaceId: batch.meeting.workspaceId)
                    .first?
                    .state
            }

            #expect(await waitUntil { viewModel.batch.batchTranscriptionRecoveryAlert != nil })
            #expect(recoveredState == nil)
            try await batch.database.dbQueue.write { db in
                try db.execute(sql: "DROP TRIGGER fail_startup_batch_recovery")
            }

            viewModel.batch.retryBatchTranscriptionRecovery()

            #expect(await waitUntil { recoveredState == .interrupted })
            #expect(viewModel.batch.batchTranscriptionRecoveryAlert == nil)
        }

        @Test
        func retainedCompletedAudioOffersRetranscription() async throws {
            let batch = try BatchAudioTestFixture(
                name: "retained-completed-audio",
                endedAt: Date(timeIntervalSince1970: 1_776_384_001),
                duration: 1,
                batchCompletedAt: .now
            )
            defer { batch.removeFiles() }
            try await batch.recordMicrophoneAudio()
            let retention = BatchTranscriptionCoordinator(
                persistence: BatchTranscriptionPersistenceStore(database: batch.database.dbQueue),
                managedRootURL: batch.managedRootURL,
                audioRetentionPeriod: .oneDay
            ) { _ in }
            await retention.refreshExpiredAudio()

            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            viewModel.batch.configureBatchTranscription(
                dbQueue: batch.database.dbQueue,
                managedRootURL: batch.managedRootURL,
                recoverExistingSessions: false
            )
            viewModel.details.loadMeeting(
                batch.meeting.id,
                dbQueue: batch.database.dbQueue,
                projectURL: nil,
                projectId: nil,
                workspaceURL: batch.workspaceURL
            )
            #expect(await waitUntil { viewModel.batch.canRetranscribeBatchAudio })

            viewModel.batch.presentBatchRetranscriptionConfirmation()

            let confirmation = try #require(viewModel.batch.pendingBatchTranscriptionConfirmation)
            #expect(confirmation.isRetranscription)
            #expect(confirmation.sessionId == batch.session.id)
            guard case let .retranscription(sessionIds) = confirmation.purpose else {
                Issue.record("Expected a retranscription confirmation")
                return
            }
            #expect(sessionIds == [batch.session.id])
        }

        @Test
        func newConfirmationDefaultsToManualSelectedLanguage() {
            let summaryOptions = SummaryGenerationOptions(
                exportOptions: .manual,
                detailLevel: .eventSession
            )
            let confirmation = BatchTranscriptionConfirmation(
                sessionId: .v7(),
                meetingId: .v7(),
                suggestedLocaleIdentifier: "ja_JP",
                summaryGenerationOptions: summaryOptions
            )

            #expect(confirmation.initialLanguageSelection == .manual(localeIdentifier: "ja_JP"))
            #expect(!confirmation.allowsRecordedLanguageSelection)
            #expect(confirmation.summaryGenerationOptions == summaryOptions)

            let retry = BatchTranscriptionConfirmation(
                sessionId: confirmation.sessionId,
                meetingId: confirmation.meetingId,
                suggestedLocaleIdentifier: "ja_JP",
                initialLanguageSelection: .automatic,
                allowsRecordedLanguageSelection: true,
                summaryGenerationOptions: confirmation.summaryGenerationOptions
            )
            #expect(retry.allowsRecordedLanguageSelection)
            #expect(retry.summaryGenerationOptions.detailLevel == .eventSession)
        }

        @Test
        func failedConfirmationKeepsDisabledSummaryDetailSelection() async throws {
            let batch = try BatchAudioTestFixture(
                name: "failed-confirmation-summary-detail",
                endedAt: Date(timeIntervalSince1970: 1_776_384_001),
                duration: 1
            )
            defer { batch.removeFiles() }
            try await batch.recordMicrophoneAudio()
            try await batch.database.dbQueue.write { db in
                try db.execute(sql: """
                CREATE TRIGGER fail_batch_confirmation
                BEFORE UPDATE OF batchLastAttemptAt ON recording_sessions
                BEGIN
                    SELECT RAISE(ABORT, 'forced confirmation failure');
                END
                """)
            }
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            viewModel.batch.configureBatchTranscription(
                dbQueue: batch.database.dbQueue,
                managedRootURL: batch.managedRootURL,
                recoverExistingSessions: false
            )
            await viewModel.batch.presentManualBatchTranscription(
                sessionId: batch.session.id,
                meetingId: batch.meeting.id,
                dbQueue: batch.database.dbQueue
            )

            let selectedOptions = SummaryGenerationOptions(
                exportOptions: .manual,
                detailLevel: .eventSession
            )
            viewModel.batch.confirmBatchTranscription(
                languageSelection: .manual(localeIdentifier: "ja_JP"),
                generatesSummary: false,
                summaryGenerationOptions: selectedOptions
            )

            #expect(await waitUntil {
                guard let confirmation = viewModel.batch.pendingBatchTranscriptionConfirmation else { return false }
                return !confirmation.initiallyGeneratesSummary
                    && confirmation.summaryGenerationOptions == selectedOptions
            })
        }

        @Test
        func manualBatchTranscriptionCannotStartWhileRecording() async throws {
            let batch = try BatchAudioTestFixture(
                name: "manual-batch-during-recording",
                endedAt: Date(timeIntervalSince1970: 1_776_384_001),
                duration: 1
            )
            defer { batch.removeFiles() }
            try await batch.recordMicrophoneAudio()
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            viewModel.batch.configureBatchTranscription(
                dbQueue: batch.database.dbQueue,
                managedRootURL: batch.managedRootURL,
                recoverExistingSessions: false
            )

            viewModel.isListening = true
            await viewModel.batch.presentManualBatchTranscription(
                sessionId: batch.session.id,
                meetingId: batch.meeting.id,
                dbQueue: batch.database.dbQueue
            )
            #expect(viewModel.batch.pendingBatchTranscriptionConfirmation == nil)

            viewModel.isListening = false
            await viewModel.batch.presentManualBatchTranscription(
                sessionId: batch.session.id,
                meetingId: batch.meeting.id,
                dbQueue: batch.database.dbQueue
            )
            #expect(viewModel.batch.pendingBatchTranscriptionConfirmation != nil)

            viewModel.isListening = true
            viewModel.batch.confirmBatchTranscription(
                languageSelection: .manual(localeIdentifier: "ja_JP"),
                generatesSummary: false,
                summaryGenerationOptions: .manual
            )
            #expect(viewModel.batch.pendingBatchTranscriptionConfirmation != nil)
            let session = try await batch.database.dbQueue.read { db in
                try #require(try RecordingSessionRecord.fetchOne(db, key: batch.session.id))
            }
            #expect(session.batchLastAttemptAt == nil)
        }

        @Test
        func failedAutomaticBatchRetryPresentsLanguageSelection() async throws {
            let batch = try BatchAudioTestFixture(
                name: "failed-auto-retry-selection",
                endedAt: Date(timeIntervalSince1970: 1_776_384_001),
                duration: 1
            )
            defer { batch.removeFiles() }
            try await batch.recordMicrophoneAudio()
            try await markBatchFailed(batch)

            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            viewModel.supportedLocales = [Locale(identifier: "en_GB"), Locale(identifier: "ja_JP")]
            viewModel.batch.configureBatchTranscription(
                dbQueue: batch.database.dbQueue,
                managedRootURL: batch.managedRootURL,
                recoverExistingSessions: false
            )
            viewModel.details.loadMeeting(
                batch.meeting.id,
                dbQueue: batch.database.dbQueue,
                projectURL: nil,
                projectId: nil,
                workspaceURL: batch.workspaceURL
            )
            #expect(await waitUntil {
                if case .failed = viewModel.batch.batchTranscriptionState {
                    viewModel.batch.canRetranscribeBatchAudio
                } else {
                    false
                }
            })
            #expect(viewModel.batch.batchTranscriptionFailureMessage == L10n.batchLanguageDetectionFailed)

            viewModel.batch.presentAvailableBatchRetranscription()

            let confirmation = try #require(viewModel.batch.pendingBatchTranscriptionConfirmation)
            #expect(confirmation.sessionId == batch.session.id)
            #expect(confirmation.initialLanguageSelection == .automatic)
            #expect(confirmation.automaticLanguageCandidateSnapshot?.identifierSet == ["en", "ja"])
        }

        @Test
        func discardedFailedBatchNoLongerOffersRetranscription() async throws {
            let batch = try BatchAudioTestFixture(
                name: "discarded-failed-retry",
                endedAt: Date(timeIntervalSince1970: 1_776_384_001),
                duration: 1
            )
            defer { batch.removeFiles() }
            try await batch.recordMicrophoneAudio()
            try await markBatchFailed(batch)

            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            viewModel.details.loadMeeting(
                batch.meeting.id,
                dbQueue: batch.database.dbQueue,
                projectURL: nil,
                projectId: nil,
                workspaceURL: batch.workspaceURL
            )
            #expect(await waitUntil { viewModel.batch.canRetranscribeBatchAudio })

            viewModel.batch.discardFailedBatchTranscription()

            #expect(await waitUntil { viewModel.batch.batchTranscriptionState == nil })
            #expect(viewModel.batch.retranscribableBatchSessionIds.isEmpty)
            #expect(!viewModel.batch.canRetranscribeBatchAudio)
        }

        @Test
        func failedRetranscriptionOffersRetryAndCanKeepCurrentTranscript() async throws {
            let completedAt = Date(timeIntervalSince1970: 1_776_384_002)
            let batch = try BatchAudioTestFixture(
                name: "failed-retranscription",
                endedAt: Date(timeIntervalSince1970: 1_776_384_001),
                duration: 1,
                batchCompletedAt: completedAt
            )
            defer { batch.removeFiles() }
            try await batch.recordMicrophoneAudio()
            try await batch.database.dbQueue.write { db in
                guard var session = try RecordingSessionRecord.fetchOne(db, key: batch.session.id) else {
                    throw CocoaError(.fileNoSuchFile)
                }
                session.batchLastAttemptAt = completedAt.addingTimeInterval(1)
                session.batchLastError = "retranscription failed"
                try session.update(db)
            }

            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            viewModel.batch.configureBatchTranscription(
                dbQueue: batch.database.dbQueue,
                managedRootURL: batch.managedRootURL,
                recoverExistingSessions: false
            )
            viewModel.details.loadMeeting(
                batch.meeting.id,
                dbQueue: batch.database.dbQueue,
                projectURL: nil,
                projectId: nil,
                workspaceURL: batch.workspaceURL
            )
            #expect(await waitUntil {
                if case .retranscriptionFailed = viewModel.batch.batchTranscriptionState {
                    viewModel.batch.canRetranscribeBatchAudio
                } else {
                    false
                }
            })

            viewModel.batch.presentAvailableBatchRetranscription()
            #expect(await waitUntil { viewModel.batch.pendingBatchTranscriptionConfirmation != nil })
            let confirmation = try #require(viewModel.batch.pendingBatchTranscriptionConfirmation)
            #expect(confirmation.isRetranscription)
            viewModel.batch.pendingBatchTranscriptionConfirmation = nil

            viewModel.batch.cancelFailedBatchRetranscription()
            #expect(await waitUntil { viewModel.batch.batchTranscriptionState == nil })
            #expect(viewModel.batch.canRetranscribeBatchAudio)
        }

        @Test
        func interruptedRetranscriptionOffersResumeConfirmation() async throws {
            let completedAt = Date(timeIntervalSince1970: 1_776_384_002)
            let batch = try BatchAudioTestFixture(
                name: "interrupted-retranscription",
                endedAt: Date(timeIntervalSince1970: 1_776_384_001),
                duration: 1,
                batchCompletedAt: completedAt
            )
            defer { batch.removeFiles() }
            try await batch.recordMicrophoneAudio()
            try await batch.database.dbQueue.write { db in
                guard var session = try RecordingSessionRecord.fetchOne(db, key: batch.session.id) else {
                    throw CocoaError(.fileNoSuchFile)
                }
                session.batchLastAttemptAt = completedAt.addingTimeInterval(1)
                session.batchLastError = L10n.batchTranscriptionInterrupted
                session.batchFailureKind = .transcriptionInterrupted
                try session.update(db)
            }

            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            viewModel.batch.configureBatchTranscription(
                dbQueue: batch.database.dbQueue,
                managedRootURL: batch.managedRootURL,
                recoverExistingSessions: false
            )
            viewModel.details.loadMeeting(
                batch.meeting.id,
                dbQueue: batch.database.dbQueue,
                projectURL: nil,
                projectId: nil,
                workspaceURL: batch.workspaceURL
            )
            #expect(await waitUntil {
                viewModel.batch.batchTranscriptionState == .interrupted(
                    sessionId: batch.session.id,
                    isRetranscription: true
                ) && viewModel.batch.canRetranscribeBatchAudio
            })

            viewModel.batch.presentAvailableBatchRetranscription()

            #expect(await waitUntil { viewModel.batch.pendingBatchTranscriptionConfirmation != nil })
            let confirmation = try #require(viewModel.batch.pendingBatchTranscriptionConfirmation)
            #expect(confirmation.isRetranscription)
            #expect(confirmation.sessionId == batch.session.id)
            viewModel.batch.pendingBatchTranscriptionConfirmation = nil

            viewModel.batch.cancelFailedBatchRetranscription()

            #expect(await waitUntil { viewModel.batch.batchTranscriptionState == nil })
        }

        @Test
        func failedSessionWithNonReadyAudioDoesNotOfferRetry() async throws {
            let batch = try BatchAudioTestFixture(
                name: "failed-damaged-audio",
                endedAt: Date(timeIntervalSince1970: 1_776_384_001),
                duration: 1
            )
            defer { batch.removeFiles() }
            try await batch.recordMicrophoneAudio()
            try await markBatchFailed(batch)
            try await batch.database.dbQueue.write { db in
                guard var segment = try RecordingAudioSegmentRecord.fetchOne(db) else {
                    throw CocoaError(.fileNoSuchFile)
                }
                segment.state = .failed
                try segment.update(db)
            }

            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            viewModel.batch.configureBatchTranscription(
                dbQueue: batch.database.dbQueue,
                managedRootURL: batch.managedRootURL,
                recoverExistingSessions: false
            )
            viewModel.details.loadMeeting(
                batch.meeting.id,
                dbQueue: batch.database.dbQueue,
                projectURL: nil,
                projectId: nil,
                workspaceURL: batch.workspaceURL
            )
            #expect(await waitUntil {
                if case .failed = viewModel.batch.batchTranscriptionState { true } else { false }
            })
            #expect(!viewModel.batch.canRetranscribeBatchAudio)
        }

        @Test
        func failedMultiSessionRetranscriptionRequiresEveryPendingAudioSession() async throws {
            let completedAt = Date(timeIntervalSince1970: 1_776_384_002)
            let batch = try BatchAudioTestFixture(
                name: "failed-multi-session-retranscription",
                endedAt: Date(timeIntervalSince1970: 1_776_384_001),
                duration: 1,
                batchCompletedAt: completedAt
            )
            defer { batch.removeFiles() }
            try await batch.recordMicrophoneAudio()

            let unavailableSession = RecordingSessionRecord(
                id: .v7(),
                meetingId: batch.meeting.id,
                startedAt: batch.now.addingTimeInterval(10),
                endedAt: batch.now.addingTimeInterval(11),
                duration: 1,
                offsetSeconds: 10,
                createdAt: batch.now,
                updatedAt: batch.now,
                transcriptionMode: .batch,
                batchCompletedAt: completedAt
            )
            try await batch.database.dbQueue.write { db in
                guard var availableSession = try RecordingSessionRecord.fetchOne(db, key: batch.session.id) else {
                    throw CocoaError(.fileNoSuchFile)
                }
                availableSession.batchLastAttemptAt = completedAt.addingTimeInterval(1)
                availableSession.batchLastError = "retranscription failed"
                try availableSession.update(db)

                var unavailableSession = unavailableSession
                unavailableSession.batchLastAttemptAt = completedAt.addingTimeInterval(1)
                unavailableSession.batchLastError = "retranscription failed"
                try unavailableSession.insert(db)
            }

            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            viewModel.batch.configureBatchTranscription(
                dbQueue: batch.database.dbQueue,
                managedRootURL: batch.managedRootURL,
                recoverExistingSessions: false
            )
            viewModel.details.loadMeeting(
                batch.meeting.id,
                dbQueue: batch.database.dbQueue,
                projectURL: nil,
                projectId: nil,
                workspaceURL: batch.workspaceURL
            )
            #expect(await waitUntil {
                if case .retranscriptionFailed = viewModel.batch.batchTranscriptionState { true } else { false }
            })

            #expect(!viewModel.batch.canRetranscribeBatchAudio)
            viewModel.batch.presentAvailableBatchRetranscription()
            #expect(viewModel.batch.pendingBatchTranscriptionConfirmation == nil)
        }

        private func markBatchFailed(_ batch: BatchAudioTestFixture) async throws {
            try await batch.database.dbQueue.write { db in
                guard var session = try RecordingSessionRecord.fetchOne(db, key: batch.session.id) else {
                    throw CocoaError(.fileNoSuchFile)
                }
                session.batchLanguageDetectionMode = .automatic
                session.batchSelectedLocaleIdentifier = nil
                session.batchAutomaticLanguageCandidatesJSON = try BatchLanguageDetectionCandidateSnapshot(
                    scope: .selected,
                    languageIdentifiers: ["en", "ja"]
                ).encoded()
                session.batchLastError = L10n.batchLanguageDetectionFailed
                session.batchLastAttemptAt = batch.now
                session.batchAttemptCount = 1
                try session.update(db)
            }
        }

        private func waitUntil(
            timeout: Duration = testPollTimeout,
            condition: () -> Bool
        ) async -> Bool {
            await pollUntil(timeout: timeout) { condition() }
        }
    }
#endif
