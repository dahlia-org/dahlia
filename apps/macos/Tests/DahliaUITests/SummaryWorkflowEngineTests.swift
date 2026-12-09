import DahliaFoundation
import DahliaRecordingWorkflow
import DahliaStorage
import Foundation
import GRDB
@testable import Dahlia
@testable import DahliaAI
@testable import DahliaDomain
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    struct SummaryWorkflowEngineTests {
        @Test(arguments: [false, true])
        func recoveryGeneratesOrReusesAndExportsWithoutAViewModel(hasSavedGeneration: Bool) async throws {
            let fixture = try BatchAudioTestFixture(name: "HeadlessSummaryWorkflow", endedAt: .now, batchCompletedAt: .now)
            defer { fixture.removeFiles() }
            try FileManager.default.createDirectory(at: fixture.workspaceURL, withIntermediateDirectories: true)
            let saved = GeneratedSummary(document: SummaryDocument(title: "Recovered", sections: []), fileName: "recovered.md", markdown: "stale")
            var settings = request(fixture).generationSettings
            settings.workspaceID = fixture.meeting.workspaceId
            var processing = RecordingProcessing(
                id: .v7(), automatic: true, liveDraft: false, localeIdentifier: "en_US", method: .transcript,
                options: request(fixture).options, generationSettings: settings, stage: hasSavedGeneration ? .saving : .summarizing
            )
            processing.generatedSummary = hasSavedGeneration ? saved : nil
            let captured = processing
            try await fixture.database.dbQueue.write { db in
                try captured.save(sessionID: fixture.session.id, in: db)
                try TranscriptContent(
                    from: TranscriptSegment(startTime: fixture.now, text: "Saved transcript", isConfirmed: true, audioSource: "mic"),
                    meetingId: fixture.meeting.id
                ).insert(db)
            }
            let (submissions, accepted) = AsyncStream.makeStream(of: Task<Void, any Error>.self)
            defer { accepted.finish() }
            let workflow = SummaryWorkflowCoordinator(
                coreScriptURL: ResourceLocator.application.url(forResource: "document-core", withExtension: "global.js"),
                generate: { input in
                    #expect(!summaryRunnerIsOnMainThread())
                    #expect(!hasSavedGeneration)
                    #expect(input.transcriptText.contains("Saved transcript"))
                    #expect(input.generationSettings.workspaceID == fixture.meeting.workspaceId)
                    return GeneratedSummary(document: saved.document, fileName: saved.fileName, markdown: "# Recovered\n")
                }
            )
            let executor = PostRecordingSummaryExecutor(database: fixture.database.dataStore, workflow: workflow, observe: { _, _, execution, _ in
                accepted.yield(execution)
            })
            let pipeline = PostRecordingPipeline(
                persistence: PostRecordingRecoveryStore(database: fixture.database.dbQueue),
                summaryTrigger: executor
            )
            try await pipeline.recoverOnLaunch(onUnreadable: { _ in Issue.record("Unexpected invalid processing") })
            var iterator = submissions.makeAsyncIterator()
            let execution = try #require(await iterator.next())
            try await execution.value
            let summary = try await fixture.database.dbQueue.read { db in
                try SummaryContent.fetchOne(db, key: fixture.meeting.id)?.loadDocument()
            }
            #expect(summary?.title == "Recovered")
            let storedPath = try #require(try await fixture.database.dbQueue.read { db in
                try SummaryExportRecord.fetchOne(meetingId: fixture.meeting.id, type: .workspace, in: db)?.workspaceRelativePath
            })
            let markdown = try String(contentsOf: fixture.workspaceURL.appending(path: storedPath), encoding: .utf8)
            #expect(markdown.contains("Recovered"))
            #expect(markdown != "stale")
            #expect(try await fixture.database.dbQueue.read { db in
                try RecordingProcessing.load(sessionID: fixture.session.id, in: db)?.stage
            } == .succeeded)
        }

        @Test
        func cancellationAfterSummaryCommitDoesNotBecomeAnExportFailure() async throws {
            let fixture = try BatchAudioTestFixture(name: "CancelledSummaryExport", endedAt: .now, batchCompletedAt: .now)
            defer { fixture.removeFiles() }
            let engine = SummaryWorkflowEngine(coreScriptURL: ResourceLocator.application.url(
                forResource: "document-core",
                withExtension: "global.js"
            )) { _ in
                throw CancellationError()
            }
            let execution = Task {
                try await engine.run(
                    request: request(fixture), summaryInput: .init(segments: [], text: "Saved transcript"),
                    expectation: expectation(fixture),
                    savedResult: GeneratedSummary(document: .init(title: "Committed", sections: []), fileName: "saved.md", markdown: "saved")
                ) { event in
                    if case .saved = event { withUnsafeCurrentTask { $0?.cancel() } }
                    if case .exportFailed = event { Issue.record("Cancellation must preserve resumable export state") }
                }
            }
            await #expect(throws: CancellationError.self) { try await execution.value }
            #expect(try await fixture.database.dbQueue.read { db in
                try SummaryContent.fetchOne(db, key: fixture.meeting.id)?.loadDocument().title
            } == "Committed")
        }

        @Test
        func durableSaveAndExportFinishBeforeStageEventsAreConsumed() async throws {
            let fixture = try BatchAudioTestFixture(name: "UnobservedSummaryStages", endedAt: .now, batchCompletedAt: .now)
            defer { fixture.removeFiles() }
            try FileManager.default.createDirectory(at: fixture.workspaceURL, withIntermediateDirectories: true)
            let engine = SummaryWorkflowEngine(coreScriptURL: ResourceLocator.application.url(
                forResource: "document-core",
                withExtension: "global.js"
            )) { _ in
                throw CancellationError()
            }
            let (events, continuation) = AsyncStream.makeStream(of: String.self, bufferingPolicy: .bufferingNewest(8))
            let failure = try await engine.run(
                request: request(fixture), summaryInput: .init(segments: [], text: "Saved transcript"),
                expectation: expectation(fixture),
                savedResult: GeneratedSummary(document: .init(title: "Saved without UI", sections: []), fileName: "saved.md", markdown: "stale")
            ) { event in
                #expect(!Thread.isMainThread)
                let stage = switch event {
                case .generating: "generating"
                case .saving: "saving"
                case .saved: "saved"
                case .exporting: "exporting"
                case .exported: "exported"
                case .exportFailed: "failed"
                case .exportSkipped: "skipped"
                }
                continuation.yield(stage)
            }
            continuation.finish()
            #expect(failure == nil)
            #expect(try await fixture.database.dbQueue.read { db in
                try SummaryContent.fetchOne(db, key: fixture.meeting.id)?.loadDocument().title
            } == "Saved without UI")
            var received: [String] = []
            for await event in events {
                received.append(event)
            }
            #expect(received == ["generating", "saving", "saved", "exporting", "exported"])
        }

        @Test
        func changedSummaryCannotBeReplacedByASavedGeneration() async throws {
            let fixture = try BatchAudioTestFixture(name: "HeadlessStaleSummary", endedAt: .now, batchCompletedAt: .now)
            defer { fixture.removeFiles() }
            let expectation = try await self.expectation(fixture)
            let edited = SummaryDocument(title: "User edit", sections: [])
            try MeetingWriteStore(database: fixture.database.dbQueue).applyGeneratedSummary(
                toMeetingId: fixture.meeting.id, document: edited, tags: []
            )
            let engine = SummaryWorkflowEngine(coreScriptURL: ResourceLocator.application.url(
                forResource: "document-core",
                withExtension: "global.js"
            )) { _ in
                throw CancellationError()
            }
            await #expect(throws: TextContentError.changed) {
                try await engine.run(
                    request: request(fixture), summaryInput: .init(segments: [], text: "Saved transcript"),
                    expectation: expectation,
                    savedResult: GeneratedSummary(document: .init(title: "Stale generation", sections: []), fileName: "stale.md", markdown: "stale")
                )
            }
            #expect(try await fixture.database.dbQueue.read { db in
                try SummaryContent.fetchOne(db, key: fixture.meeting.id)?.loadDocument().title
            } == "User edit")
            #expect(!FileManager.default.fileExists(atPath: fixture.workspaceURL.appending(path: "stale.md").path))
        }

        private func expectation(_ fixture: BatchAudioTestFixture) async throws -> SummaryGenerationExpectation {
            try await fixture.database.dbQueue.read { db in
                try SummaryGenerationExpectation(
                    summaryDocument: SummaryBodyRecord.fetchOne(db, key: fixture.meeting.id)?.document,
                    transcriptID: TranscriptRecord.current(fixture.meeting.id, in: db)?.id
                )
            }
        }

        private func request(_ fixture: BatchAudioTestFixture) -> SummaryWorkflowRequest {
            SummaryWorkflowRequest(
                meetingId: fixture.meeting.id, meetingName: fixture.meeting.name,
                dbQueue: fixture.database.dataStore, projectURL: nil, projectName: "", projectDescription: nil,
                recordingStartedAt: fixture.now, workspaceURL: fixture.workspaceURL, recordingSessions: [],
                options: .init(exportOptions: .init(exportsToWorkspace: true)),
                generationSettings: .init(
                    modelID: "saved-model",
                    reasoningEffort: "low",
                    detailLevelInstruction: "detail",
                    languageDisplayName: "English"
                ),
                retriesFailedPersistence: false, telemetryTrigger: .automaticAfterBatch
            )
        }
    }

    private func summaryRunnerIsOnMainThread() -> Bool { Thread.isMainThread }
#endif
