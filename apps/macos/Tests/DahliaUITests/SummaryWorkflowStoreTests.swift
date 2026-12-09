import DahliaAI
@testable import DahliaUI
#if canImport(Testing)
    import DahliaStorage
    import Foundation
    import GRDB
    import Testing
    @testable import DahliaDomain

    @MainActor
    struct SummaryWorkflowStoreTests {
        @Test
        func recoveredSummaryCanBeCancelledBeforeProgressObservationArrives() async throws {
            let fixture = try SummaryGenerationFixture()
            defer { fixture.removeFiles() }
            let sessionID = try fixture.insertRecordingSession(for: fixture.first, offset: 0)
            let processing = RecordingProcessing(
                id: .v7(), automatic: true, liveDraft: false, localeIdentifier: "en_US", method: .transcript,
                options: .manual, generationSettings: .current(), workspaceSettings: nil,
                sessionIDs: [sessionID], stage: .generating
            )
            try await fixture.database.dbQueue.write { db in try processing.save(sessionID: sessionID, in: db) }
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            let summary = viewModel.summaries
            let job = SummaryGenerationJob(id: processing.id, meetingId: fixture.first.id, meetingName: "Meeting")
            job.recordingSessionID = sessionID
            summary.configureRecordingProcessingActions(job: job, dbQueue: fixture.database.dataStore, workspaceURL: fixture.workspaceURL)
            summary.registerRecoveredSummary(job)
            #expect(summary.isSummaryGenerating(meetingId: fixture.first.id))
            job.cancel?()
            try #require(await pollUntil { job.isCancelled })
            #expect(!summary.isSummaryGenerating(meetingId: fixture.first.id))
            #expect(try await fixture.database.dbQueue.read { try RecordingProcessing.load(sessionID: sessionID, in: $0)?.stage } == .cancelled)
        }

    }
#endif
