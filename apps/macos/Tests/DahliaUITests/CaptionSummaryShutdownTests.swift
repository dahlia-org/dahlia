import DahliaAI
import DahliaFoundation
import Foundation
import Synchronization
@testable import DahliaDomain
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    @MainActor
    struct CaptionSummaryShutdownTests {
        @Test
        func stoppingTheProjectionCannotReplaceAResumableStageWithCancellation() async throws {
            let fixture = try SummaryGenerationFixture()
            defer { fixture.removeFiles() }
            let started = Mutex(false)
            var events: [UsageTelemetryEvent] = []
            let model = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: { _ in
                    started.withLock { $0 = true }
                    try await Task.sleep(for: .seconds(3600))
                    throw CancellationError()
                },
                usageTelemetryReporter: { events.append($0) }
            )
            let sessionID = try fixture.insertRecordingSession(for: fixture.first, offset: 0)
            let options = SummaryGenerationOptions(exportOptions: .init(exportsToWorkspace: false), detailLevel: .concise)
            let processing = RecordingProcessing(
                id: .v7(), automatic: true, liveDraft: false, localeIdentifier: "en_US",
                method: .transcript, options: options, generationSettings: .current(detailLevel: .concise),
                workspaceSettings: nil, sessionIDs: [sessionID], stage: .transcribing
            )
            try await fixture.database.dbQueue.write { try processing.save(sessionID: sessionID, in: $0) }
            model.registerPendingBatchSummaryForTesting(
                sessionID: sessionID, meetingID: fixture.first.id, options: options,
                dbQueue: fixture.database.dataStore, workspaceURL: fixture.workspaceURL,
                generationSettings: processing.generationSettings, processing: processing
            )
            await model.batch.handleBatchTranscriptionUpdate(.init(meetingId: fixture.first.id, state: .completed(sessionId: sessionID)))
            try #require(await pollUntil { started.withLock { $0 } })
            let job = try #require(model.summaries.summaryGenerationJobs.first)
            let projection = try #require(job.task)
            await model.stopSummaryWorkForTermination()
            await projection.value
            let saved = try await fixture.database.dbQueue.read { try RecordingProcessing.load(sessionID: sessionID, in: $0) }
            #expect(saved?.stage == .summarizing)
            #expect(saved?.id == processing.id)
            #expect(!events.contains { if case .summary(.completed, _) = $0 { true } else { false } })
            #expect(!job.isCancelled)
        }
    }
#endif
