import DahliaRecordingWorkflow
import DahliaStorage
import Foundation
import GRDB
import Observation
import Synchronization
@testable import DahliaAI
@testable import DahliaDomain
@testable import DahliaFoundation
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    @MainActor
    // swiftlint:disable:next type_body_length
    struct CaptionViewModelSummaryGenerationTests {
        @Test(arguments: [false, true], [false, true])
        func manualSummaryWhileRecordingUsesSavedTranscript(bulk: Bool, batch: Bool) async throws {
            let fixture = try SummaryGenerationFixture()
            defer { fixture.removeFiles() }
            let runner = BlockingSummaryRunner()
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: runner.run
            )
            await fixture.select(fixture.first, in: viewModel, note: "note")
            viewModel.isListening = true
            if batch {
                await viewModel.batch.handleBatchTranscriptionUpdate(.init(
                    meetingId: fixture.first.id, state: .recording(sessionId: .v7())
                ))
            }
            let options = SummaryGenerationOptions(exportOptions: SummaryExportOptions(exportsToWorkspace: false))

            #expect(viewModel.summaries.canGenerateSummary)
            if bulk {
                #expect(viewModel.summaries.canRegenerateSummaries(meetingIds: [fixture.first.id, fixture.second.id]))
                viewModel.summaries.triggerManualSummaries(
                    meetingIds: [fixture.first.id, fixture.second.id],
                    dbQueue: fixture.database.dataStore, workspaceURL: nil, options: options
                )
            } else {
                #expect(viewModel.summaries.triggerManualSummary(options: options))
            }
            try await runner.waitForCallCount(bulk ? 2 : 1)
            let call = try #require(runner.calls.first { $0.meetingID == fixture.first.id })
            #expect(call.transcriptText.contains("first transcript"))
            #expect(!viewModel.summaries.canGenerateSummary)

            let appended = TranscriptSegment(startTime: .now, text: "later speech", isConfirmed: true, audioSource: "mic")
            try await fixture.database.dbQueue.write { db in
                try TranscriptContent(from: appended, meetingId: fixture.first.id).insert(db)
            }
            #expect(!call.transcriptText.contains("later speech"))
            runner.complete(meetingID: fixture.first.id, title: "During recording")
            if bulk { runner.complete(meetingID: fixture.second.id, title: "Other meeting") }
            #expect(await waitUntil { viewModel.summaries.summaryGeneratingMeetingIDs.isEmpty })
            #expect(viewModel.isListening)
            #expect(try fixture.summary(for: fixture.first.id)?.loadDocument().title == "During recording")
            let dbQueue = fixture.database.dbQueue
            let meetingID = fixture.first.id
            let text = try await Task.detached {
                try FullTranscriptLoader.summaryInput(
                    meetingId: meetingID, dbQueue: dbQueue, recordingSessions: [], timeBase: .now
                ).text
            }.value
            #expect(text.contains("later speech"))
            #expect(viewModel.summaries.canGenerateSummary)
        }

        @Test
        func corruptRecordingDoesNotBlockLocalRecovery() async throws {
            let fixture = try SummaryGenerationFixture()
            defer { fixture.removeFiles() }
            let invalidID = try fixture.insertRecordingSession(for: fixture.first, offset: 0)
            let localID = try fixture.insertRecordingSession(for: fixture.second, offset: 2)
            let local = RecordingProcessing(
                id: .v7(),
                automatic: true,
                liveDraft: false,
                localeIdentifier: "en-US",
                method: .transcript,
                options: .manual,
                generationSettings: .current(),
                workspaceSettings: nil,
                summaryMode: .local,
                stage: .failed,
                error: "Local failure"
            )
            try await fixture.database.dbQueue.write { db in
                try db.execute(sql: "UPDATE recording_sessions SET processingJSON = ? WHERE id = ?", arguments: ["invalid-json", invalidID])
                try local.save(sessionID: localID, in: db)
            }
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: { _ in
                    Issue.record("Failed processing must require explicit retry")
                    throw CancellationError()
                }
            )
            try await viewModel.restoreRecordingProcessingForTesting(dbQueue: fixture.database.dataStore)
            #expect(viewModel.errorMessage == nil)
            viewModel.details.currentMeetingId = fixture.second.id
            #expect(viewModel.errorMessage == nil)
            viewModel.details.currentMeetingId = fixture.first.id
            #expect(viewModel.errorMessage == L10n.processingDataUnreadable)
            #expect(viewModel.summaries.summaryGenerationJobs.count == 1)
            #expect(!viewModel.summaries.summaryGenerationJobs.contains { !$0.hasFailure })
            #expect(try await fixture.database.dbQueue.read { db in
                try RecordingSessionRecord.fetchOne(db, key: invalidID)?.processingJSON
            } == "invalid-json")
        }

        @Test(arguments: [false, true], [false, true])
        func dismissedFailureStaysHiddenAfterRestart(transcriptionOnly: Bool, confirmsTranscription: Bool) async throws {
            let fixture = try SummaryGenerationFixture()
            defer { fixture.removeFiles() }
            let sessionID = try fixture.insertRecordingSession(for: fixture.first, offset: 0)
            let processing = RecordingProcessing(
                id: .v7(), automatic: true, liveDraft: false, localeIdentifier: "en_US", method: .transcript,
                options: .manual, generationSettings: .current(), workspaceSettings: nil,
                sessionIDs: [sessionID], stage: .failed, error: "Original failure",
                transcriptionOnly: transcriptionOnly
            )
            try await fixture.database.dbQueue.write { db in try processing.save(sessionID: sessionID, in: db) }
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            try await viewModel.restoreRecordingProcessingForTesting(dbQueue: fixture.database.dataStore)
            let job = try #require(viewModel.summaries.summaryGenerationJobs.first)
            #expect(job.hasFailure)
            viewModel.summaries.dismissSummaryGenerationJob(job.id)
            try #require(await waitUntil { viewModel.summaries.summaryGenerationJobs.isEmpty })

            let restarted = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            try await restarted.restoreRecordingProcessingForTesting(dbQueue: fixture.database.dataStore)
            #expect(restarted.summaries.summaryGenerationJobs.isEmpty)
            var saved = try #require(try await fixture.database.dbQueue.read { db in
                try RecordingProcessing.load(sessionID: sessionID, in: db)
            })
            #expect(saved.stage == .failed)
            #expect(saved.error == "Original failure")
            #expect(saved.failureDismissed == true)
            if confirmsTranscription {
                saved.stage = .transcribing
            } else {
                saved.prepareRetry()
            }
            #expect(saved.failureDismissed == nil)
            saved.stage = .failed
            saved.error = "Retry failure"
            let retried = saved
            try await fixture.database.dbQueue.write { db in try retried.save(sessionID: sessionID, in: db) }
            try await restarted.restoreRecordingProcessingForTesting(dbQueue: fixture.database.dataStore)
            #expect(restarted.summaries.summaryGenerationJobs.count == 1)
            #expect(restarted.summaries.summaryGenerationJobs.first?.hasFailure == true)
        }

        @Test
        func manualRetryRestoresOnlyTheSelectedDismissedFailure() async throws {
            let fixture = try SummaryGenerationFixture()
            defer { fixture.removeFiles() }
            let firstSessionID = try fixture.insertRecordingSession(for: fixture.first, offset: 0)
            let secondSessionID = try fixture.insertRecordingSession(for: fixture.second, offset: 0)
            for sessionID in [firstSessionID, secondSessionID] {
                let processing = RecordingProcessing(
                    id: .v7(), automatic: true, liveDraft: false, localeIdentifier: "en_US", method: .transcript,
                    options: .init(exportOptions: .init(exportsToWorkspace: false)),
                    generationSettings: .current(), workspaceSettings: nil,
                    sessionIDs: [sessionID], stage: .failed, error: "Original failure", failureDismissed: true
                )
                try await fixture.database.dbQueue.write { db in try processing.save(sessionID: sessionID, in: db) }
            }
            let runner = BlockingSummaryRunner()
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: runner.run
            )
            await viewModel.batch.presentManualBatchTranscription(
                sessionId: firstSessionID, meetingId: fixture.first.id, dbQueue: fixture.database.dataStore
            )
            try await runner.waitForCallCount(1)
            #expect(viewModel.summaries.summaryGenerationJobs.count == 1)
            #expect(viewModel.summaries.summaryGenerationJobs.first?.meetingId == fixture.first.id)
            runner.fail(meetingID: fixture.first.id)
            try #require(await waitUntil {
                viewModel.summaries.summaryGenerationJobs.first?.hasFailure == true
                    && !viewModel.summaries.isSummaryGenerating(meetingId: fixture.first.id)
            })
            let restarted = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            try await restarted.restoreRecordingProcessingForTesting(dbQueue: fixture.database.dataStore)
            #expect(restarted.summaries.summaryGenerationJobs.count == 1)
            #expect(restarted.summaries.summaryGenerationJobs.first?.meetingId == fixture.first.id)
            #expect(restarted.summaries.summaryGenerationJobs.first?.hasFailure == true)
        }

        @Test
        func preparationFailureIsPersistedBeforeItCanBeDismissed() async throws {
            let fixture = try SummaryGenerationFixture()
            defer { fixture.removeFiles() }
            let sessionID = try fixture.insertRecordingSession(for: fixture.first, offset: 0)
            var settings = SummaryGenerationSettings.current()
            settings.workspaceID = .v7()
            let processing = RecordingProcessing(
                id: .v7(), automatic: true, liveDraft: false, localeIdentifier: "en_US", method: .transcript,
                options: .manual, generationSettings: settings, workspaceSettings: nil,
                sessionIDs: [sessionID], stage: .transcribing
            )
            try await fixture.database.dbQueue.write { db in try processing.save(sessionID: sessionID, in: db) }
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: { _ in
                    Issue.record("Preparation failure must not start generation")
                    throw CancellationError()
                }
            )
            try await viewModel.restoreRecordingProcessingForTesting(dbQueue: fixture.database.dataStore)
            try #require(await waitUntil { viewModel.summaries.summaryGenerationJobs.first?.hasFailure == true })
            #expect(try await fixture.database.dbQueue.read { db in
                try RecordingProcessing.load(sessionID: sessionID, in: db)?.stage
            } == .failed)
            viewModel.summaries.dismissSummaryGenerationJob(processing.id)
            try #require(await waitUntil { viewModel.summaries.summaryGenerationJobs.isEmpty })
            let restarted = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            try await restarted.restoreRecordingProcessingForTesting(dbQueue: fixture.database.dataStore)
            #expect(restarted.summaries.summaryGenerationJobs.isEmpty)
        }

        @Test(arguments: [false, true])
        func batchFailureIsPersistedBeforeNotificationChanges(interrupted: Bool) async throws {
            let fixture = try SummaryGenerationFixture()
            defer { fixture.removeFiles() }
            let sessionID = try fixture.insertRecordingSession(for: fixture.first, offset: 0)
            let processing = RecordingProcessing(
                id: .v7(), automatic: true, liveDraft: false, localeIdentifier: "en_US", method: .transcript,
                options: .manual, generationSettings: .current(), workspaceSettings: nil,
                sessionIDs: [sessionID], stage: .transcribing
            )
            let dbQueue = fixture.database.dbQueue
            try await dbQueue.write { db in try processing.save(sessionID: sessionID, in: db) }
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            viewModel.registerPendingBatchSummaryForTesting(
                sessionID: sessionID, meetingID: fixture.first.id, options: .manual,
                dbQueue: dbQueue, workspaceURL: fixture.workspaceURL, processing: processing
            )
            let job = try #require(viewModel.summaries.summaryGenerationJobs.first)
            let persistedStageAtPublication = Mutex<RecordingProcessing.Stage?>(nil)
            withObservationTracking {
                _ = job.progress.transcription
            } onChange: {
                let stage = try? dbQueue.read { db in try RecordingProcessing.load(sessionID: sessionID, in: db)?.stage }
                persistedStageAtPublication.withLock { $0 = stage }
            }
            await viewModel.batch.handleBatchTranscriptionUpdate(.init(
                meetingId: fixture.first.id,
                state: interrupted ? .interrupted(sessionId: sessionID, isRetranscription: false)
                    : .failed(sessionId: sessionID, message: "Batch failed")
            ))
            #expect(persistedStageAtPublication.withLock { $0 } == .failed)
            viewModel.summaries.dismissSummaryGenerationJob(job.id)
            try #require(await waitUntil { viewModel.summaries.summaryGenerationJobs.isEmpty })
            let restarted = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            try await restarted.restoreRecordingProcessingForTesting(dbQueue: dbQueue)
            #expect(restarted.summaries.summaryGenerationJobs.isEmpty)
        }

        @Test(arguments: ["active", "replaced", "writeFailure"], [RecordingProcessing.Stage.failed, .cancelled])
        func rejectedDismissalKeepsNotificationVisible(reason: String, stage: RecordingProcessing.Stage) async throws {
            let fixture = try SummaryGenerationFixture()
            defer { fixture.removeFiles() }
            let sessionID = try fixture.insertRecordingSession(for: fixture.first, offset: 0)
            let processing = RecordingProcessing(
                id: .v7(), automatic: true, liveDraft: false, localeIdentifier: "en_US", method: .transcript,
                options: .manual, generationSettings: .current(), workspaceSettings: nil,
                sessionIDs: [sessionID], stage: stage, error: "Original failure"
            )
            let dbQueue = fixture.database.dbQueue
            try await dbQueue.write { db in try processing.save(sessionID: sessionID, in: db) }
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            try await viewModel.restoreRecordingProcessingForTesting(dbQueue: dbQueue)
            try await dbQueue.write { db in
                var changed = processing
                switch reason {
                case "active":
                    changed.stage = .transcribing
                    try changed.save(sessionID: sessionID, in: db)
                case "replaced":
                    changed.id = .v7()
                    try changed.save(sessionID: sessionID, in: db)
                default:
                    try db.execute(sql: """
                    CREATE TEMP TRIGGER reject_processing_update BEFORE UPDATE OF processingJSON ON recording_sessions
                    BEGIN SELECT RAISE(FAIL, 'simulated write failure'); END
                    """)
                }
            }
            viewModel.summaries.dismissSummaryGenerationJob(processing.id)
            try #require(await waitUntil { viewModel.errorMessages[fixture.first.id] != nil })
            viewModel.details.currentMeetingId = fixture.second.id
            #expect(viewModel.errorMessage == nil)
            viewModel.details.currentMeetingId = fixture.first.id
            #expect(viewModel.errorMessage == L10n.processingFailureDismissalFailed)
            #expect(viewModel.summaries.summaryGenerationJobs.count == 1)
            #expect(viewModel.summaries.summaryGenerationJobs.first?.hasFailure == (stage == .failed))
            #expect(viewModel.summaries.summaryGenerationJobs.first?.isCancelled == (stage == .cancelled))
            #expect(try await dbQueue.read { db in
                try RecordingProcessing.load(sessionID: sessionID, in: db)?.failureDismissed
            } != true)
        }

        @Test
        func pendingSummaryPreparationFailureIsPersistedBeforeDismissal() async throws {
            let fixture = try SummaryGenerationFixture()
            defer { fixture.removeFiles() }
            let sessionID = try fixture.insertRecordingSession(for: fixture.first, offset: 0)
            let processing = RecordingProcessing(
                id: .v7(), automatic: true, liveDraft: false, localeIdentifier: "en_US", method: .transcript,
                options: .manual, generationSettings: .current(), workspaceSettings: nil,
                sessionIDs: [sessionID], stage: .transcribing
            )
            let dbQueue = fixture.database.dbQueue
            try await dbQueue.write { db in try processing.save(sessionID: sessionID, in: db) }
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            viewModel.registerPendingBatchSummaryForTesting(
                sessionID: sessionID, meetingID: fixture.first.id, options: .manual,
                dbQueue: dbQueue, workspaceURL: fixture.workspaceURL, processing: processing
            )
            let meetingID = fixture.first.id
            try await dbQueue.write { db in
                try db.execute(sql: "UPDATE meetings SET createdAt = 'invalid-date' WHERE id = ?", arguments: [meetingID])
            }
            await viewModel.batch.handleBatchTranscriptionUpdate(.init(meetingId: meetingID, state: .completed(sessionId: sessionID)))
            let job = try #require(viewModel.summaries.summaryGenerationJobs.first)
            await job.task?.value
            #expect(job.hasFailure)
            #expect(try await dbQueue.read { db in try RecordingProcessing.load(sessionID: sessionID, in: db)?.stage } == .failed)
            let createdAt = fixture.first.createdAt
            try await dbQueue.write { db in
                try db.execute(sql: "UPDATE meetings SET createdAt = ? WHERE id = ?", arguments: [createdAt, meetingID])
            }
            viewModel.summaries.dismissSummaryGenerationJob(job.id)
            try #require(await waitUntil { viewModel.summaries.summaryGenerationJobs.isEmpty })
            let restarted = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            try await restarted.restoreRecordingProcessingForTesting(dbQueue: dbQueue)
            #expect(restarted.summaries.summaryGenerationJobs.isEmpty)
        }

        @Test
        func dismissedRetranscriptionToastKeepsMeetingFailureAndRetryStatus() async throws {
            let fixture = try SummaryGenerationFixture()
            defer { fixture.removeFiles() }
            let sessionID = try fixture.insertRecordingSession(for: fixture.first, offset: 0)
            let processing = RecordingProcessing(
                id: .v7(), automatic: true, liveDraft: false, localeIdentifier: "en_US", method: .transcript,
                options: .manual, generationSettings: .current(), workspaceSettings: nil,
                sessionIDs: [sessionID], stage: .failed, error: "Retranscription failed", transcriptionOnly: true
            )
            let dbQueue = fixture.database.dbQueue
            try await dbQueue.write { db in
                try processing.save(sessionID: sessionID, in: db)
                try db.execute(
                    sql: "UPDATE recording_sessions SET batchLastError = ?, batchLastAttemptAt = ? WHERE id = ?",
                    arguments: ["Retranscription failed", Date.now, sessionID]
                )
            }
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            try await viewModel.restoreRecordingProcessingForTesting(dbQueue: dbQueue)
            viewModel.summaries.dismissSummaryGenerationJob(processing.id)
            try #require(await waitUntil { viewModel.summaries.summaryGenerationJobs.isEmpty })
            let restarted = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            try await restarted.restoreRecordingProcessingForTesting(dbQueue: dbQueue)
            await fixture.select(fixture.first, in: restarted, note: "")
            #expect(restarted.summaries.summaryGenerationJobs.isEmpty)
            #expect(restarted.batch.batchTranscriptionState == .retranscriptionFailed(sessionId: sessionID, message: "Retranscription failed"))
            #expect(restarted.batch.batchTranscriptionState?.blocksSummaryGeneration == true)
        }

        @Test
        func retryWithSameIDWaitsForCancelledTaskCleanup() async throws {
            let fixture = try SummaryGenerationFixture()
            defer { fixture.removeFiles() }
            let runner = BlockingSummaryRunner()
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: runner.run
            )
            await fixture.select(fixture.first, in: viewModel, note: "note")
            let sessionID = try fixture.insertRecordingSession(for: fixture.first, offset: 0)
            let options = SummaryGenerationOptions(exportOptions: .init(exportsToWorkspace: false))
            let id = UUID.v7()
            let processing = RecordingProcessing(
                id: id, automatic: true, liveDraft: false, localeIdentifier: "en_US", method: .transcript,
                options: options, generationSettings: .current(), workspaceSettings: nil,
                summaryMode: .local,
                sessionIDs: [sessionID], stage: .transcribing
            )
            try await fixture.database.dbQueue.write { db in try processing.save(sessionID: sessionID, in: db) }
            viewModel.registerPendingBatchSummaryForTesting(
                sessionID: sessionID, meetingID: fixture.first.id, options: options,
                dbQueue: fixture.database.dataStore, workspaceURL: fixture.workspaceURL,
                generationSettings: processing.generationSettings, processing: processing
            )
            await viewModel.batch.handleBatchTranscriptionUpdate(.init(meetingId: fixture.first.id, state: .completed(sessionId: sessionID)))
            try #require(await waitUntil { runner.calls.count == 1 })
            let job = try #require(viewModel.summaries.summaryGenerationJobs.first)
            job.cancel?()
            try #require(await waitUntil { job.isCancelled })
            job.retry?()
            runner.complete(meetingID: fixture.first.id, title: "Cancelled result")
            try #require(await waitUntil { runner.calls.count == 2 })
            runner.complete(meetingID: fixture.first.id, title: "Retried result")
            try #require(await waitUntil { !viewModel.summaries.isSummaryGenerating(meetingId: fixture.first.id) })
            #expect(try fixture.summary(for: fixture.first.id)?.title == "Retried result")
            #expect(try await fixture.database.dbQueue.read { try RecordingProcessing.load(sessionID: sessionID, in: $0)?.stage } == .succeeded)
        }

        @Test(arguments: [false, true], [false, true])
        func recordingExportRetryReusesPublishedSummaryAndRejectsLaterEdits(edited: Bool, restarting: Bool) async throws {
            let fixture = try SummaryGenerationFixture()
            defer { fixture.removeFiles() }
            let runner = BlockingSummaryRunner()
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: runner.run
            )
            await fixture.select(fixture.first, in: viewModel, note: "note")
            let sessionID = try fixture.insertRecordingSession(for: fixture.first, offset: 0)
            let options = SummaryGenerationOptions(
                exportOptions: .init(exportsToWorkspace: true), detailLevel: .detailed
            )
            // A file where the workspace folder belongs makes the first export fail.
            try FileManager.default.removeItem(at: fixture.workspaceURL)
            try Data().write(to: fixture.workspaceURL)
            let processing = RecordingProcessing(
                id: .v7(), automatic: true, liveDraft: false, localeIdentifier: "en_US", method: .transcript,
                options: options, generationSettings: .current(detailLevel: .detailed), workspaceSettings: nil,
                sessionIDs: [sessionID], stage: .transcribing
            )
            try await fixture.database.dbQueue.write { db in try processing.save(sessionID: sessionID, in: db) }
            viewModel.registerPendingBatchSummaryForTesting(
                sessionID: sessionID, meetingID: fixture.first.id, options: options,
                dbQueue: fixture.database.dataStore, workspaceURL: fixture.workspaceURL,
                generationSettings: processing.generationSettings, processing: processing
            )
            await viewModel.batch.handleBatchTranscriptionUpdate(.init(meetingId: fixture.first.id, state: .completed(sessionId: sessionID)))
            try await runner.waitForCallCount(1)
            runner.complete(meetingID: fixture.first.id, title: "Published")
            try #require(await waitUntil { !viewModel.summaries.isSummaryGenerating(meetingId: fixture.first.id) })
            let job = try #require(viewModel.summaries.summaryGenerationJobs.first)
            #expect(job.hasFailure)
            #expect(try fixture.summaryPath(for: fixture.first.id) == nil)
            try FileManager.default.removeItem(at: fixture.workspaceURL)
            try FileManager.default.createDirectory(at: fixture.workspaceURL, withIntermediateDirectories: true)
            #expect(try await fixture.database.dbQueue.read { try RecordingProcessing.load(sessionID: sessionID, in: $0)?.summaryApplied } == true)
            #expect(try await fixture.database.dbQueue.read { try RecordingProcessing.load(sessionID: sessionID, in: $0)?.stage } == .failed)
            if edited {
                try MeetingWriteStore(database: fixture.database.dbQueue).applyGeneratedSummary(
                    toMeetingId: fixture.first.id, document: SummaryDocument(title: "Edited", sections: []), tags: []
                )
            }
            let before = try await fixture.database.dbQueue.read { try MeetingRecord.fetchOne($0, key: fixture.first.id)?.updatedAt }
            let retryModel = restarting ? RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: runner.run
            ) : viewModel
            if restarting { try await retryModel.restoreRecordingProcessingForTesting(dbQueue: fixture.database.dataStore) }
            let retryJob = try #require(retryModel.summaries.summaryGenerationJobs.first)
            retryJob.retry?()
            try #require(await waitUntil {
                retryModel.summaries.summaryGenerationJobs.contains { $0.id != job.id && $0.isFinished }
                    && !retryModel.summaries.isSummaryGenerating(meetingId: fixture.first.id)
            })
            #expect(runner.calls.count == 1)
            #expect(try (fixture.summaryPath(for: fixture.first.id) != nil) == !edited)
            #expect(try fixture.summary(for: fixture.first.id)?.title == (edited ? "Edited" : "Published"))
            #expect(try await fixture.database.dbQueue.read { try MeetingRecord.fetchOne($0, key: fixture.first.id)?.updatedAt } == before)
        }

        @Test
        func restoresExportsAfterSummaryWasAppliedBeforeShutdown() async throws {
            let fixture = try SummaryGenerationFixture()
            defer { fixture.removeFiles() }
            let sessionID = try fixture.insertRecordingSession(for: fixture.first, offset: 0)
            let id = UUID.v7()
            let expected = try await fixture.database.dbQueue.read { db in
                try SummaryGenerationExpectation(
                    summaryDocument: SummaryBodyRecord.fetchOne(db, key: fixture.first.id)?.document,
                    transcriptID: TranscriptRecord.current(fixture.first.id, in: db)?.id,
                    recordingSessionID: sessionID, jobID: id
                )
            }
            let screenshotID = UUID.v7()
            let section = SummarySection(
                id: UUID.v7(),
                heading: "Summary",
                blocks: [.image(screenshotId: screenshotID, caption: SummaryText("Screen"))]
            )
            // Markdown saved by an earlier version that embedded Workspace copies; the restore must re-render it.
            let saved = SummaryService.GeneratedSummary(
                document: SummaryDocument(title: "Saved", sections: [section]),
                fileName: "summary.md",
                markdown: "## Summary\n\n![[\(screenshotID.uuidString).webp]]\n\nScreen"
            )
            let processing = RecordingProcessing(
                id: id, automatic: true, liveDraft: false, localeIdentifier: "en_US", method: .transcript,
                options: .init(exportOptions: .init(exportsToWorkspace: true)),
                generationSettings: .current(), workspaceSettings: nil, sessionIDs: [sessionID], stage: .saving,
                summaryExpectation: expected, generatedSummary: saved
            )
            try await fixture.database.dbQueue.write { db in try processing.save(sessionID: sessionID, in: db) }
            try MeetingWriteStore(database: fixture.database.dbQueue).applyGeneratedSummary(
                toMeetingId: fixture.first.id, document: saved.document, tags: [], expectation: expected
            )
            var generationCalls = 0
            let restored = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: { @MainActor _ in generationCalls += 1
                    return saved
                }
            )
            try await restored.restoreRecordingProcessingForTesting(dbQueue: fixture.database.dataStore)
            try #require(await waitUntil {
                (try? fixture.summaryPath(for: fixture.first.id)) != nil && !restored.summaries.isSummaryGenerating(meetingId: fixture.first.id)
            })
            #expect(generationCalls == 0)
            #expect(try await fixture.database.dbQueue.read { try RecordingProcessing.load(sessionID: sessionID, in: $0)?.stage } == .succeeded)
            let markdown = try String(
                contentsOf: fixture.workspaceURL.appending(path: #require(try fixture.summaryPath(for: fixture.first.id))),
                encoding: .utf8
            )
            #expect(!markdown.contains("![[") && markdown.contains("## Summary\n\nScreen"))
        }

        @Test
        func generatesSummaryWithoutALocalExportFolder() async throws {
            let fixture = try SummaryGenerationFixture()
            defer { fixture.removeFiles() }
            let runner = BlockingSummaryRunner()
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: runner.run
            )
            await fixture.select(fixture.first, in: viewModel, note: "note", usesExportFolder: false)
            _ = try await WorkspaceStore(database: fixture.database.dbQueue).updateWorkspacePath(id: fixture.workspace.id, path: nil)

            #expect(viewModel.summaries.triggerManualSummary(options: .manual))
            try await runner.waitForCallCount(1)
            runner.complete(meetingID: fixture.first.id, title: "Database only")

            #expect(await waitUntil { !viewModel.summaries.isSummaryGenerating(meetingId: fixture.first.id) })
            #expect(try fixture.summary(for: fixture.first.id)?.loadDocument().title == "Database only")
            #expect(try fixture.summaryPath(for: fixture.first.id) == nil)
        }

        @Test
        func removingExportFolderDuringGenerationPreventsLateFileExport() async throws {
            let fixture = try SummaryGenerationFixture()
            defer { fixture.removeFiles() }
            let runner = BlockingSummaryRunner()
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: runner.run
            )
            await fixture.select(fixture.first, in: viewModel, note: "note")

            #expect(viewModel.summaries.triggerManualSummary(options: .manual))
            try await runner.waitForCallCount(1)
            _ = try await WorkspaceStore(database: fixture.database.dbQueue).updateWorkspacePath(id: fixture.workspace.id, path: nil)
            runner.complete(meetingID: fixture.first.id, title: "Database only")

            #expect(await waitUntil { !viewModel.summaries.isSummaryGenerating(meetingId: fixture.first.id) })
            #expect(try fixture.summary(for: fixture.first.id)?.loadDocument().title == "Database only")
            #expect(try fixture.summaryPath(for: fixture.first.id) == nil)
        }

        @Test
        func generatedSummaryWinsOverAnEarlierReload() async throws {
            let fixture = try SummaryGenerationFixture()
            defer { fixture.removeFiles() }
            let runner = BlockingSummaryRunner()
            let loader = BlockingSummaryDocumentLoader()
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: runner.run,
                summaryDocumentLoader: loader.load
            )
            let options = SummaryGenerationOptions(
                exportOptions: SummaryExportOptions(exportsToWorkspace: false)
            )

            await fixture.select(fixture.first, in: viewModel, note: "note")
            viewModel.summaries.reloadSummaryDocument()
            await loader.waitForCall()

            #expect(viewModel.summaries.triggerManualSummary(options: options))
            try await runner.waitForCallCount(1)
            runner.complete(meetingID: fixture.first.id, title: "Generated")
            #expect(await waitUntil { !viewModel.summaries.isSummaryGenerating(meetingId: fixture.first.id) })

            loader.complete(document: SummaryDocument(title: "Stale", sections: []))
            #expect(await waitUntil { viewModel.summaries.currentSummaryDocument?.title == "Generated" })
        }

        @Test
        func retiredArtifactHistoryDoesNotPreventLoadingSummary() async throws {
            let fixture = try SummaryGenerationFixture()
            defer { fixture.removeFiles() }
            let repository = fixture.database.dbQueue
            let document = SummaryDocument(title: "Saved summary", sections: [])
            let meetingId = fixture.first.id
            let url = "https://dahlia.example/api/v1/artifacts/019cc4dd-e5c5-7bd4-94e0-98df9cc40db9"
            try MeetingWriteStore(database: repository).applyGeneratedSummary(toMeetingId: fixture.first.id, document: document, tags: [])
            try await fixture.database.dbQueue.write { db in
                try SummaryExportRecord.setURL(url, meetingId: meetingId, type: .dahliaArtifact, in: db)
            }
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            await fixture.select(fixture.first, in: viewModel, note: "note")
            #expect(await waitUntil { viewModel.summaries.currentSummaryDocument?.title == document.title })
            let exports = try MeetingReadStore(database: repository).fetchMeetingDetail(id: fixture.first.id).summaryExports
            #expect(exports.first(where: { $0.type == .dahliaArtifact })?.url == url)
        }

        @Test
        func manualSummaryUsesProjectSelectedBeforeGeneration() async throws {
            let fixture = try SummaryGenerationFixture()
            defer { fixture.removeFiles() }
            let runner = BlockingSummaryRunner()
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: runner.run
            )
            let project = try fixture.insertProject(name: "Selected", description: "Selected context")
            let options = SummaryGenerationOptions(
                exportOptions: SummaryExportOptions(exportsToWorkspace: false)
            )

            await fixture.select(fixture.first, in: viewModel, note: "note")
            #expect(await viewModel.details.assignCurrentMeetingProject(project.id) == nil)
            viewModel.summaries.triggerManualSummary(options: options)
            try await runner.waitForCallCount(1)

            #expect(runner.calls[0].projectName == project.path)
            #expect(runner.calls[0].projectDescription == "Selected context")
            runner.complete(meetingID: fixture.first.id, title: "Summary")
            #expect(await waitUntil { !viewModel.summaries.isSummaryGenerating(meetingId: fixture.first.id) })
        }

        @Test
        func backgroundSummaryUsesRecordingStartInsteadOfMeetingCreationTime() async throws {
            let fixture = try SummaryGenerationFixture()
            defer { fixture.removeFiles() }
            let runner = BlockingSummaryRunner()
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: runner.run
            )
            let recordingStartedAt = fixture.first.createdAt.addingTimeInterval(600)
            try await fixture.database.dbQueue.write { db in
                try db.execute(
                    sql: "UPDATE meetings SET recordingStartedAt = ? WHERE id = ?",
                    arguments: [recordingStartedAt, fixture.first.id]
                )
            }

            viewModel.summaries.triggerManualSummaries(
                meetingIds: [fixture.first.id],
                dbQueue: fixture.database.dataStore,
                workspaceURL: fixture.workspaceURL,
                options: SummaryGenerationOptions(
                    exportOptions: SummaryExportOptions(exportsToWorkspace: false)
                )
            )
            try await runner.waitForCallCount(1)

            #expect(runner.calls[0].recordedAt == recordingStartedAt)
            runner.complete(meetingID: fixture.first.id, title: "Summary")
            #expect(await waitUntil { !viewModel.summaries.isSummaryGenerating(meetingId: fixture.first.id) })
        }

        @Test
        func summaryExportUsesProjectPathUpdatedDuringGeneration() async throws {
            let fixture = try SummaryGenerationFixture()
            defer { fixture.removeFiles() }
            let runner = BlockingSummaryRunner()
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: runner.run
            )
            let project = try fixture.insertProject(name: "Original", description: "")
            let options = SummaryGenerationOptions(
                exportOptions: SummaryExportOptions(exportsToWorkspace: true)
            )
            await fixture.select(fixture.first, in: viewModel, note: "note")
            #expect(await viewModel.details.assignCurrentMeetingProject(project.id) == nil)
            #expect(viewModel.summaries.triggerManualSummary(options: options))
            try await runner.waitForCallCount(1)

            let repository = fixture.database.dbQueue
            let service = ProjectWorkspaceService(database: repository, workspace: fixture.workspace)
            _ = try await service.renameProject(id: project.id, newName: "Renamed")
            runner.complete(meetingID: fixture.first.id, title: "Summary")

            #expect(await waitUntil { !viewModel.summaries.isSummaryGenerating(meetingId: fixture.first.id) })
            #expect(try fixture.summaryPath(for: fixture.first.id) == "Renamed/summary.md")
            #expect(FileManager.default.fileExists(
                atPath: fixture.workspaceURL.appending(path: "Renamed/summary.md").path
            ))
            #expect(!FileManager.default.fileExists(
                atPath: fixture.workspaceURL.appending(path: "Original/summary.md").path
            ))
        }

        @Test
        func summaryRegenerationReusesTrackedWorkspacePath() async throws {
            let fixture = try SummaryGenerationFixture()
            defer { fixture.removeFiles() }
            let runner = BlockingSummaryRunner()
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: runner.run
            )
            let project = try fixture.insertProject(name: "Project", description: "")
            try fixture.assign(fixture.first, to: project)
            let existingURL = fixture.workspaceURL.appending(path: "Project/Existing.md")
            try Data("Old summary".utf8).write(to: existingURL)
            let repository = fixture.database.dbQueue
            try MeetingWriteStore(database: repository).upsertSummary(SummaryContent(
                meetingId: fixture.first.id,
                title: "Old summary",
                document: SummaryDocument(title: "Old summary", sections: []).databaseJSONString(),
                createdAt: .now
            ))
            try MeetingWriteStore(database: repository).updateSummaryWorkspaceRelativePath(
                forMeetingId: fixture.first.id,
                relativePath: "Project/Existing.md"
            )
            let options = SummaryGenerationOptions(
                exportOptions: SummaryExportOptions(exportsToWorkspace: true)
            )

            await fixture.select(fixture.first, in: viewModel, note: "note")
            #expect(viewModel.summaries.triggerManualSummary(options: options))
            try await runner.waitForCallCount(1)
            runner.complete(meetingID: fixture.first.id, title: "New summary")

            #expect(await waitUntil { !viewModel.summaries.isSummaryGenerating(meetingId: fixture.first.id) })
            #expect(try fixture.summaryPath(for: fixture.first.id) == "Project/Existing.md")
            let expected = ObsidianMarkdownSummaryRenderer.render(
                document: SummaryDocument(title: "New summary", sections: []),
                context: SummaryRenderContext(meetingId: fixture.first.id, createdAt: fixture.first.effectiveRecordingStartedAt)
            )
            #expect(try String(contentsOf: existingURL, encoding: .utf8) == expected.markdown)
            #expect(!FileManager.default.fileExists(
                atPath: fixture.workspaceURL.appending(path: "Project/summary-\(fixture.first.id.uuidString).md").path
            ))
        }

        @Test
        func batchConfirmationWithoutPersistenceContextDoesNotBlockTranscription() async throws {
            let fixture = try SummaryGenerationFixture()
            defer { fixture.removeFiles() }
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            let sessionID = try fixture.insertRecordingSession(for: fixture.first, offset: 0)

            await viewModel.batch.presentBatchTranscriptionConfirmation(
                sessionId: sessionID,
                meetingId: fixture.first.id,
                dbQueue: fixture.database.dataStore
            )

            let confirmation = try #require(viewModel.batch.pendingBatchTranscriptionConfirmation)
            #expect(confirmation.projectSelection == .unavailable)
            #expect(await viewModel.batch.assignPendingBatchTranscriptionProject(nil) == nil)
        }

        @Test
        func manualSummaryReportsWhenGenerationBecomesUnavailable() async throws {
            let fixture = try SummaryGenerationFixture()
            defer { fixture.removeFiles() }
            let runner = BlockingSummaryRunner()
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: runner.run
            )
            await fixture.select(fixture.first, in: viewModel, note: "note")
            viewModel.setScreenshotDeletionInProgressForTesting(true)

            #expect(!viewModel.summaries.triggerManualSummary(options: .manual))
            #expect(runner.calls.isEmpty)
            #expect(viewModel.summaries.summaryGenerationJobs.isEmpty)
        }

        @Test
        func automaticBatchSummaryReloadsProjectSelectedAtConfirmation() async throws {
            let fixture = try SummaryGenerationFixture()
            defer { fixture.removeFiles() }
            let runner = BlockingSummaryRunner()
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: runner.run
            )
            let project = try fixture.insertProject(name: "Batch", description: "Batch context")
            try fixture.assign(fixture.first, to: project)
            let sessionID = try fixture.insertRecordingSession(for: fixture.first, offset: 0)
            let options = SummaryGenerationOptions(
                exportOptions: SummaryExportOptions(exportsToWorkspace: false),
                detailLevel: .eventSession
            )

            viewModel.registerPendingBatchSummaryForTesting(
                sessionID: sessionID,
                meetingID: fixture.first.id,
                options: options,
                dbQueue: fixture.database.dataStore,
                workspaceURL: fixture.workspaceURL
            )
            let job = try #require(viewModel.summaries.summaryGenerationJobs.first)
            let progress = BatchTranscriptionProgress(completedFileCount: 2, totalFileCount: 5)
            await viewModel.batch.handleBatchTranscriptionUpdate(.init(
                meetingId: fixture.first.id,
                state: .running(sessionId: sessionID, progress: progress)
            ))

            #expect(job.progress.transcriptionProgress == 0.4)
            #expect(!job.progress.transcription.isTerminal)

            await viewModel.batch.handleBatchTranscriptionUpdate(.init(
                meetingId: fixture.first.id,
                state: .completed(sessionId: sessionID)
            ))
            try await runner.waitForCallCount(1)

            #expect(viewModel.summaries.summaryGenerationJobs.first?.id == job.id)
            #expect(job.progress.transcription.isTerminal)
            #expect(job.progress.transcriptionProgress == nil)
            #expect(runner.calls[0].projectName == project.path)
            #expect(runner.calls[0].projectDescription == "Batch context")
            #expect(runner.calls[0].settings.detailLevelInstruction == SummaryDetailLevel.eventSession.instruction)
            runner.complete(meetingID: fixture.first.id, title: "Summary")
            #expect(await waitUntil { !viewModel.summaries.isSummaryGenerating(meetingId: fixture.first.id) })
        }

        @Test
        func selectedMeetingsRegenerateConcurrentlyWithoutChangingCurrentMeeting() async throws {
            let fixture = try SummaryGenerationFixture()
            defer { fixture.removeFiles() }
            let runner = BlockingSummaryRunner()
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: runner.run
            )
            let meetingIDs: Set<UUID> = [fixture.first.id, fixture.second.id]
            let options = SummaryGenerationOptions(
                exportOptions: SummaryExportOptions(exportsToWorkspace: false),
                detailLevel: .standard
            )

            #expect(viewModel.summaries.canRegenerateSummaries(meetingIds: meetingIDs))
            viewModel.summaries.triggerManualSummaries(
                meetingIds: meetingIDs,
                dbQueue: fixture.database.dataStore,
                workspaceURL: fixture.workspaceURL,
                options: options
            )
            try await runner.waitForCallCount(2)

            #expect(Set(runner.calls.map(\.meetingID)) == meetingIDs)
            #expect(runner.calls.allSatisfy {
                $0.settings.detailLevelInstruction == SummaryDetailLevel.standard.instruction
            })
            #expect(viewModel.summaries.summaryGeneratingMeetingIDs == meetingIDs)
            #expect(!viewModel.summaries.canRegenerateSummaries(meetingIds: meetingIDs))
            #expect(viewModel.details.currentMeetingId == nil)

            runner.complete(meetingID: fixture.first.id, title: "First regenerated")
            runner.complete(meetingID: fixture.second.id, title: "Second regenerated")
            #expect(await waitUntil { viewModel.summaries.summaryGeneratingMeetingIDs.isEmpty })
            #expect(try fixture.summary(for: fixture.first.id) != nil)
            #expect(try fixture.summary(for: fixture.second.id) != nil)
            #expect(viewModel.details.currentMeetingId == nil)
        }

        @Test
        func selectedMeetingRegenerationSkipsMeetingAlreadyGenerating() async throws {
            let fixture = try SummaryGenerationFixture()
            defer { fixture.removeFiles() }
            let runner = BlockingSummaryRunner()
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: runner.run
            )
            let meetingIDs: Set<UUID> = [fixture.first.id, fixture.second.id]
            let options = SummaryGenerationOptions(
                exportOptions: SummaryExportOptions(exportsToWorkspace: false)
            )

            await fixture.select(fixture.first, in: viewModel, note: "first")
            viewModel.summaries.triggerManualSummary(options: options)
            try await runner.waitForCallCount(1)

            #expect(viewModel.summaries.canRegenerateSummaries(meetingIds: meetingIDs))
            viewModel.summaries.triggerManualSummaries(
                meetingIds: meetingIDs,
                dbQueue: fixture.database.dataStore,
                workspaceURL: fixture.workspaceURL,
                options: options
            )
            try await runner.waitForCallCount(2)

            #expect(runner.calls.count(where: { $0.meetingID == fixture.first.id }) == 1)
            #expect(runner.calls.count(where: { $0.meetingID == fixture.second.id }) == 1)

            runner.complete(meetingID: fixture.first.id, title: "First")
            runner.complete(meetingID: fixture.second.id, title: "Second")
            #expect(await waitUntil { viewModel.summaries.summaryGeneratingMeetingIDs.isEmpty })
        }

        @Test
        func differentMeetingsRunConcurrentlyAndOnlyUpdateTheirOwnSelection() async throws {
            let fixture = try SummaryGenerationFixture()
            defer { fixture.removeFiles() }
            let runner = BlockingSummaryRunner()
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: runner.run
            )
            let options = SummaryGenerationOptions(
                exportOptions: SummaryExportOptions(exportsToWorkspace: false)
            )

            await fixture.select(fixture.first, in: viewModel, note: "first note")
            viewModel.summaries.triggerManualSummary(options: options)
            try await runner.waitForCallCount(1)

            await fixture.select(fixture.second, in: viewModel, note: "second note")
            viewModel.summaries.triggerManualSummary(options: options)
            try await runner.waitForCallCount(2)

            #expect(viewModel.summaries.summaryGeneratingMeetingIDs == [fixture.first.id, fixture.second.id])
            #expect(runner.calls.map(\.meetingID) == [fixture.first.id, fixture.second.id])
            #expect(runner.calls.map(\.noteText) == ["first note", "second note"])

            runner.complete(meetingID: fixture.first.id, title: "First summary")
            #expect(await waitUntil { !viewModel.summaries.isSummaryGenerating(meetingId: fixture.first.id) })
            #expect(viewModel.summaries.isSummaryGenerating(meetingId: fixture.second.id))
            #expect(viewModel.summaries.currentSummaryDocument == nil)

            runner.complete(meetingID: fixture.second.id, title: "Second summary")
            #expect(await waitUntil { !viewModel.summaries.isSummaryGenerating(meetingId: fixture.second.id) })
            #expect(viewModel.summaries.currentSummaryDocument?.title == "Second summary")

            let firstStored = try fixture.summary(for: fixture.first.id)
            let secondStored = try fixture.summary(for: fixture.second.id)
            #expect(try firstStored?.loadDocument().title == "First summary")
            #expect(try secondStored?.loadDocument().title == "Second summary")
        }

        @Test
        func settingsAreFrozenAndFailedJobSurvivesRetryUntilDismissed() async throws {
            let fixture = try SummaryGenerationFixture()
            defer { fixture.removeFiles() }
            let runner = BlockingSummaryRunner()
            let sleeper = ControlledSummaryJobSleeper()
            try await fixture.database.dbQueue.write { db in
                var workspace = try WorkspaceRecord.fetchOne(db, key: fixture.workspace.id)!
                workspace.generationSettings.local.model = "frozen-model"
                workspace.generationSettings.local.reasoningEffort = "high"
                try workspace.update(db)
            }
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: runner.run,
                summaryJobSleeper: sleeper.sleep
            )
            let options = SummaryGenerationOptions(
                exportOptions: SummaryExportOptions(exportsToWorkspace: false),
                detailLevel: .eventSession,
                overrides: .init(model: "frozen-model", reasoningEffort: "high")
            )
            await fixture.select(fixture.first, in: viewModel, note: "note")

            viewModel.summaries.triggerManualSummary(options: options)
            try await runner.waitForCallCount(1)
            try await fixture.database.dbQueue.write { db in
                var workspace = try WorkspaceRecord.fetchOne(db, key: fixture.workspace.id)!
                workspace.generationSettings.local.model = "changed-model"
                workspace.generationSettings.local.reasoningEffort = "low"
                try workspace.update(db)
            }
            #expect(runner.calls[0].settings.modelID == "frozen-model")
            #expect(runner.calls[0].settings.reasoningEffort == "high")
            #expect(runner.calls[0].settings.detailLevelInstruction == SummaryDetailLevel.eventSession.instruction)

            runner.fail(meetingID: fixture.first.id)
            #expect(await waitUntil { !viewModel.summaries.isSummaryGenerating(meetingId: fixture.first.id) })
            let failedJobID = try #require(viewModel.summaries.summaryGenerationJobs.first(where: \.hasFailure)?.id)

            viewModel.summaries.triggerManualSummary(options: options)
            try await runner.waitForCallCount(2)
            #expect(viewModel.summaries.summaryGenerationJobs.contains { $0.id == failedJobID })
            #expect(viewModel.summaries.summaryGenerationJobs.count == 2)

            runner.complete(meetingID: fixture.first.id, title: "Recovered")
            #expect(await waitUntil { !viewModel.summaries.isSummaryGenerating(meetingId: fixture.first.id) })
            try await sleeper.waitUntilSleeping()
            #expect(viewModel.summaries.summaryGenerationJobs.count == 2)
            await sleeper.resume()
            #expect(await waitUntil { viewModel.summaries.summaryGenerationJobs.count == 1 })
            #expect(viewModel.summaries.summaryGenerationJobs[0].id == failedJobID)

            viewModel.summaries.dismissSummaryGenerationJob(failedJobID)
            #expect(viewModel.summaries.summaryGenerationJobs.isEmpty)
        }

        @Test
        func pendingAutomaticSummaryKeepsItsSourceWorkspaceProvider() async throws {
            let fixture = try SummaryGenerationFixture()
            defer { fixture.removeFiles() }
            let runner = BlockingSummaryRunner()
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: runner.run
            )
            let options = SummaryGenerationOptions(
                exportOptions: SummaryExportOptions(exportsToWorkspace: false)
            )
            let sessionID = UUID.v7()
            let sourceSettings = SummaryGenerationSettings(
                modelID: "source-model",
                reasoningEffort: "high",
                detailLevelInstruction: SummaryDetailLevel.concise.instruction,
                languageDisplayName: "Japanese",
                workspaceID: fixture.workspace.id,
                workspacePreferences: fixture.workspace.generationSettings
            )
            viewModel.registerPendingBatchSummaryForTesting(
                sessionID: sessionID,
                meetingID: fixture.first.id,
                options: options,
                dbQueue: fixture.database.dataStore,
                workspaceURL: fixture.workspaceURL,
                generationSettings: sourceSettings
            )

            await viewModel.batch.handleBatchTranscriptionUpdate(.init(
                meetingId: fixture.first.id,
                state: .completed(sessionId: sessionID)
            ))
            try await runner.waitForCallCount(1)

            #expect(runner.calls[0].settings.modelID == "source-model")
            runner.complete(meetingID: fixture.first.id, title: "Source summary")
            #expect(await waitUntil { !viewModel.summaries.isSummaryGenerating(meetingId: fixture.first.id) })
        }

        @Test
        func automaticRequestsWaitForTheirSessionsAndCoalesceAfterTheActiveJob() async throws {
            let fixture = try SummaryGenerationFixture()
            defer { fixture.removeFiles() }
            let runner = BlockingSummaryRunner()
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: runner.run
            )
            let manualOptions = SummaryGenerationOptions(
                exportOptions: SummaryExportOptions(exportsToWorkspace: false)
            )
            let eventOptions = SummaryGenerationOptions(
                exportOptions: SummaryExportOptions(exportsToWorkspace: false),
                detailLevel: .eventSession
            )
            let conciseOptions = SummaryGenerationOptions(
                exportOptions: SummaryExportOptions(exportsToWorkspace: false),
                detailLevel: .concise
            )
            await fixture.select(fixture.first, in: viewModel, note: "manual")
            viewModel.summaries.triggerManualSummary(options: manualOptions)
            try await runner.waitForCallCount(1)
            await fixture.select(fixture.second, in: viewModel, note: "visible")

            let firstSessionID = try fixture.insertRecordingSession(for: fixture.first, offset: 0)
            let secondSessionID = UUID.v7()
            viewModel.registerPendingBatchSummaryForTesting(
                sessionID: firstSessionID,
                meetingID: fixture.first.id,
                options: eventOptions,
                dbQueue: fixture.database.dataStore,
                workspaceURL: fixture.workspaceURL
            )
            viewModel.registerPendingBatchSummaryForTesting(
                sessionID: secondSessionID,
                meetingID: fixture.first.id,
                options: conciseOptions,
                dbQueue: fixture.database.dataStore,
                workspaceURL: fixture.workspaceURL
            )
            await viewModel.batch.handleBatchTranscriptionUpdate(.init(
                meetingId: fixture.first.id,
                state: .completed(sessionId: firstSessionID)
            ))
            #expect(runner.calls.count == 1)

            runner.complete(meetingID: fixture.first.id, title: "Manual")
            try await runner.waitForCallCount(2)
            #expect(runner.calls[1].recordingSessionIDs == [firstSessionID])
            #expect(runner.calls[1].settings.detailLevelInstruction == SummaryDetailLevel.eventSession.instruction)

            _ = try fixture.insertRecordingSession(
                for: fixture.first,
                id: secondSessionID,
                offset: 60
            )
            await viewModel.batch.handleBatchTranscriptionUpdate(.init(
                meetingId: fixture.first.id,
                state: .completed(sessionId: secondSessionID)
            ))
            #expect(runner.calls.count == 2)

            runner.complete(meetingID: fixture.first.id, title: "First automatic")
            try await runner.waitForCallCount(3)
            #expect(Set(runner.calls[2].recordingSessionIDs) == [firstSessionID, secondSessionID])
            #expect(runner.calls[2].settings.detailLevelInstruction == SummaryDetailLevel.eventSession.instruction)
            runner.complete(meetingID: fixture.first.id, title: "Second automatic")
            #expect(await waitUntil { !viewModel.summaries.isSummaryGenerating(meetingId: fixture.first.id) })
            #expect(runner.calls.count == 3)
            #expect(viewModel.details.currentMeetingId == fixture.second.id)
            #expect(viewModel.summaries.currentSummaryDocument == nil)
        }

        @Test
        func pendingAutomaticRequestsKeepDifferentPersistenceContextsSeparate() async throws {
            let original = try SummaryGenerationFixture()
            let destination = try SummaryGenerationFixture()
            defer {
                original.removeFiles()
                destination.removeFiles()
            }
            try destination.insertMeeting(
                id: original.first.id,
                name: "Moved",
                transcript: "moved transcript"
            )
            let runner = BlockingSummaryRunner()
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: runner.run
            )
            let options = SummaryGenerationOptions(
                exportOptions: SummaryExportOptions(exportsToWorkspace: false)
            )
            let originalSessionID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000001"))
            let destinationSessionID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000002"))

            await original.select(original.first, in: viewModel, note: "manual")
            viewModel.summaries.triggerManualSummary(options: options)
            try await runner.waitForCallCount(1)

            viewModel.registerPendingBatchSummaryForTesting(
                sessionID: originalSessionID,
                meetingID: original.first.id,
                options: options,
                dbQueue: original.database.dbQueue,
                workspaceURL: original.workspaceURL
            )
            viewModel.registerPendingBatchSummaryForTesting(
                sessionID: destinationSessionID,
                meetingID: original.first.id,
                options: options,
                dbQueue: destination.database.dbQueue,
                workspaceURL: destination.workspaceURL
            )
            await viewModel.batch.handleBatchTranscriptionUpdate(.init(
                meetingId: original.first.id,
                state: .completed(sessionId: originalSessionID)
            ))
            await viewModel.batch.handleBatchTranscriptionUpdate(.init(
                meetingId: original.first.id,
                state: .completed(sessionId: destinationSessionID)
            ))

            runner.complete(meetingID: original.first.id, title: "Manual")
            try await runner.waitForCallCount(2)
            runner.complete(meetingID: original.first.id, title: "Original context")
            try await runner.waitForCallCount(3)

            #expect(try original.summary(for: original.first.id)?.loadDocument().title == "Original context")
            #expect(try destination.summary(for: original.first.id) == nil)

            runner.complete(meetingID: original.first.id, title: "Destination context")
            #expect(await waitUntil { !viewModel.summaries.isSummaryGenerating(meetingId: original.first.id) })
            #expect(try original.summary(for: original.first.id)?.loadDocument().title == "Original context")
            #expect(try destination.summary(for: original.first.id)?.loadDocument().title == "Destination context")
        }

        @Test
        func automaticOptionsFollowTheirPersistenceContextAcrossQueuedRequests() async throws {
            let original = try SummaryGenerationFixture()
            let destination = try SummaryGenerationFixture()
            defer {
                original.removeFiles()
                destination.removeFiles()
            }
            try destination.insertMeeting(
                id: original.first.id,
                name: "Moved",
                transcript: "moved transcript"
            )
            let destinationMeeting = try #require(
                try MeetingReadStore(database: destination.database.dbQueue).fetchMeeting(id: original.first.id)
            )
            let runner = BlockingSummaryRunner()
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: runner.run
            )
            let eventOptions = SummaryGenerationOptions(
                exportOptions: SummaryExportOptions(exportsToWorkspace: true),
                detailLevel: .eventSession
            )
            let sameContextOptions = SummaryGenerationOptions(
                exportOptions: SummaryExportOptions(exportsToWorkspace: false),
                detailLevel: .concise
            )
            let otherContextOptions = SummaryGenerationOptions(
                exportOptions: SummaryExportOptions(exportsToWorkspace: false),
                detailLevel: .concise
            )
            let activeSessionID = try original.insertRecordingSession(for: original.first, offset: 0)
            viewModel.registerPendingBatchSummaryForTesting(
                sessionID: activeSessionID,
                meetingID: original.first.id,
                options: eventOptions,
                dbQueue: original.database.dbQueue,
                workspaceURL: original.workspaceURL
            )
            await viewModel.batch.handleBatchTranscriptionUpdate(.init(
                meetingId: original.first.id,
                state: .completed(sessionId: activeSessionID)
            ))
            try await runner.waitForCallCount(1)

            let otherContextSessionID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000001"))
            let sameContextSessionID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000002"))
            let otherMeetingSessionID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000003"))
            let failedSessionID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000004"))
            _ = try destination.insertRecordingSession(
                for: destinationMeeting,
                id: otherContextSessionID,
                offset: 0
            )
            _ = try original.insertRecordingSession(
                for: original.first,
                id: sameContextSessionID,
                offset: 60
            )
            _ = try original.insertRecordingSession(
                for: original.second,
                id: otherMeetingSessionID,
                offset: 0
            )
            _ = try original.insertRecordingSession(
                for: original.first,
                id: failedSessionID,
                offset: 90
            )
            viewModel.registerPendingBatchSummaryForTesting(
                sessionID: otherContextSessionID,
                meetingID: original.first.id,
                options: otherContextOptions,
                dbQueue: destination.database.dbQueue,
                workspaceURL: destination.workspaceURL
            )
            let otherContextJobID = try #require(viewModel.summaries.summaryGenerationJobs.last?.id)
            viewModel.registerPendingBatchSummaryForTesting(
                sessionID: sameContextSessionID,
                meetingID: original.first.id,
                options: sameContextOptions,
                dbQueue: original.database.dbQueue,
                workspaceURL: original.workspaceURL
            )
            let sameContextJobID = try #require(viewModel.summaries.summaryGenerationJobs.last?.id)
            viewModel.registerPendingBatchSummaryForTesting(
                sessionID: otherMeetingSessionID,
                meetingID: original.second.id,
                options: otherContextOptions,
                dbQueue: original.database.dbQueue,
                workspaceURL: original.workspaceURL
            )
            let otherMeetingJobID = try #require(viewModel.summaries.summaryGenerationJobs.last?.id)
            viewModel.registerPendingBatchSummaryForTesting(
                sessionID: failedSessionID,
                meetingID: original.first.id,
                options: otherContextOptions,
                dbQueue: original.database.dbQueue,
                workspaceURL: original.workspaceURL
            )
            let failedJobID = try #require(viewModel.summaries.summaryGenerationJobs.last?.id)
            await viewModel.batch.handleBatchTranscriptionUpdate(.init(
                meetingId: original.first.id,
                state: .failed(sessionId: failedSessionID, message: "speech failed")
            ))
            await viewModel.batch.handleBatchTranscriptionUpdate(.init(
                meetingId: original.first.id,
                state: .completed(sessionId: otherContextSessionID)
            ))

            runner.complete(meetingID: original.first.id, title: "First context")
            try await runner.waitForCallCount(2)
            let failedJob = try #require(viewModel.summaries.summaryGenerationJobs.first { $0.id == failedJobID })
            #expect(failedJob.isFinished)
            #expect(failedJob.progress.workspaceExport.isSkipped)
            #expect(runner.calls[1].settings.detailLevelInstruction == SummaryDetailLevel.concise.instruction)
            try #require(await waitUntil {
                viewModel.summaries.summaryGenerationJobs.contains { job in
                    guard job.id == otherContextJobID else { return false }
                    if case .running = job.progress.summaryGeneration { return true }
                    return false
                }
            })
            let otherContextJob = try #require(viewModel.summaries.summaryGenerationJobs.first { $0.id == otherContextJobID })
            #expect(otherContextJob.progress.workspaceExport.isSkipped)

            await viewModel.batch.handleBatchTranscriptionUpdate(.init(
                meetingId: original.first.id,
                state: .completed(sessionId: sameContextSessionID)
            ))

            runner.fail(meetingID: original.first.id)
            try await runner.waitForCallCount(3)
            #expect(runner.calls[2].settings.detailLevelInstruction == SummaryDetailLevel.eventSession.instruction)
            try #require(await waitUntil {
                viewModel.summaries.summaryGenerationJobs.contains { job in
                    guard job.id == sameContextJobID else { return false }
                    if case .running = job.progress.summaryGeneration { return true }
                    return false
                }
            })
            let sameContextJob = try #require(viewModel.summaries.summaryGenerationJobs.first { $0.id == sameContextJobID })
            #expect(!sameContextJob.progress.workspaceExport.isSkipped)
            runner.fail(meetingID: original.first.id)
            #expect(await waitUntil { !viewModel.summaries.isSummaryGenerating(meetingId: original.first.id) })

            await viewModel.batch.handleBatchTranscriptionUpdate(.init(
                meetingId: original.second.id,
                state: .completed(sessionId: otherMeetingSessionID)
            ))
            try await runner.waitForCallCount(4)
            #expect(runner.calls[3].settings.detailLevelInstruction == SummaryDetailLevel.concise.instruction)
            try #require(await waitUntil {
                viewModel.summaries.summaryGenerationJobs.contains { job in
                    guard job.id == otherMeetingJobID else { return false }
                    if case .running = job.progress.summaryGeneration { return true }
                    return false
                }
            })
            let otherMeetingJob = try #require(viewModel.summaries.summaryGenerationJobs.first { $0.id == otherMeetingJobID })
            #expect(otherMeetingJob.progress.workspaceExport.isSkipped)
            runner.fail(meetingID: original.second.id)
            #expect(await waitUntil { !viewModel.summaries.isSummaryGenerating(meetingId: original.second.id) })
        }

        @Test
        func completedBatchWithoutSummaryRequestDoesNotRetainSessionID() async {
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )

            await viewModel.batch.handleBatchTranscriptionUpdate(.init(
                meetingId: .v7(),
                state: .completed(sessionId: .v7())
            ))

            #expect(viewModel.completedBatchSummarySessionCountForTesting == 0)
        }

        @Test
        func automaticSummaryWaitsUntilScreenshotDeletionFinishes() async throws {
            let fixture = try SummaryGenerationFixture()
            defer { fixture.removeFiles() }
            let runner = BlockingSummaryRunner()
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: runner.run
            )
            let sessionID = UUID.v7()
            let options = SummaryGenerationOptions(
                exportOptions: SummaryExportOptions(exportsToWorkspace: false)
            )
            viewModel.registerPendingBatchSummaryForTesting(
                sessionID: sessionID,
                meetingID: fixture.first.id,
                options: options,
                dbQueue: fixture.database.dataStore,
                workspaceURL: fixture.workspaceURL
            )
            viewModel.setScreenshotDeletionInProgressForTesting(true)

            await viewModel.batch.handleBatchTranscriptionUpdate(.init(
                meetingId: fixture.first.id,
                state: .completed(sessionId: sessionID)
            ))

            #expect(runner.calls.isEmpty)
            #expect(viewModel.completedBatchSummarySessionCountForTesting == 1)

            viewModel.setScreenshotDeletionInProgressForTesting(false)
            try await runner.waitForCallCount(1)
            runner.complete(meetingID: fixture.first.id, title: "After deletion")
            #expect(await waitUntil { !viewModel.summaries.isSummaryGenerating(meetingId: fixture.first.id) })
            #expect(try fixture.summary(for: fixture.first.id)?.loadDocument().title == "After deletion")
        }

        @Test
        func automaticSummaryPreservesMergedOptionsWhileScreenshotDeletionDefersNextRequest() async throws {
            let fixture = try SummaryGenerationFixture()
            defer { fixture.removeFiles() }
            let runner = BlockingSummaryRunner()
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: runner.run
            )
            let firstSessionID = try fixture.insertRecordingSession(for: fixture.first, offset: 0)
            let secondSessionID = try fixture.insertRecordingSession(for: fixture.first, offset: 60)

            viewModel.registerPendingBatchSummaryForTesting(
                sessionID: firstSessionID,
                meetingID: fixture.first.id,
                options: SummaryGenerationOptions(
                    exportOptions: SummaryExportOptions(exportsToWorkspace: true),
                    detailLevel: .eventSession
                ),
                dbQueue: fixture.database.dataStore,
                workspaceURL: fixture.workspaceURL
            )
            await viewModel.batch.handleBatchTranscriptionUpdate(.init(
                meetingId: fixture.first.id,
                state: .completed(sessionId: firstSessionID)
            ))
            try await runner.waitForCallCount(1)

            viewModel.registerPendingBatchSummaryForTesting(
                sessionID: secondSessionID,
                meetingID: fixture.first.id,
                options: SummaryGenerationOptions(
                    exportOptions: SummaryExportOptions(exportsToWorkspace: false),
                    detailLevel: .concise
                ),
                dbQueue: fixture.database.dataStore,
                workspaceURL: fixture.workspaceURL
            )
            await viewModel.batch.handleBatchTranscriptionUpdate(.init(
                meetingId: fixture.first.id,
                state: .completed(sessionId: secondSessionID)
            ))

            viewModel.setScreenshotDeletionInProgressForTesting(true)
            runner.complete(meetingID: fixture.first.id, title: "First automatic")
            #expect(await waitUntil { !viewModel.summaries.isSummaryGenerating(meetingId: fixture.first.id) })
            #expect(runner.calls.count == 1)

            viewModel.setScreenshotDeletionInProgressForTesting(false)
            try await runner.waitForCallCount(2)
            #expect(runner.calls[1].settings.detailLevelInstruction == SummaryDetailLevel.eventSession.instruction)
            #expect(await waitUntil {
                viewModel.summaries.summaryGenerationJobs.contains {
                    if case .running = $0.progress.summaryGeneration { true } else { false }
                }
            })
            let job = try #require(viewModel.summaries.summaryGenerationJobs.first {
                if case .running = $0.progress.summaryGeneration { true } else { false }
            })
            #expect(!job.progress.workspaceExport.isSkipped)
            runner.fail(meetingID: fixture.first.id)
            #expect(await waitUntil { !viewModel.summaries.isSummaryGenerating(meetingId: fixture.first.id) })
        }

        @Test
        func backgroundPreparationFailureCreatesDismissibleJob() async throws {
            let fixture = try SummaryGenerationFixture()
            defer { fixture.removeFiles() }
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            let missingMeetingID = UUID.v7()
            let sessionID = UUID.v7()
            viewModel.registerPendingBatchSummaryForTesting(
                sessionID: sessionID,
                meetingID: missingMeetingID,
                options: SummaryGenerationOptions(
                    exportOptions: SummaryExportOptions(exportsToWorkspace: false)
                ),
                dbQueue: fixture.database.dataStore,
                workspaceURL: fixture.workspaceURL
            )

            await viewModel.batch.handleBatchTranscriptionUpdate(.init(
                meetingId: missingMeetingID,
                state: .completed(sessionId: sessionID)
            ))

            let failedJob = try #require(viewModel.summaries.summaryGenerationJobs.first)
            await failedJob.task?.value
            #expect(failedJob.meetingId == missingMeetingID)
            #expect(failedJob.hasFailure)
            #expect(failedJob.isFinished)
            viewModel.summaries.dismissSummaryGenerationJob(failedJob.id)
            #expect(viewModel.summaries.summaryGenerationJobs.isEmpty)
        }

        @Test
        func batchConfirmationKeepsOriginalDatabaseAndWorkspaceAfterNavigation() async throws {
            let original = try SummaryGenerationFixture()
            let destination = try SummaryGenerationFixture()
            defer {
                original.removeFiles()
                destination.removeFiles()
            }
            let runner = BlockingSummaryRunner()
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: runner.run
            )
            let project = try original.insertProject(name: "Original Project", description: "Original context")
            let options = SummaryGenerationOptions(
                exportOptions: SummaryExportOptions(exportsToWorkspace: false)
            )
            await original.select(original.first, in: viewModel, note: "original")
            let sessionID = try original.insertRecordingSession(for: original.first, offset: 0)
            try await original.database.dbQueue.write { db in
                var workspace = try #require(try WorkspaceRecord.fetchOne(db, key: original.workspace.id))
                workspace.generationSettings.processing.location = .remote
                try workspace.update(db)
            }
            await viewModel.batch.presentBatchTranscriptionConfirmation(
                sessionId: sessionID,
                meetingId: original.first.id,
                dbQueue: original.database.dbQueue
            )

            await destination.select(destination.first, in: viewModel, note: "destination")
            let confirmation = try #require(viewModel.batch.pendingBatchTranscriptionConfirmation)
            try await original.database.dbQueue.write { db in
                var workspace = try #require(try WorkspaceRecord.fetchOne(db, key: original.workspace.id))
                workspace.generationSettings.processing.location = .local
                try workspace.update(db)
            }
            let projectSelection = confirmation.projectSelection
            #expect(projectSelection.projects.map(\.id) == [project.id])
            #expect(projectSelection.selectedProjectId == nil)
            #expect(projectSelection.errorMessage == nil)

            #expect(await viewModel.batch.assignPendingBatchTranscriptionProject(.v7()) != nil)
            #expect(try original.projectId(for: original.first.id) == nil)
            #expect(await viewModel.batch.assignPendingBatchTranscriptionProject(project.id) == nil)
            #expect(try original.projectId(for: original.first.id) == project.id)
            #expect(viewModel.details.currentMeetingId == destination.first.id)
            #expect(viewModel.details.currentProjectId == nil)

            viewModel.confirmPendingBatchSummaryForTesting(
                sessionID: sessionID,
                meetingID: original.first.id,
                options: options
            )
            await viewModel.batch.handleBatchTranscriptionUpdate(.init(
                meetingId: original.first.id,
                state: .completed(sessionId: sessionID)
            ))
            try await runner.waitForCallCount(1)

            #expect(runner.calls[0].meetingID == original.first.id)
            #expect(runner.calls[0].projectName == project.path)
            #expect(runner.calls[0].projectDescription == project.description)
            runner.complete(meetingID: original.first.id, title: "Original summary")
            #expect(await waitUntil { !viewModel.summaries.isSummaryGenerating(meetingId: original.first.id) })
            #expect(try original.summary(for: original.first.id) != nil)
            #expect(try destination.summary(for: original.first.id) == nil)
            #expect(viewModel.details.currentMeetingId == destination.first.id)
            #expect(viewModel.summaries.currentSummaryDocument == nil)
        }

        @Test(arguments: [false, true], [false, true])
        func durableRecordingJobsRemainSeparateAndDrainAfterAnActiveSummary(restoring: Bool, cancelSecond: Bool) async throws {
            let fixture = try SummaryGenerationFixture()
            defer { fixture.removeFiles() }
            let runner = BlockingSummaryRunner()
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: runner.run
            )
            let options = SummaryGenerationOptions(exportOptions: .init(exportsToWorkspace: false), detailLevel: .concise)
            await fixture.select(fixture.first, in: viewModel, note: "note")
            #expect(viewModel.summaries.triggerManualSummary(options: .init(exportOptions: options.exportOptions, detailLevel: .max)))
            try #require(await waitUntil { runner.calls.count == 1 })
            var sessionIDs: [UUID] = []
            for offset in [0.0, 60.0] {
                let sessionID = try fixture.insertRecordingSession(for: fixture.first, offset: offset)
                sessionIDs.append(sessionID)
                let processing = RecordingProcessing(
                    id: .v7(), automatic: true, liveDraft: false, localeIdentifier: "en_US",
                    method: .transcript, options: options, generationSettings: .current(detailLevel: .concise),
                    workspaceSettings: nil, sessionIDs: [sessionID], stage: .transcribing
                )
                try await fixture.database.dbQueue.write { db in try processing.save(sessionID: sessionID, in: db) }
                if !restoring {
                    viewModel.registerPendingBatchSummaryForTesting(
                        sessionID: sessionID, meetingID: fixture.first.id, options: options,
                        dbQueue: fixture.database.dataStore, workspaceURL: fixture.workspaceURL,
                        generationSettings: processing.generationSettings, processing: processing
                    )
                    await viewModel.batch.handleBatchTranscriptionUpdate(.init(meetingId: fixture.first.id, state: .completed(sessionId: sessionID)))
                }
            }
            if restoring { try await viewModel.restoreRecordingProcessingForTesting(dbQueue: fixture.database.dataStore) }
            #expect(runner.calls.count == 1)
            if cancelSecond {
                let cancelledJob = try #require(viewModel.summaries.summaryGenerationJobs.first { $0.recordingSessionID == sessionIDs.last })
                let cancel = try #require(cancelledJob.cancel)
                cancel()
                try #require(await waitUntil { cancelledJob.isCancelled })
            }
            runner.complete(meetingID: fixture.first.id, title: "Manual")
            try #require(await waitUntil { runner.calls.count == 2 })
            runner.complete(meetingID: fixture.first.id, title: "First recording")
            if !cancelSecond {
                try #require(await waitUntil { runner.calls.count == 3 })
                runner.complete(meetingID: fixture.first.id, title: "Second recording")
            }
            try #require(await waitUntil { !viewModel.summaries.isSummaryGenerating(meetingId: fixture.first.id) })
            #expect(runner.calls.dropFirst().allSatisfy { $0.settings.detailLevelInstruction == SummaryDetailLevel.concise.instruction })
            for sessionID in sessionIDs {
                #expect(try await fixture.database.dbQueue.read { db in
                    try RecordingProcessing.load(sessionID: sessionID, in: db)?.stage
                } == (cancelSecond && sessionID == sessionIDs.last ? .cancelled : .succeeded))
            }
            let restored = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: runner.run
            )
            try await restored.restoreRecordingProcessingForTesting(dbQueue: fixture.database.dataStore)
            #expect(restored.summaries.summaryGenerationJobs.count == (cancelSecond ? 1 : 0))
            let allCancelled = restored.summaries.summaryGenerationJobs.allSatisfy(\.isCancelled)
            #expect(allCancelled)
            #expect(runner.calls.count == (cancelSecond ? 2 : 3))
        }

        private func waitUntil(condition: @escaping @MainActor () -> Bool) async -> Bool {
            await pollUntil { condition() }
        }

    }

#endif
