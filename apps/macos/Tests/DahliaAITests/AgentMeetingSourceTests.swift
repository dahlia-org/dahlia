@testable import DahliaAI
#if canImport(Testing)
    import DahliaDomain
    import DahliaFoundation
    import DahliaStorage
    import Foundation
    import GRDB
    import Testing

    struct AgentMeetingSourceTests {
        @Test func reportAndMeetingEndCommitTogetherEvenWhenDeliveryIsRetried() throws {
            let db = try AppDatabaseManager(path: ":memory:").dataStore
            let now = Date.now
            let agent = AgentRecord(
                id: UUID.v7().uuidString, name: "A", directory: "a", avatar: "mascot:E1", color: "#b3dbf4", createdAt: now, updatedAt: now
            )
            let inbox = AgentInboxService(dbQueue: db, agentID: agent.id)
            let other = AgentInboxService(dbQueue: db, agentID: UUID.v7().uuidString)
            let ids = try db.write { db in
                try agent.insert(db)
                return try ["meeting", "meeting", "mcp"].map { kind in
                    var source = AgentSourcePreset.meetings(start: false, end: true).source(for: agent)
                    source.kind = kind
                    try source.insert(db)
                    let id = UUID.v7().uuidString
                    try AgentEventRecord(
                        id: id, agentID: agent.id, sourceID: source.id, key: "meeting.ended:recording", note: "End", occurredAt: now, createdAt: now
                    ).insert(db)
                    return id
                }
            }
            #expect(throws: AgentInboxService.Failure.self) { try other.createItem(kind: "report", title: "Other", meetingEventID: ids[0]) }
            #expect(throws: AgentInboxService.Failure.self) { try inbox.createItem(kind: "report", title: "MCP", meetingEventID: ids[2]) }
            #expect(throws: AgentInboxService.Failure.self) {
                try inbox.createItem(kind: "report", title: "Failed", threadID: "missing", meetingEventID: ids[0])
            }
            #expect(try inbox.inbox().events.count == 3)
            let item = try inbox.createItem(kind: "report", title: "Sent", meetingEventID: ids[0])
            #expect(try inbox.inbox().events.map(\.id) == [ids[2]])
            try inbox.dismiss(itemID: item.id, revision: item.revision)
            for id in ids.prefix(2) {
                #expect(throws: AgentInboxService.Failure.self) { try inbox.createItem(kind: "report", title: "Retry", meetingEventID: id) }
            }
            #expect(try db.read { try AgentItemRecord.fetchCount($0) } == 1)
        }

        @Test func meetingSignalsFollowSubscriptionsAndDeduplicatePerRecording() async throws {
            let database = try AppDatabaseManager(path: ":memory:").dataStore
            let directory = AgentDirectoryStore(database: database)
            let now = Date(timeIntervalSince1970: 1_800_000_000)
            let workspace = WorkspaceRecord(id: .v7(), path: nil, name: "Test", createdAt: now, lastOpenedAt: now)
            let meeting = MeetingRecord(id: .v7(), workspaceId: workspace.id, name: "Review", createdAt: now, updatedAt: now)
            try await database.write { db in
                try workspace.insert(db)
                try meeting.insert(db)
            }
            func subscribe(_ start: Bool, workspaceID: UUID? = nil) async throws -> AgentInboxService {
                var agent = AgentRecord(
                    id: UUID.v7().uuidString, name: "Test", directory: UUID.v7().uuidString,
                    avatar: "mascot:E1", color: "#b3dbf4", createdAt: now, updatedAt: now
                )
                if let workspaceID {
                    agent.settings.workspaceScope = .init(workspaceID: workspaceID, workspaceFolder: workspaceID.uuidString)
                }
                try await directory.insert(agent, sources: [.meetings(start: start, end: !start)])
                return directory.inbox(agent.id)
            }
            let other = WorkspaceRecord(id: .v7(), path: nil, name: "Other", createdAt: now, lastOpenedAt: now)
            try await database.write { try other.insert($0) }
            let excludedStarts = try await subscribe(true, workspaceID: other.id)
            let excludedEnds = try await subscribe(false, workspaceID: other.id)
            let starts = try await subscribe(true, workspaceID: workspace.id)
            let ends = try await subscribe(false, workspaceID: workspace.id)
            let all = try await subscribe(false)
            let inbox = directory.inbox()
            #expect(try inbox.dueSources(now: now).isEmpty)
            #expect(try !inbox.hasCalendarSource())
            var session = RecordingSessionRecord(
                id: .v7(), meetingId: meeting.id, startedAt: now, offsetSeconds: 0, createdAt: now, updatedAt: now, transcriptionMode: .batch
            )
            try await inbox.recordMeetingEvent(session, now: now)
            let end = now.addingTimeInterval(30)
            session.endedAt = end
            session.duration = 30.1234
            try await inbox.recordMeetingEvent(session, now: end)
            #expect(try excludedStarts.inbox(now: end).events.isEmpty)
            #expect(try excludedEnds.inbox(now: end).events.isEmpty)
            #expect(try all.inbox(now: end).events.count == 1)
            let startEvent = try #require(try starts.inbox(now: end).events.first)
            let endEvent = try #require(try ends.inbox(now: end).events.first)
            #expect(startEvent.occurredAt == now && endEvent.occurredAt == end)
            #expect(startEvent.topic == TypeID.encode(meeting.id, as: .meeting))
            #expect(endEvent.topic == startEvent.topic && endEvent.note.contains(meeting.name))
            let startRef = try JSONDecoder().decode(JSONValue.self, from: Data(#require(startEvent.ref).utf8))
            #expect(startRef.objectValue?["to_elapsed_seconds"] == nil)
            let ref = try JSONDecoder().decode(JSONValue.self, from: Data(#require(endEvent.ref).utf8))
            #expect(ref.objectValue?["event"] == .string("meeting.ended"))
            #expect(ref.objectValue?["meeting_id"] == .string(TypeID.encode(meeting.id, as: .meeting)))
            #expect(ref.objectValue?["recording_id"] == .string(TypeID.encode(session.id, as: .recording)))
            #expect(ref.objectValue?["from_elapsed_seconds"] == .number(0))
            #expect(ref.objectValue?["to_elapsed_seconds"] == .number(30.123))
            try ends.close(eventIDs: [endEvent.id])
            try await inbox.recordMeetingEvent(session, now: end)
            #expect(try ends.inbox(now: end).events.isEmpty)

            session.id = .v7()
            session.offsetSeconds = 30.1234
            session.startedAt = end.addingTimeInterval(100)
            session.duration = 12
            let appendedEnd = end.addingTimeInterval(112)
            session.endedAt = appendedEnd
            try inbox.setPaused(true)
            try await inbox.recordMeetingEvent(session, now: appendedEnd)
            try inbox.setPaused(false)
            var source = try #require(try ends.sources().first)
            source.enabled = false
            try ends.saveSource(source, now: appendedEnd)
            try await inbox.recordMeetingEvent(session, now: appendedEnd)
            #expect(try ends.recentEvents().count == 1)
            source.enabled = true
            try ends.saveSource(source, now: appendedEnd)
            try await inbox.recordMeetingEvent(session, now: appendedEnd)
            let events = try ends.recentEvents()
            #expect(events.count == 2)
            let appended = try #require(events.first { $0.id != endEvent.id })
            let appendedRef = try JSONDecoder().decode(JSONValue.self, from: Data(#require(appended.ref).utf8))
            #expect(appendedRef.objectValue?["from_elapsed_seconds"] == .number(30.123))
            #expect(appendedRef.objectValue?["to_elapsed_seconds"] == .number(42.123))
            #expect(try starts.recentEvents().count == 1)
            try ends.deleteSource(id: source.id)
            #expect(try ends.recentEvents().isEmpty)
            #expect(try starts.recentEvents().count == 1)
        }
    }
#endif
