import DahliaAI
import DahliaRecordingWorkflow
import Foundation
import GRDB
@testable import DahliaDomain
@testable import DahliaFoundation
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    @MainActor
    struct CaptionViewModelSummaryTelemetryTests {
        @Test
        func successfulManualSummaryEmitsOneStartAndOneCompletion() async throws {
            let fixture = try SummaryGenerationFixture()
            defer { fixture.removeFiles() }
            var events: [UsageTelemetryEvent] = []
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: { input in
                    .init(
                        document: SummaryDocument(title: "Generated", sections: []),
                        fileName: "summary.md",
                        markdown: input.transcriptText
                    )
                },
                usageTelemetryReporter: { events.append($0) }
            )
            let options = SummaryGenerationOptions(
                exportOptions: .init(exportsToWorkspace: false)
            )

            await fixture.select(fixture.first, in: viewModel, note: "note")
            #expect(await waitUntil { viewModel.summaries.canGenerateSummary })
            #expect(viewModel.summaries.triggerManualSummary(options: options))
            #expect(await waitUntil { !viewModel.summaries.isSummaryGenerating(meetingId: fixture.first.id) })
            #expect(events == [
                .summary(.started, trigger: .manual),
                .summary(.completed, trigger: .manual),
            ])
        }

        @Test
        func persistenceFailureDoesNotStartWorkspaceExport() async throws {
            let fixture = try SummaryGenerationFixture()
            defer { fixture.removeFiles() }
            let runner = BlockingSummaryRunner()
            var events: [UsageTelemetryEvent] = []
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: runner.run,
                usageTelemetryReporter: { events.append($0) }
            )
            let options = SummaryGenerationOptions(
                exportOptions: .init(exportsToWorkspace: true)
            )

            await fixture.select(fixture.first, in: viewModel, note: "note")
            #expect(await waitUntil { viewModel.summaries.canGenerateSummary })
            #expect(viewModel.summaries.triggerManualSummary(options: options))
            try await runner.waitForCallCount(1)
            try await fixture.database.dbQueue.write { db in
                try db.execute(sql: "DROP TABLE summaries")
            }
            runner.complete(meetingID: fixture.first.id, title: "Generated")
            #expect(await waitUntil { !viewModel.summaries.isSummaryGenerating(meetingId: fixture.first.id) })

            #expect(events == [
                .summary(.started, trigger: .manual),
                .summary(.failed(.generation), trigger: .manual),
            ])
        }

        @Test
        func cancelledRetranscriptionClearsPendingFlowAndAllowsFreshTelemetry() async throws {
            let batch = try BatchAudioTestFixture(
                name: "cancelled-retranscription-telemetry",
                endedAt: .now,
                batchCompletedAt: .now
            )
            defer { batch.removeFiles() }
            try await batch.recordMicrophoneAudio()
            let processing = RecordingProcessing(
                id: .v7(),
                automatic: true,
                liveDraft: false,
                localeIdentifier: "en_US",
                method: .transcript,
                options: .manual,
                generationSettings: .current(detailLevel: .standard),
                workspaceSettings: nil,
                sessionIDs: [batch.session.id],
                stage: .transcribing,
                transcriptionOnly: true
            )
            _ = try await BatchTranscriptionConfirmationService.confirmRetranscription(
                sessionIds: [batch.session.id],
                processing: processing,
                processingSessionID: batch.session.id,
                languageSelection: .manual(localeIdentifier: "en_US"),
                automaticLanguageCandidates: nil,
                dbQueue: batch.database.dbQueue
            )
            var events: [UsageTelemetryEvent] = []
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                usageTelemetryReporter: { events.append($0) }
            )
            viewModel.registerPendingBatchSummaryForTesting(
                sessionID: batch.session.id,
                meetingID: batch.meeting.id,
                options: .manual,
                dbQueue: batch.database.dbQueue,
                workspaceURL: batch.workspaceURL,
                processing: processing
            )
            await viewModel.batch.handleBatchTranscriptionUpdate(.init(
                meetingId: batch.meeting.id,
                state: .queued(sessionId: batch.session.id)
            ))
            let job = try #require(viewModel.summaries.summaryGenerationJobs.first)
            let cancel = try #require(job.cancel)
            cancel()
            #expect(await waitUntil { job.isCancelled })

            #expect(viewModel.pendingBatchSummaryRequestCountForTesting == 0)
            await viewModel.batch.handleBatchTranscriptionUpdate(.init(
                meetingId: batch.meeting.id,
                state: .queued(sessionId: batch.session.id)
            ))
            #expect(events == [
                .transcription(.started, mode: .batch),
                .transcription(.started, mode: .batch),
            ])
        }

        private func waitUntil(_ condition: @escaping @MainActor () -> Bool) async -> Bool {
            await pollUntil { condition() }
        }
    }
#endif
