import DahliaFoundation
import DahliaStorage
import Foundation
import Synchronization
@testable import Dahlia
@testable import DahliaAI
@testable import DahliaDomain
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    struct SummaryWorkflowCoordinatorTests {
        @Test(arguments: [false, true], [false, true])
        func serializesOneMeetingWithoutBlockingAnotherAndReleasesAfterFailureOrCancellation(failsFirst: Bool, cancelsQueued: Bool) async throws {
            let first = try await fixture("SerializedSummary")
            let other = try await fixture("IndependentSummary")
            defer { first.removeFiles()
                other.removeFiles()
            }
            let gate = GenerationGate(meetingID: first.meeting.id, fails: failsFirst)
            let coordinator = SummaryWorkflowCoordinator(
                coreScriptURL: ResourceLocator.application.url(forResource: "document-core", withExtension: "global.js"),
                generate: { try await gate.generate($0) }
            )
            let firstJob = Task { try await coordinator.execute(request: request(first), sessionID: nil, jobID: .v7()) }
            #expect(await pollUntil { await gate.hasStarted })
            let queuedID = UUID.v7()
            let queuedFinished = Mutex(false)
            let queued = Task {
                defer { queuedFinished.withLock { $0 = true } }
                try await coordinator.execute(request: request(first), sessionID: nil, jobID: queuedID)
            }
            #expect(await pollUntil { await coordinator.queuedJobIDsForTesting.contains(queuedID) })
            let otherFinished = Mutex(false)
            let independent = Task {
                defer { otherFinished.withLock { $0 = true } }
                try await coordinator.execute(request: request(other), sessionID: nil, jobID: .v7())
            }
            #expect(await pollUntil { otherFinished.withLock { $0 } })
            #expect(await gate.attempts == 1)
            if cancelsQueued {
                queued.cancel()
                #expect(await pollUntil { queuedFinished.withLock { $0 } })
            }
            await gate.release()
            let firstResult = await firstJob.result
            let queuedResult = await queued.result
            try await independent.value
            if failsFirst {
                if case .success = firstResult { Issue.record("The first generation should fail") }
            } else { try firstResult.get() }
            if cancelsQueued {
                if case let .failure(error) = queuedResult {
                    #expect(error is CancellationError)
                } else {
                    Issue.record("Cancelled queued work must not run")
                }
            } else { try queuedResult.get() }
            #expect(await gate.attempts == (cancelsQueued ? 1 : 2))
            let title = try await first.database.dbQueue.read { db in
                try SummaryContent.fetchOne(db, key: first.meeting.id)?.loadDocument().title
            }
            #expect(title == (cancelsQueued ? (failsFirst ? nil : "Generation 1") : "Generation 2"))
        }

        @Test(arguments: [false, true])
        func submittedWorkIsOwnedWithoutAnObserverAndShutdownPreservesRecoveryStage(stopping: Bool) async throws {
            let fixture = try await fixture("OwnedSummary")
            defer { fixture.removeFiles() }
            let jobID = UUID.v7()
            var request = request(fixture)
            request.generationSettings.workspaceID = fixture.meeting.workspaceId
            let settings = request.generationSettings
            try await fixture.database.dbQueue.write { db in
                try RecordingProcessing(
                    id: jobID, automatic: true, liveDraft: false, localeIdentifier: "en_US", method: .transcript,
                    options: .init(exportOptions: .init(exportsToWorkspace: false)), generationSettings: settings,
                    sessionIDs: [fixture.session.id], stage: .summarizing
                ).save(sessionID: fixture.session.id, in: db)
            }
            let gate = GenerationGate(meetingID: fixture.meeting.id, fails: false)
            let coordinator = SummaryWorkflowCoordinator(
                coreScriptURL: ResourceLocator.application.url(forResource: "document-core", withExtension: "global.js"),
                generate: { try await gate.generate($0) }
            )
            let submission = try await coordinator.submit(request: request, sessionID: fixture.session.id, jobID: jobID)
            #expect(submission.accepted)
            #expect(await pollUntil { await gate.hasStarted })
            let duplicate = try await coordinator.submit(request: request, sessionID: fixture.session.id, jobID: jobID)
            #expect(!duplicate.accepted)
            if stopping {
                let stopped = Task { await coordinator.stop() }
                #expect(await pollUntil { await coordinator.isStopping })
                await gate.release()
                await stopped.value
                await #expect(throws: CancellationError.self) { try await submission.execution.value }
            } else {
                await gate.release()
                try await submission.execution.value
            }
            #expect(await gate.attempts == 1)
            let saved = try await fixture.database.dbQueue.read { db in
                try (
                    RecordingProcessing.load(sessionID: fixture.session.id, in: db)?.stage,
                    SummaryContent.fetchOne(db, key: fixture.meeting.id)?.loadDocument().title
                )
            }
            #expect(saved.0 == (stopping ? .summarizing : .succeeded))
            #expect(saved.1 == (stopping ? nil : "Generation 1"))
        }

        private func fixture(_ name: String) async throws -> BatchAudioTestFixture {
            let fixture = try BatchAudioTestFixture(name: name, endedAt: .now, batchCompletedAt: .now)
            try await fixture.database.dbQueue.write { db in
                try TranscriptContent(
                    from: TranscriptSegment(startTime: fixture.now, text: "Saved transcript", isConfirmed: true, audioSource: "mic"),
                    meetingId: fixture.meeting.id
                ).insert(db)
            }
            return fixture
        }

        private func request(_ fixture: BatchAudioTestFixture) -> SummaryWorkflowRequest {
            SummaryWorkflowRequest(
                meetingId: fixture.meeting.id, meetingName: fixture.meeting.name,
                dbQueue: fixture.database.dataStore, projectURL: nil, projectName: "", projectDescription: nil,
                recordingStartedAt: fixture.now, workspaceURL: fixture.workspaceURL, recordingSessions: [],
                options: .init(exportOptions: .init(exportsToWorkspace: false)),
                generationSettings: .init(
                    modelID: "fixture",
                    reasoningEffort: "low",
                    detailLevelInstruction: "detail",
                    languageDisplayName: "English"
                ),
                retriesFailedPersistence: false, telemetryTrigger: .manual
            )
        }
    }

    private actor GenerationGate {
        let meetingID: UUID
        let fails: Bool
        private(set) var attempts = 0
        private var continuation: CheckedContinuation<Void, Never>?
        var hasStarted: Bool { continuation != nil }

        init(meetingID: UUID, fails: Bool) {
            self.meetingID = meetingID
            self.fails = fails
        }

        func generate(_ input: SummaryGenerationRunnerInput) async throws -> GeneratedSummary {
            guard input.promptContext.meetingId == meetingID else {
                return GeneratedSummary(document: .init(title: "Independent", sections: []), fileName: "other.md", markdown: "other")
            }
            attempts += 1
            let attempt = attempts
            if attempt == 1 {
                await withCheckedContinuation { continuation = $0 }
                if fails { throw CocoaError(.fileReadUnknown) }
            }
            return GeneratedSummary(document: .init(title: "Generation \(attempt)", sections: []), fileName: "summary.md", markdown: "summary")
        }

        func release() {
            continuation?.resume()
            continuation = nil
        }
    }
#endif
