import DahliaRuntimeSupport
import Foundation
import GRDB
import Synchronization
@testable import Dahlia
@testable import DahliaMeetingAccess

#if canImport(Testing)
    import Testing

    @MainActor
    struct MCPEventsTests {
        private static let name = "transcript.segment.finalized"

        @Test
        func discoveryDeclaresEventsOnlyForTheModernProtocol() throws {
            let fixture = try EventsFixture()
            let server = try fixture.server()
            let discovery = try #require(Self.json(server.handleLine(Self.request(1, "server/discover")))["result"] as? [String: Any])
            let extensions = (discovery["capabilities"] as? [String: Any])?["extensions"] as? [String: Any]
            #expect(extensions?["io.modelcontextprotocol/events"] != nil)

            let legacy = try DahliaMCPServer(databaseURL: fixture.databaseURL)
            let initialize = try Self.json(legacy.handleLine(#"{"jsonrpc":"2.0","id":1,"method":"initialize"}"#))
            #expect(((initialize["result"] as? [String: Any])?["capabilities"] as? [String: Any])?["extensions"] == nil)
            let legacyList = try Self.json(legacy.handleLine(#"{"jsonrpc":"2.0","id":2,"method":"events/list"}"#))
            #expect((legacyList["error"] as? [String: Any])?["code"] as? Int == -32601)

            let list = try #require(Self.json(server.handleLine(Self.request(2, "events/list")))["result"] as? [String: Any])
            let events = try #require(list["events"] as? [[String: Any]])
            #expect(events.compactMap { $0["name"] as? String } == [Self.name])
            #expect(events.first?["delivery"] as? [String] == ["push"])
            #expect((events.first?["inputSchema"] as? [String: Any])?["required"] as? [String] == ["meeting_id"])
            #expect(list["resultType"] as? String == "complete")
            #expect(list["ttlMs"] as? Int == 300_000)
        }

        @Test
        func connectSendsSavedSegmentsThenNewOnesInCommitOrder() async throws {
            let fixture = try EventsFixture()
            let lines = Lines()
            let server = try fixture.server(lines: lines)
            defer { server.cancelEventStream(["requestId": 7]) }
            // Commit order, not utterance time: the second segment started earlier but was confirmed later.
            let first = try fixture.addSegment(meeting: fixture.meetingA1, text: "first", startedAfter: 10)
            let second = try fixture.addSegment(meeting: fixture.meetingA1, text: "second", startedAfter: 5)
            try fixture.addSegment(meeting: fixture.meetingA2, text: "other meeting")
            #expect(server.handleLine(Self.stream(7, meeting: fixture.meetingA1)) == nil)
            let active = try #require(lines.messages.first)
            #expect(active["method"] as? String == "notifications/events/active")
            #expect(Self.params(active)["truncated"] as? Bool == false)
            #expect(Self.params(active)["cursor"] is NSNull)
            #expect(Self.params(active)["heartbeatMs"] as? Int == 30000)
            #expect(Self.subscription(active) as? Int == 7)
            _ = try await lines.wait { $0.filter(Self.isEvent).count == 2 }

            let third = try fixture.addSegment(meeting: fixture.meetingA1, text: "third", startedAfter: 1)
            let events = try await lines.wait { $0.filter(Self.isEvent).count == 3 }.filter(Self.isEvent)
            let ids = [first, second, third].map { TypeID.encode($0, as: .segment) }
            #expect(events.map { Self.params($0)["cursor"] as? String } == ids)
            #expect(events.map { Self.params($0)["cursor"] as? String } == ids)
            #expect(events.map { (Self.params($0)["data"] as? [String: Any])?["text"] as? String } == ["first", "second", "third"])
            #expect(events.allSatisfy { Self.subscription($0) as? Int == 7 })
            let data = try #require(events.first.flatMap { Self.params($0)["data"] as? [String: Any] })
            #expect(data["meeting_id"] as? String == TypeID.encode(fixture.meetingA1, as: .meeting))
            #expect(data["workspace_id"] as? String == TypeID.encode(fixture.workspaceA, as: .workspace))
            #expect(data["segment_id"] as? String == ids[0])
        }

        @Test
        func meetingIDIsRequiredAndCannotLeaveTheScope() throws {
            let fixture = try EventsFixture()
            let server = try fixture.server(workspaceID: fixture.workspaceB)
            defer { server.cancelEventStream(["requestId": 5]) }
            func code(_ line: String) throws -> Int? {
                try (Self.json(server.handleLine(line))["error"] as? [String: Any])?["code"] as? Int
            }
            #expect(try code(Self.request(1, "events/stream", ["name": Self.name])) == -32602)
            let extra = Self.request(2, "events/stream", [
                "name": Self.name, "arguments": ["meeting_id": TypeID.encode(fixture.meetingB1, as: .meeting), "project_id": "x"],
            ])
            #expect(try code(extra) == -32602)
            #expect(try code(Self.stream(3, meeting: fixture.meetingA1)) == -32602)
            #expect(try code(Self.stream(4, meeting: UUID.v7())) == -32602)
            #expect(server.handleLine(Self.stream(5, meeting: fixture.meetingB1)) == nil)
        }

        @Test
        func reconnectingWithASegmentIDResumesAfterIt() async throws {
            let fixture = try EventsFixture()
            let lines = Lines()
            let server = try fixture.server(lines: lines)
            defer { server.cancelEventStream(["requestId": 1]) }
            let seen = try [fixture.addSegment(meeting: fixture.meetingA1, text: "a"), fixture.addSegment(meeting: fixture.meetingA1, text: "b")]
            let missed = try fixture.addSegment(meeting: fixture.meetingA1, text: "c")
            let cursor = TypeID.encode(seen[1], as: .segment)
            #expect(server.handleLine(Self.stream(1, meeting: fixture.meetingA1, cursor: cursor)) == nil)
            let messages = try await lines.wait { $0.contains(where: Self.isEvent) }
            #expect(messages.first.map { Self.params($0)["truncated"] as? Bool } == false)
            #expect(messages.first.map { Self.params($0)["cursor"] as? String } == cursor)
            #expect(messages.filter(Self.isEvent).map { Self.params($0)["cursor"] as? String } == [TypeID.encode(missed, as: .segment)])
        }

        @Test
        func aReplacedTranscriptIsSentAgainFromTheStart() async throws {
            let fixture = try EventsFixture()
            let lines = Lines()
            let server = try fixture.server(lines: lines)
            defer { server.cancelEventStream(["requestId": 1]) }
            try fixture.addSegment(meeting: fixture.meetingA1, text: "live 1")
            try fixture.addSegment(meeting: fixture.meetingA1, text: "live 2")
            _ = server.handleLine(Self.stream(1, meeting: fixture.meetingA1))
            _ = try await lines.wait { $0.filter(Self.isEvent).count == 2 }

            // The batch transcript replaces the whole meeting transcript with new rows.
            try fixture.write { db in try db.execute(sql: "DELETE FROM transcript_segments WHERE meetingId = ?", arguments: [fixture.meetingA1]) }
            let batch = try [
                fixture.addSegment(meeting: fixture.meetingA1, text: "batch 1"),
                fixture.addSegment(meeting: fixture.meetingA1, text: "batch 2"),
            ]
            let messages = try await lines.wait { $0.filter(Self.isEvent).count == 4 }
            let restart = try #require(messages.firstIndex { Self.params($0)["truncated"] as? Bool == true })
            #expect(Self.params(messages[restart])["cursor"] is NSNull)
            let resent = messages.suffix(from: restart).filter(Self.isEvent)
            #expect(resent.map { Self.params($0)["cursor"] as? String } == batch.map { TypeID.encode($0, as: .segment) })
        }

        @Test
        func aNewRecordingInTheSameMeetingOnlyAppends() async throws {
            let fixture = try EventsFixture()
            let lines = Lines()
            let server = try fixture.server(lines: lines)
            defer { server.cancelEventStream(["requestId": 1]) }
            func liveTranscript() -> TranscriptInfo {
                TranscriptInfo(
                    id: .v7(),
                    startedAt: fixture.now,
                    endedAt: nil,
                    metadata: .init(provider: "apple", model: "apple-speech-live", runs: [])
                )
            }
            try fixture.write { db in try TranscriptRecord(meetingId: fixture.meetingA1, info: liveTranscript()).save(db) }
            try fixture.addSegment(meeting: fixture.meetingA1, text: "first recording")
            _ = server.handleLine(Self.stream(1, meeting: fixture.meetingA1))
            _ = try await lines.wait { $0.contains(where: Self.isEvent) }
            // A second live recording starts a new transcript record (a new ID) but keeps the saved segments.
            try fixture.write { db in try TranscriptRecord(meetingId: fixture.meetingA1, info: liveTranscript()).save(db) }
            let next = try fixture.addSegment(meeting: fixture.meetingA1, text: "second recording")
            let messages = try await lines.wait { $0.filter(Self.isEvent).count == 2 }
            #expect(!messages.contains { Self.params($0)["truncated"] as? Bool == true })
            #expect(messages.last(where: Self.isEvent).map { Self.params($0)["cursor"] as? String } == TypeID.encode(next, as: .segment))
        }

        @Test
        func aResumeSegmentThatIsGoneStartsOverWithAGap() async throws {
            let fixture = try EventsFixture()
            let lines = Lines()
            let server = try fixture.server(lines: lines)
            defer { server.cancelEventStream(["requestId": 1]) }
            let current = try fixture.addSegment(meeting: fixture.meetingA1, text: "current")
            _ = server.handleLine(Self.stream(1, meeting: fixture.meetingA1, cursor: TypeID.encode(UUID.v7(), as: .segment)))
            let messages = try await lines.wait { $0.contains(where: Self.isEvent) }
            #expect(messages.first.map { Self.params($0)["truncated"] as? Bool } == true)
            #expect(messages.filter { $0["method"] as? String == "notifications/events/active" }.count == 1)
            #expect(messages.filter(Self.isEvent).map { Self.params($0)["cursor"] as? String } == [TypeID.encode(current, as: .segment)])
        }

        @Test
        func cancellingOneStreamLeavesTheOtherRunning() async throws {
            let fixture = try EventsFixture()
            let lines = Lines()
            let server = try fixture.server(lines: lines)
            defer {
                for id in [1, "1"] as [Any] { server.cancelEventStream(["requestId": id]) }
            }
            #expect(server.handleLine(Self.stream(1, meeting: fixture.meetingA1)) == nil)
            #expect(server.handleLine(Self.stream("1", meeting: fixture.meetingA1)) == nil)
            _ = try await lines.wait { $0.count == 2 }
            #expect(server.handleLine(#"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":1}}"#) == nil)
            try fixture.addSegment(meeting: fixture.meetingA1, text: "after cancel")
            let events = try await lines.wait { $0.contains(where: Self.isEvent) }.filter(Self.isEvent)
            #expect(events.map { Self.subscription($0) as? String } == ["1"])
            #expect(lines.messages.filter { Self.subscription($0) as? Int == 1 }.count == 1)
        }

        @Test
        func aDeletedMeetingTerminatesItsStream() async throws {
            let fixture = try EventsFixture()
            let lines = Lines()
            let server = try fixture.server(lines: lines)
            defer { server.cancelEventStream(["requestId": 1]) }
            _ = server.handleLine(Self.stream(1, meeting: fixture.meetingA1))
            try fixture.write { db in _ = try MeetingRecord.deleteOne(db, key: fixture.meetingA1) }
            let messages = try await lines.wait { $0.contains { $0["method"] as? String == "notifications/events/terminated" } }
            let terminated = try #require(messages.last)
            #expect((Self.params(terminated)["error"] as? [String: Any])?["code"] as? Int == -32023)
        }

        @Test
        func quietStreamsSendHeartbeatsWithTheLastCursor() async throws {
            let fixture = try EventsFixture()
            let lines = Lines()
            let server = try fixture.server(lines: lines)
            defer { server.cancelEventStream(["requestId": 1]) }
            server.eventHeartbeatRange = 1 ... 60000
            let segment = try fixture.addSegment(meeting: fixture.meetingA1, text: "only")
            _ = server.handleLine(Self.stream(1, meeting: fixture.meetingA1, heartbeatMs: 20))
            let cursor = TypeID.encode(segment, as: .segment)
            let heartbeat = try await lines.wait {
                $0.contains { $0["method"] as? String == "notifications/events/heartbeat" && Self.params($0)["cursor"] as? String == cursor }
            }.last
            #expect(heartbeat.map(Self.subscription) as? Int == 1)
            #expect(lines.messages.first.map { Self.params($0)["heartbeatMs"] as? Int } == 20)
        }

        @Test
        func invalidSubscriptionsFailWithoutOpeningAStream() throws {
            let fixture = try EventsFixture()
            let lines = Lines()
            let server = try fixture.server(lines: lines)
            defer {
                for id in 100 ..< 100 + MCPEventStreams.maximumCount { server.cancelEventStream(["requestId": id]) }
            }
            func error(_ line: String) throws -> [String: Any] { try #require(Self.json(server.handleLine(line))["error"] as? [String: Any]) }
            let unknown = try error(Self.request(1, "events/stream", ["name": "recording.started"]))
            #expect(unknown["code"] as? Int == -32023)
            #expect((unknown["data"] as? [String: Any])?["kind"] as? String == "event")
            let meetingCursor = TypeID.encode(fixture.meetingA1, as: .meeting)
            #expect(try error(Self.stream(2, meeting: fixture.meetingA1, cursor: meetingCursor))["code"] as? Int == -32602)
            for (method, mode) in [("events/poll", "poll"), ("events/subscribe", "webhook"), ("events/unsubscribe", "webhook")] {
                let unsupported = try error(Self.request(3, method))
                #expect(unsupported["code"] as? Int == -32026)
                #expect((unsupported["data"] as? [String: Any])?["value"] as? String == mode)
            }
            #expect(lines.messages.isEmpty)

            for id in 0 ..< MCPEventStreams.maximumCount {
                #expect(server.handleLine(Self.stream(100 + id, meeting: fixture.meetingA1)) == nil)
            }
            #expect(try error(Self.stream(100, meeting: fixture.meetingA2))["code"] as? Int == -32602)
            let full = try error(Self.stream(999, meeting: fixture.meetingA1))
            #expect(full["code"] as? Int == -32025)
            #expect((full["data"] as? [String: Any])?["max"] as? Int == MCPEventStreams.maximumCount)
        }

        @Test(arguments: [false, true])
        func resetReplayRebuildsThroughAnEventIDDeduplicator(edit: Bool) async throws {
            let fixture = try EventsFixture()
            let lines = Lines()
            let server = try fixture.server(lines: lines)
            defer { server.cancelEventStream(["requestId": 1]) }
            let first = try fixture.addSegment(meeting: fixture.meetingA1, text: "retained")
            let second = try fixture.addSegment(meeting: fixture.meetingA1, text: "old")
            _ = server.handleLine(Self.stream(1, meeting: fixture.meetingA1))
            _ = try await lines.wait { $0.filter(Self.isEvent).count == 2 }
            try fixture.write { db in
                if edit {
                    try db.execute(sql: "UPDATE transcript_segment_bodies SET text = 'edited' WHERE segmentId = ?", arguments: [second])
                } else {
                    try db.execute(sql: "DELETE FROM transcript_segments WHERE id = ?", arguments: [second])
                }
            }
            let expected = edit ? 4 : 3
            let messages = try await lines.wait { $0.filter(Self.isEvent).count == expected }
            var seen: Set<String> = []
            var transcript: [String] = []
            for message in messages {
                if Self.params(message)["truncated"] as? Bool == true { transcript.removeAll() }
                guard Self.isEvent(message), let id = Self.params(message)["eventId"] as? String,
                      seen.insert(id).inserted,
                      let payload = Self.params(message)["data"] as? [String: Any], let text = payload["text"] as? String else { continue }
                transcript.append(text)
            }
            #expect(transcript == (edit ? ["retained", "edited"] : ["retained"]))
            #expect(messages.first(where: Self.isEvent).map { Self.params($0)["cursor"] as? String } == TypeID.encode(first, as: .segment))
        }

        @Test(arguments: [TextContentError.offline, .incomplete])
        func unreadableBodiesReportAnErrorAndRecover(failure: TextContentError) async throws {
            let fixture = try EventsFixture()
            let lines = Lines()
            let segment = try fixture.addSegment(meeting: fixture.meetingA1, text: "saved")
            try fixture.write { db in
                try db.execute(sql: "DELETE FROM transcript_segment_bodies WHERE segmentId = ?", arguments: [segment])
            }
            let server = try fixture.server(lines: lines, textResolver: { _, _ in throw failure })
            defer { server.cancelEventStream(["requestId": 1]) }
            _ = server.handleLine(Self.stream(1, meeting: fixture.meetingA1))
            let errors = try await lines.wait { $0.contains { $0["method"] as? String == "notifications/events/error" } }
            let message = try #require(errors.first { $0["method"] as? String == "notifications/events/error" })
            let error = try #require(Self.params(message)["error"] as? [String: Any])
            #expect(error["code"] as? Int == -32603)
            #expect((error["data"] as? [String: Any])?["reason"] as? String == failure.rawValue)
            #expect(Self.subscription(message) as? Int == 1)
            try fixture.write { db in
                try db.execute(sql: "INSERT INTO transcript_segment_bodies(segmentId, text) VALUES (?, 'saved')", arguments: [segment])
            }
            let recovered = try await lines.wait { $0.contains(where: Self.isEvent) }
            #expect(!recovered.contains { $0["method"] as? String == "notifications/events/terminated" })
            #expect(recovered.last(where: Self.isEvent).map { Self.params($0)["cursor"] as? String } == TypeID.encode(segment, as: .segment))
        }

        @Test
        func persistentReadFailuresBackOffAndNotifyOnceUntilRecovery() async throws {
            let fixture = try EventsFixture()
            let lines = Lines()
            let attempts = Mutex<[ContinuousClock.Instant]>([])
            let segment = try fixture.addSegment(meeting: fixture.meetingA1, text: "saved")
            try fixture.write { db in
                try db.execute(sql: "DELETE FROM transcript_segment_bodies WHERE segmentId = ?", arguments: [segment])
            }
            let server = try fixture.server(lines: lines, textResolver: { _, _ in
                attempts.withLock { $0.append(.now) }
                throw TextContentError.unavailable
            })
            defer { server.cancelEventStream(["requestId": 1]) }
            server.eventRetryRange = 0.04 ... 0.08
            server.eventHeartbeatRange = 1 ... 60000
            _ = server.handleLine(Self.stream(1, meeting: fixture.meetingA1, heartbeatMs: 20))
            let messages = try await lines.wait { _ in attempts.withLock { $0.count >= 4 } }
            let times = attempts.withLock { $0 }
            try #require(times.count >= 4)
            #expect(times[1] - times[0] >= .milliseconds(40))
            #expect(times[2] - times[1] >= .milliseconds(80))
            #expect(times[3] - times[2] >= .milliseconds(80))
            #expect(messages.filter { $0["method"] as? String == "notifications/events/error" }.count == 1)
            #expect(messages.contains { $0["method"] as? String == "notifications/events/heartbeat" })

            try fixture.write { db in
                try db.execute(sql: "INSERT INTO transcript_segment_bodies(segmentId, text) VALUES (?, 'saved')", arguments: [segment])
            }
            _ = try await lines.wait { $0.contains(where: Self.isEvent) }
            // A later failure is a new episode, even though the cursor and missing body are the same.
            try fixture.write { db in
                try db.execute(sql: "DELETE FROM transcript_segment_bodies WHERE segmentId = ?", arguments: [segment])
            }
            let secondEpisode = try await lines.wait {
                $0.filter { $0["method"] as? String == "notifications/events/error" }.count == 2
            }
            #expect(!secondEpisode.contains { $0["method"] as? String == "notifications/events/terminated" })
        }

        @Test
        func unauthorizedBodiesTerminateTheSubscription() async throws {
            let fixture = try EventsFixture()
            let lines = Lines()
            let segment = try fixture.addSegment(meeting: fixture.meetingA1, text: "saved")
            try fixture.write { db in
                try db.execute(sql: "DELETE FROM transcript_segment_bodies WHERE segmentId = ?", arguments: [segment])
            }
            let server = try fixture.server(lines: lines, textResolver: { _, _ in throw TextContentError.authorizationRequired })
            defer { server.cancelEventStream(["requestId": 1]) }
            _ = server.handleLine(Self.stream(1, meeting: fixture.meetingA1))
            let messages = try await lines.wait { $0.contains { $0["method"] as? String == "notifications/events/terminated" } }
            let terminated = try #require(messages.last)
            #expect((Self.params(terminated)["error"] as? [String: Any])?["code"] as? Int == -32024)
            #expect(Self.subscription(terminated) as? Int == 1)
        }

        @Test
        func removingTheConfiguredAccountTerminatesTheSubscription() async throws {
            let fixture = try EventsFixture()
            let lines = Lines()
            let accountID = UUID.v7()
            try fixture.write { db in
                try DahliaAccountConnectionRecord(id: accountID, origin: "https://example.invalid", clientID: "test", createdAt: fixture.now)
                    .insert(db)
                try db.execute(
                    sql: "UPDATE workspaces SET accountConnectionId = ?, organizationId = ? WHERE id = ?",
                    arguments: [accountID, UUID.v7(), fixture.workspaceA]
                )
            }
            let server = try fixture.server(lines: lines, accountScope: .account(accountID))
            defer { server.cancelEventStream(["requestId": 1]) }
            _ = server.handleLine(Self.stream(1, meeting: fixture.meetingA1))
            try fixture.write { db in
                try db.execute(
                    sql: "UPDATE workspaces SET accountConnectionId = NULL, organizationId = NULL WHERE id = ?",
                    arguments: [fixture.workspaceA]
                )
                try db.execute(sql: "DELETE FROM provider_accounts WHERE id = ?", arguments: [accountID])
            }
            let messages = try await lines.wait { $0.contains { $0["method"] as? String == "notifications/events/terminated" } }
            let terminated = try #require(messages.last)
            #expect((Self.params(terminated)["error"] as? [String: Any])?["code"] as? Int == -32024)
        }

        @Test
        func slowBodyFetchKeepsHeartbeatsAndOtherSubscriptionsRunning() async throws {
            let fixture = try EventsFixture()
            let lines = Lines()
            let blocked = BlockingTranscriptResolver()
            let missing = try fixture.addSegment(meeting: fixture.meetingA1, text: "missing")
            let ready = try fixture.addSegment(meeting: fixture.meetingB1, text: "ready")
            try fixture.write { db in
                try db.execute(sql: "DELETE FROM transcript_segment_bodies WHERE segmentId = ?", arguments: [missing])
            }
            let server = try fixture.server(lines: lines, textResolver: { _, _ in try blocked.read() })
            server.eventHeartbeatRange = 1 ... 60000
            defer {
                for id in 1 ... 8 {
                    server.cancelEventStream(["requestId": id])
                }
                blocked.release()
            }
            _ = server.handleLine(Self.stream(1, meeting: fixture.meetingA1, heartbeatMs: 20))
            _ = try await lines.wait { _ in blocked.callCount == 1 }
            for id in 2 ... 8 {
                _ = server.handleLine(Self.stream(id, meeting: fixture.meetingB1, heartbeatMs: 20))
            }
            let messages = try await lines.wait { messages in
                let heartbeats = messages.filter { $0["method"] as? String == "notifications/events/heartbeat" }
                let delivered = messages.filter { Self.isEvent($0) && Self.params($0)["cursor"] as? String == TypeID.encode(ready, as: .segment) }
                return Set(heartbeats.compactMap { Self.subscription($0) as? Int }) == Set(1 ... 8)
                    && Set(delivered.compactMap { Self.subscription($0) as? Int }) == Set(2 ... 8)
            }
            #expect(!messages.contains { $0["method"] as? String == "notifications/events/error" })
            server.cancelEventStream(["requestId": 1])
            _ = server.handleLine(Self.stream(1, meeting: fixture.meetingB1, heartbeatMs: 20))
            _ = try await lines.wait { $0.contains { Self.isEvent($0) && Self.subscription($0) as? Int == 1 } }
            blocked.release()
            _ = try await lines.wait { _ in server.eventStreams.inFlightReadCount == 0 }
            #expect(!lines.messages.contains { $0["method"] as? String == "notifications/events/error" })
        }

        @Test
        func cancelledReadsKeepTheirSlotsUntilTheyFinish() async throws {
            let fixture = try EventsFixture()
            let lines = Lines()
            let blocked = BlockingTranscriptResolver()
            let segment = try fixture.addSegment(meeting: fixture.meetingA1, text: "missing")
            try fixture.write { db in
                try db.execute(sql: "DELETE FROM transcript_segment_bodies WHERE segmentId = ?", arguments: [segment])
            }
            let server = try fixture.server(lines: lines, textResolver: { _, _ in try blocked.read() })
            server.eventHeartbeatRange = 1 ... 60000
            defer {
                for id in 0 ..< 8 {
                    server.cancelEventStream(["requestId": id])
                }
                blocked.release()
            }
            for id in 0 ..< 4 {
                _ = server.handleLine(Self.stream(id, meeting: fixture.meetingA1, heartbeatMs: 20))
            }
            _ = try await lines.wait { _ in blocked.callCount == 4 }
            for id in 0 ..< 4 {
                server.cancelEventStream(["requestId": id])
            }
            for id in 4 ..< 8 {
                _ = server.handleLine(Self.stream(id, meeting: fixture.meetingA1, heartbeatMs: 20))
            }
            _ = try await lines.wait { messages in
                Set(messages.filter { $0["method"] as? String == "notifications/events/heartbeat" }
                    .compactMap { Self.subscription($0) as? Int }).isSuperset(of: [4, 5, 6, 7])
            }
            #expect(blocked.callCount == 4)
            #expect(server.eventStreams.inFlightReadCount == 4)
        }

        @Test
        func replayAgeLimitsAreRejectedInsteadOfIgnored() async throws {
            let fixture = try EventsFixture()
            let lines = Lines()
            let server = try fixture.server(lines: lines)
            defer { server.cancelEventStream(["requestId": 2]) }
            let segment = try fixture.addSegment(meeting: fixture.meetingA1, text: "old")
            let arguments = ["meeting_id": TypeID.encode(fixture.meetingA1, as: .meeting)]
            var params: [String: Any] = [
                "name": Self.name,
                "arguments": arguments,
                "cursor": TypeID.encode(segment, as: .segment),
                "maxAgeMs": 300_000,
            ]
            let error = try #require(Self.json(server.handleLine(Self.request(1, "events/stream", params)))["error"] as? [String: Any])
            #expect(error["code"] as? Int == -32026)
            #expect((error["data"] as? [String: Any])?["feature"] as? String == "maxAgeMs")
            for invalid: Any in [-1, "five minutes", true] {
                params["maxAgeMs"] = invalid
                let reply = try Self.json(server.handleLine(Self.request(1, "events/stream", params)))
                #expect((reply["error"] as? [String: Any])?["code"] as? Int == -32602)
            }
            #expect(lines.messages.isEmpty)
            params["cursor"] = NSNull()
            params["maxAgeMs"] = 300_000
            #expect(server.handleLine(Self.request(2, "events/stream", params)) == nil)
            _ = try await lines.wait { $0.contains(where: Self.isEvent) }
        }

        // MARK: - Helpers

        private static func request(_ id: Any, _ method: String, _ params: [String: Any] = [:]) -> String {
            var params = params
            params["_meta"] = [
                "io.modelcontextprotocol/protocolVersion": "2026-07-28",
                "io.modelcontextprotocol/clientCapabilities": ["extensions": ["io.modelcontextprotocol/events": [:]]],
            ]
            let data = try? JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": id, "method": method, "params": params])
            return String(decoding: data ?? Data(), as: UTF8.self)
        }

        private static func stream(_ id: Any, meeting: UUID, cursor: String? = nil, heartbeatMs: Int? = nil) -> String {
            var params: [String: Any] = ["name": name, "arguments": ["meeting_id": TypeID.encode(meeting, as: .meeting)]]
            params["cursor"] = cursor
            params["heartbeatMs"] = heartbeatMs
            return request(id, "events/stream", params)
        }

        private static func json(_ line: String?) throws -> [String: Any] {
            let line = try #require(line)
            return try #require(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        }

        private static func params(_ message: [String: Any]) -> [String: Any] {
            message["params"] as? [String: Any] ?? [:]
        }

        private static func subscription(_ message: [String: Any]) -> Any? {
            (params(message)["_meta"] as? [String: Any])?["io.modelcontextprotocol/subscriptionId"]
        }

        private static func isEvent(_ message: [String: Any]) -> Bool {
            message["method"] as? String == "notifications/events/event"
        }
    }

    /// Blocks only the background resolver, until the test observes liveness and releases every reader.
    final class BlockingTranscriptResolver: Sendable {
        private let gate = DispatchGroup()
        private let state = Mutex((calls: 0, released: false))

        init() { gate.enter() }

        var callCount: Int { state.withLock { $0.calls } }

        func read() throws -> Data {
            state.withLock { $0.calls += 1 }
            gate.wait()
            throw TextContentError.offline
        }

        func release() {
            let release = state.withLock { state in
                guard !state.released else { return false }
                state.released = true
                return true
            }
            if release { gate.leave() }
        }
    }

    /// Lines the server writes from the request loop and the poll thread.
    final class Lines: Sendable {
        private let lines = Mutex<[String]>([])

        var append: @Sendable (String) -> Void {
            { [self] line in lines.withLock { $0.append(line) } }
        }

        var messages: [[String: Any]] {
            lines.withLock { $0 }.compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
        }

        @MainActor
        func wait(until condition: ([[String: Any]]) -> Bool) async throws -> [[String: Any]] {
            let deadline = ContinuousClock.now.advanced(by: .seconds(5))
            while ContinuousClock.now < deadline {
                let current = messages
                if condition(current) { return current }
                try await Task.sleep(for: .milliseconds(10))
            }
            let current = messages
            #expect(condition(current), "Expected stream messages did not arrive: \(current)")
            return current
        }
    }

    /// Two workspaces in a WAL file database, which the read-only helper opens while the app writes, as in production.
    struct EventsFixture {
        let databaseURL: URL
        let manager: AppDatabaseManager
        let workspaceA = UUID.v7()
        let workspaceB = UUID.v7()
        let meetingA1 = UUID.v7()
        let meetingA2 = UUID.v7()
        let meetingB1 = UUID.v7()
        let now = Date(timeIntervalSince1970: 1_776_384_000)

        init() throws {
            databaseURL = URL.temporaryDirectory.appending(path: "dahlia-mcp-events-\(UUID.v7().uuidString).sqlite")
            manager = try AppDatabaseManager(path: databaseURL.path, usesDatabasePool: true)
            try manager.dbQueue.write { [self] db in
                for (workspace, meetings) in [(workspaceA, [meetingA1, meetingA2]), (workspaceB, [meetingB1])] {
                    let path = URL.temporaryDirectory.appending(path: workspace.uuidString).path
                    try WorkspaceRecord(id: workspace, path: path, name: "W", createdAt: now, lastOpenedAt: now).insert(db)
                    for meeting in meetings {
                        try MeetingRecord(
                            id: meeting, workspaceId: workspace, projectId: nil, name: "M", status: .ready,
                            duration: nil, createdAt: now, updatedAt: now
                        ).insert(db)
                    }
                }
            }
        }

        func server(
            lines: Lines = Lines(),
            workspaceID: UUID? = nil,
            accountScope: MCPAccountScope? = nil,
            textResolver: (@Sendable (UUID, TextBrokerRequest) throws -> Data)? = nil
        ) throws -> DahliaMCPServer {
            let server = try DahliaMCPServer(
                databaseURL: databaseURL,
                workspaceID: workspaceID,
                accountScope: accountScope,
                textResolver: textResolver
            )
            server.emit = lines.append
            server.eventPollInterval = 0.01
            return server
        }

        func write(_ updates: (Database) throws -> Void) throws {
            try manager.dbQueue.write(updates)
        }

        @discardableResult
        func addSegment(meeting: UUID, text: String, startedAfter seconds: TimeInterval = 0) throws -> UUID {
            let content = TranscriptContent(
                from: TranscriptSegment(startTime: now.addingTimeInterval(seconds), text: text, isConfirmed: true),
                meetingId: meeting
            )
            try write { db in try content.insert(db) }
            return content.id
        }
    }
#endif
