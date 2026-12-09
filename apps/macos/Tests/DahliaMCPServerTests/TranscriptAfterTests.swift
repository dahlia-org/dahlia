import Foundation
import GRDB
import Synchronization
@testable import Dahlia
@testable import DahliaDomain
@testable import DahliaFoundation
@testable import DahliaMCPServerLib
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    @MainActor
    struct TranscriptAfterTests {
        @Test
        func workspaceReadsAllWorkspacesButCannotWidenExplicitScope() async throws {
            let fixture = try Fixture()
            let all = try DahliaMCPServer(databaseURL: fixture.databaseURL)
            let listing = try all.executeTestTool(named: "list_workspaces", arguments: [:])
            let workspaces = try #require((listing["structuredContent"] as? [String: Any])?["workspaces"] as? [[String: Any]])
            #expect(workspaces.count == 2)
            let result = try all.executeTestTool(named: "query_meetings", arguments: ["limit": 1])
            #expect(((result["structuredContent"] as? [String: Any])?["workspaces"] as? [Any])?.count == 2)
            let first = TypeID.encode(fixture.firstMeetingID, as: .meeting)
            let other = TypeID.encode(fixture.otherWorkspaceMeetingID, as: .meeting)
            let unknown = TypeID.encode(UUID.v7(), as: .meeting)
            let wrongKind = TypeID.encode(fixture.firstMeetingID, as: .project)
            func batch(_ server: DahliaMCPServer, _ arguments: [String: Any]) throws -> (meetings: [String], errors: [[String: Any]]) {
                let result = try #require(server.executeTestTool(named: "get_meetings", arguments: arguments)["structuredContent"] as? [String: Any])
                let meetings = try #require(result["meetings"] as? [[String: Any]]).compactMap {
                    ($0["workspace"] as? [String: Any])?["id"] as? String
                }
                return try (meetings, #require(result["errors"] as? [[String: Any]]))
            }
            // IDs resolve to their own Workspaces in request order; failures keep their position and the ID as sent.
            let spanning = try batch(all, ["meeting_ids": [other, "not-an-id", first, unknown, wrongKind]])
            #expect(spanning.meetings.map { $0.uppercased() } == [fixture.otherWorkspaceID, fixture.primaryWorkspaceID].map(\.uuidString))
            #expect(spanning.errors.map { $0["index"] as? Int } == [1, 3, 4])
            #expect(spanning.errors.map { $0["id"] as? String } == ["not-an-id", unknown, wrongKind])
            #expect(spanning.errors.map { $0["code"] as? String } == ["invalid_id", "not_found", "invalid_id"])
            let narrowed = try batch(all, ["workspace_id": fixture.primaryWorkspaceID.uuidString, "meeting_ids": [first, other]])
            #expect(narrowed.meetings.count == 1 && narrowed.errors.map { $0["index"] as? Int } == [1])
            for invalid: [String: Any] in [
                ["meeting_ids": []], ["meeting_ids": [first, first]], ["meeting_ids": [1]],
                ["meeting_ids": Array(repeating: first, count: 6)], ["meeting_ids": [first], "summary_format": "json"],
            ] {
                #expect(throws: (any Error).self) { try all.executeTestTool(named: "get_meetings", arguments: invalid) }
            }
            let scoped = try DahliaMCPServer(databaseURL: fixture.databaseURL, workspaceID: fixture.primaryWorkspaceID)
            #expect(throws: MeetingAccessError.workspaceNotFound) {
                try scoped.executeTestTool(
                    named: "get_meetings",
                    arguments: ["workspace_id": fixture.otherWorkspaceID.uuidString, "meeting_ids": [other]]
                )
            }
            #expect(try batch(scoped, ["meeting_ids": [other]]).errors.first?["code"] as? String == "not_found")
            #expect(throws: (any Error).self) { try all.executeTestTool(named: "query_meetings", arguments: ["cursor": "wrong"]) }
            try await fixture.manager.dbQueue.write { try $0.execute(sql: "DELETE FROM workspaces") }
            let empty = try all.executeTestTool(named: "list_workspaces", arguments: [:])
            #expect(((empty["structuredContent"] as? [String: Any])?["workspaces"] as? [Any])?.isEmpty == true)
            #expect(throws: (any Error).self) { try all.executeTestTool(named: "query_meetings", arguments: ["unknown": "rejected"]) }

        }

        @Test
        func checkpointsPreservePaginationAndDetectChanges() throws {
            let fixture = try Fixture()
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID)
            let first = try store.transcript(meetingID: fixture.firstMeetingID, limit: 1)
            let after = try #require(first.nextAfter)
            let second = try store.transcript(meetingID: fixture.firstMeetingID, limit: 1, after: after)
            let paged = try store.transcript(meetingID: fixture.firstMeetingID, limit: 1, cursor: first.nextCursor)
            #expect(second.segments == paged.segments)
            #expect(second.nextAfter == paged.nextAfter)
            let end = try #require(second.nextAfter)
            #expect(try store.transcript(meetingID: fixture.firstMeetingID, after: end).segments.isEmpty)
            #expect(try store.transcript(meetingID: fixture.firstMeetingID, after: end).nextAfter == end)
            #expect(throws: TranscriptAfterError.invalid) {
                try store.transcript(meetingID: fixture.firstMeetingID, cursor: first.nextCursor, after: after)
            }
            #expect(throws: TranscriptAfterError.invalid) {
                try store.transcript(meetingID: fixture.secondMeetingID, after: after)
            }
            #expect(throws: TranscriptAfterError.invalid) {
                try store.transcript(meetingID: fixture.firstMeetingID, fromElapsedSeconds: 10, after: after)
            }
            try fixture.manager.dbQueue.write { db in
                try db.execute(
                    sql: "UPDATE transcript_segment_bodies SET text = 'corrected' WHERE segmentId = ?",
                    arguments: [fixture.firstSegmentID]
                )
            }
            #expect(throws: TranscriptAfterError.changed) {
                try store.transcript(meetingID: fixture.firstMeetingID, after: end)
            }
            #expect(try store.transcript(meetingID: fixture.firstMeetingID).segments.first?.text == "corrected")
        }

        @Test
        func checkpointDetectsLateInsertionDeletionAndRegeneration() throws {
            let workspace = UUID(), meeting = UUID()
            let first = entry("one"), second = entry("two")
            func page(
                _ segments: [TranscriptEntry],
                after: String? = nil,
                generation: String = "one"
            ) throws -> (segments: [TranscriptEntry], next: String) {
                try TranscriptAfter.page(
                    workspaceID: workspace,
                    meetingID: meeting,
                    from: nil,
                    to: nil,
                    generation: generation,
                    segments: segments,
                    after: after,
                    start: 0,
                    limit: 200
                )
            }
            let token = try page([first, second]).next
            #expect(try page([first, second, entry("three")], after: token).segments.map(\.text) == ["three"])
            for rows in [[entry("late"), first, second], [second], [first]] {
                #expect(throws: TranscriptAfterError.changed) { try page(rows, after: token) }
            }
            #expect(throws: TranscriptAfterError.changed) { try page([first, second], after: token, generation: "new") }
            let empty = try page([], generation: "none")
            #expect(try page([first], after: empty.next).segments == [first])
        }

        @Test
        func missingBodiesAreErrorsInsteadOfNoNewSpeech() throws {
            let fixture = try Fixture()
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID)
            let token = try #require(store.transcript(meetingID: fixture.firstMeetingID).nextAfter)
            try fixture.manager.dbQueue.write { db in
                try db.execute(sql: "DELETE FROM transcript_segment_bodies WHERE segmentId = ?", arguments: [fixture.firstSegmentID])
            }
            #expect(throws: TextContentError.incomplete) { try store.transcript(meetingID: fixture.firstMeetingID, after: token) }
        }

        @Test
        func workspaceWritesResolveIDsAndRejectCrossWorkspaceReferences() throws {
            let fixture = try Fixture()
            let server = try DahliaMCPServer(databaseURL: fixture.databaseURL, allowsWrites: true)
            #expect(throws: (any Error).self) { try server.executeTestTool(named: "create_project", arguments: ["name": "ambiguous"]) }
            let created = try server.executeTestTool(
                named: "create_project",
                arguments: ["name": "child", "parent_project_id": fixture.otherWorkspaceProjectID.uuidString]
            )
            #expect(created["isError"] as? Bool == false)
            let explicit = try server.executeTestTool(
                named: "create_project",
                arguments: ["name": "root", "workspace_id": fixture.otherWorkspaceID.uuidString]
            )
            #expect(explicit["isError"] as? Bool == false)
            let updated = try server.executeTestTool(
                named: "update_project",
                arguments: ["project_id": fixture.otherWorkspaceProjectID.uuidString, "revision": 1, "description": "updated"]
            )
            #expect(updated["isError"] as? Bool == false)
            #expect(throws: (any Error).self) {
                try server.executeTestTool(named: "update_project", arguments: [
                    "project_id": fixture.otherWorkspaceProjectID.uuidString,
                    "revision": 2,
                    "parent_project_id": fixture.primaryProjectID.uuidString,
                ])
            }
            let scoped = try DahliaMCPServer(databaseURL: fixture.databaseURL, workspaceID: fixture.primaryWorkspaceID, allowsWrites: true)
            #expect(throws: (any Error).self) {
                try scoped.executeTestTool(
                    named: "create_project",
                    arguments: ["name": "outside", "workspace_id": fixture.otherWorkspaceID.uuidString]
                )
            }
            #expect(throws: (any Error).self) {
                try scoped.executeTestTool(
                    named: "update_project",
                    arguments: ["project_id": fixture.otherWorkspaceProjectID.uuidString, "revision": 2, "name": "outside"]
                )
            }
            let tools = server.workspaceToolDefinitions.compactMap { $0["name"]?.stringValue }
            #expect(tools.contains("list_workspaces"))
            #expect(!tools.contains("get_live_transcript"))
            #expect(!tools.contains("list_live_meetings"))
        }

        @Test
        func waitReturnsNewConfirmedTextWithoutHoldingTheDatabase() async throws {
            let fixture = try Fixture()
            let databaseURL = fixture.databaseURL, workspaceID = fixture.primaryWorkspaceID, meetingID = fixture.firstMeetingID
            let token = try #require(fixture.store(workspaceID: workspaceID).transcript(meetingID: meetingID).nextAfter)
            let ready = AsyncStream<Void>.makeStream()
            let touches = Mutex(0)
            let task = Task.detached {
                defer { ready.continuation.finish() }
                let server = try DahliaMCPServer(databaseURL: databaseURL, workspaceID: workspaceID, textResolver: { _, request in
                    guard request.operation == .touch else { throw TextContentError.unavailable }
                    touches.withLock { $0 += 1 }
                    ready.continuation.yield(())
                    ready.continuation.finish()
                    return Data("{}".utf8)
                })
                let response = try server.executeTestTool(named: "get_meeting_transcript", arguments: [
                    "meeting_id": meetingID.uuidString, "after": token, "wait": true,
                ])
                return try JSONSerialization.data(withJSONObject: response)
            }
            for await _ in ready.stream {
                break
            }
            try await fixture.manager.dbQueue.write { db in
                try TranscriptContent(
                    id: .v7(),
                    meetingId: meetingID,
                    sessionId: nil,
                    startTime: Date(timeIntervalSince1970: 1_800_001_000),
                    text: "new confirmed speech",
                    translatedText: nil,
                    isConfirmed: true,
                    speakerLabel: nil
                ).insert(db)
            }
            let result = try #require(await JSONSerialization.jsonObject(with: task.value) as? [String: Any])
            let content = try #require(result["structuredContent"] as? [String: Any])
            #expect((content["segments"] as? [[String: Any]])?.map { $0["text"] as? String } == ["new confirmed speech"])
            #expect(content["next_after"] is String)
            #expect(touches.withLock { $0 } == 1)
        }

        @Test
        func emptyWaitTimesOutWithAReusableCheckpoint() async throws {
            let fixture = try Fixture()
            let databaseURL = fixture.databaseURL, workspaceID = fixture.primaryWorkspaceID, meetingID = fixture.firstMeetingID
            let token = try #require(fixture.store(workspaceID: workspaceID).transcript(meetingID: meetingID).nextAfter)
            let touches = Mutex(0)
            let result = try await Task.detached {
                let server = try DahliaMCPServer(databaseURL: databaseURL, workspaceID: workspaceID, textResolver: { _, request in
                    guard request.operation == .touch else { throw TextContentError.unavailable }
                    touches.withLock { $0 += 1 }
                    return Data("{}".utf8)
                })
                // Long enough for several empty polls, which must not repeat the access-time touch.
                server.transcriptWaitTimeout = .milliseconds(800)
                let result = try server.executeTestTool(named: "get_meeting_transcript", arguments: [
                    "meeting_id": meetingID.uuidString, "after": token, "wait": true,
                ])
                let content = result["structuredContent"] as? [String: Any]
                return (content?["segments"] as? [Any])?.isEmpty == true && content?["next_after"] as? String == token
            }.value
            #expect(result)
            #expect(touches.withLock { $0 } == 1)
        }

        private func entry(_ text: String) -> TranscriptEntry {
            TranscriptEntry(
                id: .v7(),
                text: text,
                speaker: nil,
                startedAt: Date(timeIntervalSince1970: 100),
                endedAt: nil,
                elapsedSeconds: 0,
                endedElapsedSeconds: nil,
                timestamp: "00:00:00"
            )
        }
    }
#endif
