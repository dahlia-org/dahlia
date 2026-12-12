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
    struct MeetingPersistenceStopTests {
        @Test(arguments: [false, true])
        func followUpWaitsForTheRecordedBatchEvenWithALiveDraft(discard: Bool) async throws {
            let end = Date.now.addingTimeInterval(-1200)
            let fixture = try BatchAudioTestFixture(name: "Follow-up", endedAt: end, duration: 30)
            let db = fixture.database.dataStore
            let directory = AgentDirectoryStore(database: db)
            let agent = AgentRecord(
                id: UUID.v7().uuidString, name: "Follow-up", directory: "follow", avatar: "mascot:E1", color: "#b3dbf4",
                createdAt: end, updatedAt: end
            )
            try await directory.insert(agent, sources: AgentTemplate.meetingFollowUp.sources + [.meetings(start: false, end: true)])
            var other = agent
            other.id = UUID.v7().uuidString
            other.directory = "ordinary"
            try await directory.insert(other, sources: [.meetings(start: false, end: true)])
            let inbox = directory.inbox(agent.id)
            try await inbox.recordMeetingEvent(fixture.session)
            #expect(try inbox.agentsWithUndecidedEvents() == [other.id])
            #expect(try inbox.inbox().events.isEmpty)
            let id = try #require(try inbox.recentEvents().first?.id)
            let draft = TranscriptContent(
                id: .v7(), meetingId: fixture.meeting.id, sessionId: fixture.session.id,
                startTime: fixture.now, text: "Draft", isConfirmed: true, audioSource: "mic"
            )
            try await db.write { try draft.insert($0) }
            #expect(try !inbox.hasUndecidedEvents())
            #expect(try inbox.inbox().events.isEmpty)
            #expect(throws: AgentInboxService.Failure.self) { try inbox.undecidedEvents([id]) }
            #expect(throws: AgentInboxService.Failure.self) { try inbox.createItem(kind: "report", title: "Draft", meetingEventID: id) }
            try inbox.close(eventIDs: [id])
            let timeout = try #require(try inbox.inbox(now: end.addingTimeInterval(86401)).events.first)
            #expect(timeout.ref?.contains("transcript_timeout") == true)
            if discard {
                try await db.write { db in
                    try db.execute(sql: "UPDATE recording_sessions SET batchLastError='failed' WHERE id=?", arguments: [fixture.session.id])
                }
                #expect(try await RecordingAudioMetadataStore(database: db).claimFailedDiscard(id: fixture.session.id))
                let later = end.addingTimeInterval(86402)
                #expect(try inbox.agentsWithUndecidedEvents(now: later) == [other.id])
                #expect(try inbox.inbox(now: later).events.isEmpty)
                #expect(throws: AgentInboxService.Failure.self) {
                    try inbox.createItem(kind: "report", title: "Timeout", meetingEventID: id, now: later)
                }
                try inbox.cleanEvents(now: later)
                try await inbox.recordMeetingEvent(fixture.session, now: later)
                #expect(try inbox.recentEvents().filter { $0.handledAt != nil }.count == 2)
                #expect(try directory.inbox(other.id).inbox(now: later).events.count == 1)
                return
            }

            let final = TranscriptContent(
                id: .v7(), meetingId: fixture.meeting.id, sessionId: fixture.session.id,
                startTime: fixture.now, text: "Final", isConfirmed: true, audioSource: "mic"
            )
            try BatchTranscriptionPersistence.complete(
                sessionId: fixture.session.id, meetingId: fixture.meeting.id, records: [final], completedAt: .now, dbQueue: db
            )
            #expect(try inbox.agentsWithUndecidedEvents().contains(agent.id))
            #expect(try inbox.hasUndecidedEvents())
            #expect(try inbox.inbox().events.count == 2)
            #expect(try inbox.undecidedEvents([id]).first?.ref?.contains("transcript_timeout") == false)
            _ = try inbox.createItem(kind: "report", title: "Final", meetingEventID: id)
            #expect(try !inbox.hasUndecidedEvents())
        }

        @Test
        func stopCompletesAfterFinalizedEventsArePersisted() async throws {
            let fixture = try makeDatabase()
            let store = TranscriptStore()
            let startDate = Date(timeIntervalSince1970: 1_776_384_000)
            store.recordingStartTime = startDate
            let service = try await MeetingPersistenceService.createNew(
                dbQueue: fixture.database.dataStore,
                recordingStartTime: store.recordingStartTime ?? .now,
                workspaceId: fixture.workspace.id,
                projectId: nil,
                initialName: "Final segment"
            )
            let segment = TranscriptSegment(
                startTime: startDate,
                text: "Persisted at stop",
                isConfirmed: true,
                audioSource: "mic"
            )
            try await service.persist(.finalized(segment))

            let result = await service.stop()

            let persisted = try await fixture.database.dbQueue.read { db in
                try fetchTranscriptContent(id: segment.id, in: db)
            }
            #expect(result.succeeded)
            #expect(persisted?.sessionId == service.recordingSessionId)
            #expect(persisted?.text == segment.text)
        }

        @Test
        func stopReportsSessionPersistenceFailure() async throws {
            let fixture = try makeDatabase()
            let store = TranscriptStore()
            store.recordingStartTime = Date(timeIntervalSince1970: 1_776_384_000)
            let service = try await MeetingPersistenceService.createNew(
                dbQueue: fixture.database.dataStore,
                recordingStartTime: store.recordingStartTime ?? .now,
                workspaceId: fixture.workspace.id,
                projectId: nil,
                initialName: "Persistence failure"
            )
            try await fixture.database.dbQueue.write { db in
                try db.execute(sql: """
                CREATE TRIGGER fail_recording_session_stop
                BEFORE UPDATE OF endedAt ON recording_sessions
                BEGIN
                    SELECT RAISE(ABORT, 'forced stop failure');
                END
                """)
            }

            let result = await service.stop()

            let session = try await fixture.database.dbQueue.read { db in
                let record = try RecordingSessionRecord.fetchOne(db, key: service.recordingSessionId)
                return try #require(record)
            }
            #expect(!result.succeeded)
            #expect(result.failureMessage != nil)
            #expect(session.endedAt == nil)
            #expect(session.duration == nil)
        }

        @Test
        func terminationIsRejectedUntilFailedPersistenceRecovers() async throws {
            let fixture = try makeDatabase()
            let store = TranscriptStore()
            store.recordingStartTime = Date(timeIntervalSince1970: 1_776_384_000)
            let service = try await MeetingPersistenceService.createNew(
                dbQueue: fixture.database.dataStore,
                recordingStartTime: store.recordingStartTime ?? .now,
                workspaceId: fixture.workspace.id,
                projectId: nil,
                initialName: "Termination persistence failure"
            )
            try await fixture.database.dbQueue.write { db in
                try db.execute(sql: """
                CREATE TRIGGER fail_termination_persistence
                BEFORE UPDATE OF endedAt ON recording_sessions
                BEGIN
                    SELECT RAISE(ABORT, 'forced termination failure');
                END
                """)
            }
            let viewModel = RecordingFeatureComposition.makeStore(
                resources: .testApplication,
                liveCanvas: LiveCanvasCoordinator(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)),
                summaryGenerationRunner: SummaryService.runner(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            store.upsertRecordingSession(RecordingSessionTimeline(from: service.recordingSession))
            viewModel.store = store
            let agent = AgentRecord(
                id: UUID.v7().uuidString, name: "Test", directory: "test", avatar: "mascot:E1", color: "#b3dbf4", createdAt: .now, updatedAt: .now
            )
            let db = fixture.database.dataStore
            try await AgentDirectoryStore(database: db).insert(agent, sources: [.meetings(start: false, end: true)])
            viewModel.meetingEvents.started(service, dbQueue: db)
            viewModel.setFailedPersistenceServiceForTesting(service)

            let failureMessage = await viewModel.prepareForTermination()
            #expect(failureMessage != nil)
            #expect(failureMessage == viewModel.errorMessages[service.meetingId])
            #expect(store.recordingSessions.first?.endedAt == nil)
            await viewModel.meetingEvents.pending?.value
            #expect(try await db.read { try AgentEventRecord.fetchCount($0) } == 0)
            viewModel.store = TranscriptStore()

            try await fixture.database.dbQueue.write { db in
                try db.execute(sql: "DROP TRIGGER fail_termination_persistence")
            }
            #expect(await viewModel.prepareForTermination() == nil)
            #expect(try await db.read { try AgentEventRecord.fetchCount($0) } == 1)
            #expect(store.recordingSessions.first?.endedAt != nil)
            #expect(viewModel.store.recordingSessions.isEmpty)
        }

        @Test
        func appendStopDoesNotAssignLegacySegmentsToNewSession() async throws {
            let fixture = try makeDatabase()
            let meetingId = UUID.v7()
            let legacySegment = TranscriptSegment(
                id: .v7(),
                sessionId: nil,
                startTime: fixture.workspace.createdAt,
                text: "Legacy transcript",
                isConfirmed: true,
                audioSource: "mic"
            )
            try await fixture.database.dbQueue.write { db in
                try MeetingRecord(
                    id: meetingId,
                    workspaceId: fixture.workspace.id,
                    projectId: nil,
                    name: "Legacy meeting",
                    status: .ready,
                    createdAt: fixture.workspace.createdAt,
                    updatedAt: fixture.workspace.createdAt
                ).insert(db)
                try TranscriptContent(from: legacySegment, meetingId: meetingId).insert(db)
                try TranscriptRecord(
                    meetingId: meetingId,
                    info: .init(
                        id: .v7(),
                        status: "completed",
                        startedAt: nil,
                        completedAt: nil,
                        metadata: .init(
                            provider: "apple",
                            model: "apple-speech-live",
                            runs: []
                        )
                    )
                ).insert(db)
            }
            let store = TranscriptStore()
            store.loadSegments([legacySegment])
            let service = try await MeetingPersistenceService.createAppending(
                dbQueue: fixture.database.dataStore,
                existingMeetingId: meetingId,
                recordingStartDate: .now
            )
            let newSegment = TranscriptSegment(
                startTime: .now,
                text: "New transcript",
                isConfirmed: true,
                audioSource: "mic"
            )
            try await service.persist(.finalized(newSegment))

            let result = await service.stop()

            let records = try await fixture.database.dbQueue.read { db in
                try TextContentAccess.transcript(meetingId: meetingId, in: db)
            }
            #expect(result.succeeded)
            #expect(records.first(where: { $0.id == legacySegment.id })?.sessionId == nil)
            #expect(records.first(where: { $0.id == newSegment.id })?.sessionId == service.recordingSessionId)
        }

        private func makeDatabase() throws -> (database: AppDatabaseManager, workspace: WorkspaceRecord) {
            let database = try AppDatabaseManager(path: ":memory:")
            let createdAt = Date(timeIntervalSince1970: 1_776_380_000)
            let workspace = WorkspaceRecord(
                id: .v7(),
                path: URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true).path,
                name: "Persistence Stop Test Workspace",
                createdAt: createdAt,
                lastOpenedAt: createdAt
            )
            try database.dbQueue.write { db in
                try workspace.insert(db)
            }
            return (database, workspace)
        }
    }
#endif
