import DahliaAI
import DahliaFoundation
import DahliaRecordingWorkflow
import DahliaStorage
import Foundation
import GRDB
@testable import DahliaDomain
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    @MainActor
    struct CaptionViewModelBatchSummaryProgressTests {
        @Test
        func failedBatchTranscriptionFinishesItsRunningTask() async throws {
            let fixture = try SummaryGenerationFixture()
            defer { fixture.removeFiles() }
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            let sessionID = UUID.v7()
            viewModel.registerPendingBatchSummaryForTesting(
                sessionID: sessionID,
                meetingID: fixture.first.id,
                options: .manual,
                dbQueue: fixture.database.dataStore,
                workspaceURL: fixture.workspaceURL
            )

            await viewModel.batch.handleBatchTranscriptionUpdate(.init(
                meetingId: fixture.first.id,
                state: .failed(sessionId: sessionID, message: "speech failed")
            ))

            let job = try #require(viewModel.summaries.summaryGenerationJobs.first)
            #expect(job.progress.transcription.failureMessage == "speech failed")
            #expect(job.progress.summaryGeneration.isSkipped)
            #expect(job.isFinished)
        }

        @Test
        func batchSummaryTracksEveryConfirmedSessionAndPreservesAnEarlierFailure() async throws {
            let fixture = try SummaryGenerationFixture()
            defer { fixture.removeFiles() }
            let runner = BlockingSummaryRunner()
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: runner.run
            )
            let firstSessionID = UUID.v7()
            let secondSessionID = UUID.v7()
            viewModel.registerPendingBatchSummaryForTesting(
                sessionID: secondSessionID,
                meetingID: fixture.first.id,
                options: .manual,
                dbQueue: fixture.database.dataStore,
                workspaceURL: fixture.workspaceURL
            )
            viewModel.registerConfirmedBatchSummarySessionsForTesting(
                anchorSessionID: secondSessionID,
                sessionIDs: [firstSessionID, secondSessionID]
            )
            let job = try #require(viewModel.summaries.summaryGenerationJobs.first)

            await viewModel.batch.handleBatchTranscriptionUpdate(.init(
                meetingId: fixture.first.id,
                state: .running(
                    sessionId: firstSessionID,
                    progress: BatchTranscriptionProgress(completedFileCount: 1, totalFileCount: 2)
                )
            ))
            #expect(job.progress.transcriptionProgress == 0.25)

            await viewModel.batch.handleBatchTranscriptionUpdate(.init(
                meetingId: fixture.first.id,
                state: .failed(sessionId: firstSessionID, message: "first failed")
            ))
            await viewModel.batch.handleBatchTranscriptionUpdate(.init(
                meetingId: fixture.first.id,
                state: .completed(sessionId: secondSessionID)
            ))

            #expect(job.progress.transcription.failureMessage == "first failed")
            #expect(job.isFinished)
            #expect(runner.calls.isEmpty)
        }

        @Test
        func batchSummaryWaitsForEveryConfirmedSession() async throws {
            let fixture = try SummaryGenerationFixture()
            defer { fixture.removeFiles() }
            let runner = BlockingSummaryRunner()
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: runner.run
            )
            let firstSessionID = UUID.v7()
            let secondSessionID = UUID.v7()
            viewModel.registerPendingBatchSummaryForTesting(
                sessionID: secondSessionID,
                meetingID: fixture.first.id,
                options: .manual,
                dbQueue: fixture.database.dataStore,
                workspaceURL: fixture.workspaceURL
            )
            viewModel.registerConfirmedBatchSummarySessionsForTesting(
                anchorSessionID: secondSessionID,
                sessionIDs: [firstSessionID, secondSessionID]
            )
            let job = try #require(viewModel.summaries.summaryGenerationJobs.first)

            await viewModel.batch.handleBatchTranscriptionUpdate(.init(
                meetingId: fixture.first.id,
                state: .completed(sessionId: firstSessionID)
            ))
            #expect(job.progress.transcriptionProgress == 0.5)
            #expect(runner.calls.isEmpty)

            await viewModel.batch.handleBatchTranscriptionUpdate(.init(
                meetingId: fixture.first.id,
                state: .running(
                    sessionId: secondSessionID,
                    progress: BatchTranscriptionProgress(completedFileCount: 1, totalFileCount: 2)
                )
            ))
            #expect(job.progress.transcriptionProgress == 0.75)
            #expect(runner.calls.isEmpty)

            await viewModel.batch.handleBatchTranscriptionUpdate(.init(
                meetingId: fixture.first.id,
                state: .completed(sessionId: secondSessionID)
            ))
            try await runner.waitForCallCount(1)

            #expect(job.progress.transcription.isTerminal)
            #expect(!job.progress.transcription.isFailed)
            #expect(!job.progress.transcription.isSkipped)
            #expect(job.progress.transcriptionProgress == nil)
            runner.complete(meetingID: fixture.first.id, title: "Summary")
            #expect(await waitUntil { !viewModel.summaries.isSummaryGenerating(meetingId: fixture.first.id) })
        }

        @Test(arguments: [false, true])
        func failureWithoutPersistedProcessingCanBeDismissed(deletesMeeting: Bool) async throws {
            let fixture = try SummaryGenerationFixture()
            defer { fixture.removeFiles() }
            let sessionID = try fixture.insertRecordingSession(for: fixture.first, offset: 0)
            let processing = RecordingProcessing(
                id: .v7(), automatic: true, liveDraft: false, localeIdentifier: "en_US", method: .transcript,
                options: .manual, generationSettings: .current(), workspaceSettings: nil,
                sessionIDs: [sessionID], stage: .failed, error: "Original failure"
            )
            let dbQueue = fixture.database.dbQueue
            try await dbQueue.write { db in try processing.save(sessionID: sessionID, in: db) }
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            try await viewModel.restoreRecordingProcessingForTesting(dbQueue: dbQueue)
            try #require(viewModel.summaries.summaryGenerationJobs.first?.hasFailure == true)
            if deletesMeeting {
                try await MeetingDeletionStore(database: dbQueue).deleteMeetings(
                    ids: [fixture.first.id], managedRootURL: fixture.workspaceURL
                )
            } else {
                try await dbQueue.write { db in
                    try db.execute(sql: "UPDATE recording_sessions SET processingJSON = NULL WHERE id = ?", arguments: [sessionID])
                }
            }
            #expect(try await dbQueue.read { db in try RecordingSessionRecord.exists(db, key: sessionID) } == !deletesMeeting)

            viewModel.summaries.dismissSummaryGenerationJob(processing.id)
            try #require(await pollUntil { viewModel.summaries.summaryGenerationJobs.isEmpty })
            #expect(viewModel.errorMessage == nil)
        }

        private func waitUntil(
            attempts: Int = 10000,
            condition: @escaping @MainActor () -> Bool
        ) async -> Bool {
            for _ in 0 ..< attempts {
                if condition() { return true }
                await Task.yield()
            }
            return condition()
        }
    }
#endif
