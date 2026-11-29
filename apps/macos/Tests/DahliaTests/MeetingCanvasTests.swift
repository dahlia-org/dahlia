import AppKit
import DahliaRuntimeSupport
import Foundation
import GRDB
import WebKit
@testable import Dahlia
@testable import DahliaMeetingAccess

#if canImport(Testing)
    import Testing

    struct MeetingCanvasTests {
        @Test
        func deepLinksRoundTripPublicIDsAndAcceptUUIDs() throws {
            let meetingID = UUID.v7()
            let url = MeetingCanvasLink.url(meetingID: meetingID)
            #expect(url.absoluteString == "dahlia://meetings/\(TypeID.encode(meetingID, as: .meeting))/canvas")
            #expect(MeetingCanvasLink.meetingID(from: url) == meetingID)
            #expect(try MeetingCanvasLink.meetingID(from: #require(URL(string: "dahlia://meetings/\(meetingID)/canvas"))) == meetingID)
            for invalid in [
                "https://meetings/\(meetingID)/canvas", "dahlia://meetings/no-id/canvas",
                "dahlia://meetings/\(TypeID.encode(meetingID, as: .workspace))/canvas",
                "dahlia://meetings/\(meetingID)/notes", "dahlia://meetings/\(meetingID)/canvas/extra",
            ] {
                #expect(try MeetingCanvasLink.meetingID(from: #require(URL(string: invalid))) == nil)
            }
        }

        /// Every component and key of `canvas/v1`.
        static var allComponents: [[String: Any]] { [
            ["id": "intro", "type": "text", "text": "**Goal**: ship [the plan](https://example.com)\n- one\n- two", "tone": "muted"],
            ["id": "tag", "type": "label", "text": "Draft", "tone": "accent"],
            ["id": "now", "type": "card", "head": "Now", "text": "Deadline", "tone": "caution"],
            ["id": "decisions", "type": "list", "head": "Decided", "items": ["A", "B"], "ordered": true, "tone": "positive"],
            ["id": "open", "type": "stat", "value": "3", "unit": "items", "label": "Open", "tone": "critical"],
            ["id": "terms", "type": "table", "rows": [["Term", "Meaning"], ["UC", "Unity Catalog"]], "header": true],
            ["id": "cmd", "type": "code", "text": "uv run", "title": "Terminal"],
            ["id": "kpi", "type": "row", "items": [["type": "stat", "value": "1"], ["type": "card", "head": "Owner"]]],
            ["id": "cards", "type": "grid", "cols": 2, "items": [["type": "label", "text": "x"], ["type": "text", "text": "y"]]],
            ["id": "raw", "type": "html", "html": "<b>raw</b>", "height": 120],
        ] }

        static func values(_ objects: [[String: Any]]) throws -> [JSONValue] {
            try JSONDecoder().decode(Array<JSONValue>.self, from: JSONSerialization.data(withJSONObject: objects))
        }

        static func error(_ operations: [[String: Any]], on canvas: MeetingCanvas = MeetingCanvas()) throws -> String? {
            var canvas = canvas
            do {
                try canvas.apply(values(operations))
                return nil
            } catch let error as MeetingCanvasError {
                return error.message
            }
        }

        @Test
        func everyComponentValidatesAndRoundTrips() throws {
            var canvas = MeetingCanvas()
            try canvas.apply(Self.values(Self.allComponents.map { ["upsert": $0] } + [["title": "Weekly"]]))
            let decoded = try MeetingCanvas(data: canvas.data())
            #expect(decoded == canvas)
            #expect(decoded.title == "Weekly")
            #expect(decoded.blockIDs == Self.allComponents.compactMap { $0["id"] as? String })
            #expect(Set(Self.allComponents.compactMap { $0["type"] as? String }) == Set(MeetingCanvas.types))
        }

        @Test
        func invalidBlocksAreRejectedWithTheirLocation() throws {
            func upsert(_ block: [String: Any]) throws -> String? { try Self.error([["title": "t"], ["upsert": block]]) }
            #expect(try upsert(["id": "a", "type": "chart"])?.hasPrefix("operations[1].upsert: type must be one of") == true)
            #expect(try upsert(["id": "a", "type": "text", "text": "x", "color": "#ff0000"])
                == #"operations[1].upsert (text): unknown key "color""#)
            #expect(try upsert(["id": "a", "type": "stat"]) == #"operations[1].upsert (stat): missing "value""#)
            #expect(try upsert(["type": "text", "text": "x"]) == "operations[1].upsert (text): id must be 1 to 64 letters, digits, - or _")
            #expect(try upsert(["id": "a", "type": "row", "items": [["id": "b", "type": "text", "text": "x"]]])
                == "operations[1].upsert.items[0] (text): only top-level blocks have an id")
            #expect(try upsert(["id": "a", "type": "grid", "items": [["type": "html", "html": "x"]]])
                == "operations[1].upsert.items[0] (html): row, grid, and html are top-level blocks only")
            #expect(try upsert(["id": "a", "type": "table", "rows": [["a", "b"], ["c"]]])?.contains("same number of cells") == true)
            #expect(try upsert(["id": "a", "type": "stat", "value": 3]) == "operations[1].upsert (stat): value must be a string")
            #expect(try upsert(["id": "a", "type": "card", "tone": "accent"]) == "operations[1].upsert (card): needs head or text")
            #expect(try upsert(["id": "a", "type": "text", "text": "x", "tone": "red"])?.contains("tone must be one of") == true)
        }

        @Test
        func operationsReplaceInPlaceMoveAndDelete() throws {
            var canvas = MeetingCanvas()
            func text(_ id: String, _ text: String = "x") -> [String: Any] { ["id": id, "type": "text", "text": text] }
            try canvas.apply(Self.values([["upsert": text("a")], ["upsert": text("b")], ["upsert": text("c")]]))
            try canvas.apply(Self.values([["upsert": text("b", "changed")]]))
            #expect(canvas.blockIDs == ["a", "b", "c"])
            #expect(canvas.blocks[1].objectValue?["text"]?.stringValue == "changed")
            try canvas.apply(Self.values([["upsert": text("c"), "before": "a"], ["upsert": text("d"), "after": "c"]]))
            #expect(canvas.blockIDs == ["c", "d", "a", "b"])
            try canvas.apply(Self.values([["upsert": text("b"), "after": "c"], ["delete": "d"], ["delete": "missing"]]))
            #expect(canvas.blockIDs == ["c", "b", "a"])

            #expect(try Self.error([["upsert": text("x"), "after": "missing"]], on: canvas) == "operations[0].after: no other block has this id")
            #expect(try Self.error([["upsert": text("a"), "after": "a"]], on: canvas) == "operations[0].after: no other block has this id")
            #expect(try Self.error([["upsert": text("x"), "after": "a", "before": "b"]], on: canvas) == "operations[0]: use either after or before")
            #expect(try Self.error([["delete": "a", "title": "t"]], on: canvas)?.hasPrefix("operations[0]: delete takes") == true)
            #expect(try Self.error([["move": "a"]], on: canvas) == "operations[0]: each operation needs upsert, delete, or title")
            #expect(try Self.error([]) == "operations must contain 1 to 50 items")
        }

        /// The bundled skill's worked examples are what agents copy, so each must be a valid first call.
        @Test
        func bundledSkillExamplesAreValidCalls() throws {
            let skill = try #require(DahliaBundledSkills.url(named: "meeting-canvas"))
            var count = 0
            for path in ["SKILL.md", "references/patterns.md", "references/html-recipes.md"] {
                let content = try String(contentsOf: skill.appending(path: path), encoding: .utf8)
                for match in content.matches(of: /```json\n([\s\S]*?)```/) {
                    let call = try #require(JSONDecoder().decode(JSONValue.self, from: Data(match.1.utf8)).objectValue)
                    var canvas = MeetingCanvas()
                    try canvas.apply(#require(call["operations"]?.arrayValue))
                    count += 1
                }
            }
            #expect(count == 10)
        }

        @Test
        func canvasLimitsBlocksAndBytes() throws {
            var canvas = MeetingCanvas()
            for start in stride(from: 0, to: 200, by: 50) {
                try canvas.apply(Self.values((start ..< start + 50).map { ["upsert": ["id": "b\($0)", "type": "label", "text": "x"]] }))
            }
            #expect(try Self.error([["upsert": ["id": "extra", "type": "label", "text": "x"]]], on: canvas)
                == "The Canvas would have more than 200 blocks")
            var large = MeetingCanvas()
            try large.apply(Self.values([["upsert": ["id": "big", "type": "text", "text": String(repeating: "x", count: MeetingCanvas.maximumBytes)]]]))
            #expect(throws: MeetingCanvasError.self) { try large.data() }
        }
    }

    struct MeetingCanvasMCPTests {
        struct Fixture {
            let databaseURL = URL.temporaryDirectory.appending(path: "dahlia-canvas-\(UUID.v7().uuidString).sqlite")
            let manager: AppDatabaseManager
            let workspaceA = UUID.v7()
            let workspaceB = UUID.v7()
            let meetingA = UUID.v7()
            let meetingB = UUID.v7()

            init() throws {
                manager = try AppDatabaseManager(path: databaseURL.path, usesDatabasePool: true)
                let now = Date.now
                try manager.dbQueue.write { [self] db in
                    for (workspace, meeting) in [(workspaceA, meetingA), (workspaceB, meetingB)] {
                        try WorkspaceRecord(id: workspace, path: nil, name: "W", createdAt: now, lastOpenedAt: now).insert(db)
                        try MeetingRecord(
                            id: meeting, workspaceId: workspace, projectId: nil, name: "M", status: .ready,
                            duration: nil, createdAt: now, updatedAt: now
                        ).insert(db)
                    }
                }
            }

            func server(allowsWrites: Bool = true, workspaceID: UUID? = nil) throws -> DahliaMCPServer {
                let server = try DahliaMCPServer(databaseURL: databaseURL, workspaceID: workspaceID, allowsWrites: allowsWrites)
                _ = server.handleLine(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
                return server
            }
        }

        /// The `result` of a tools/call, or the JSON-RPC `error`.
        static func call(_ server: DahliaMCPServer, _ name: String, _ arguments: [String: Any]) throws -> [String: Any] {
            let request = try JSONSerialization.data(withJSONObject: [
                "jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": name, "arguments": arguments],
            ])
            let line = try #require(server.handleLine(String(decoding: request, as: UTF8.self)))
            let response = try #require(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
            return try #require((response["result"] ?? response["error"]) as? [String: Any])
        }

        static func update(_ server: DahliaMCPServer, _ meetingID: UUID, _ operations: [[String: Any]]) throws -> [String: Any] {
            try call(server, "update_meeting_canvas", ["meeting_id": TypeID.encode(meetingID, as: .meeting), "operations": operations])
        }

        static func label(_ id: String) -> [String: Any] { ["upsert": ["id": id, "type": "label", "text": id]] }

        static func toolNames(_ server: DahliaMCPServer) throws -> Set<String> {
            let line = try #require(server.handleLine(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#))
            let response = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
            let tools = (response?["result"] as? [String: Any])?["tools"] as? [[String: Any]] ?? []
            return Set(tools.compactMap { $0["name"] as? String })
        }

        @Test
        func updatesCreateTheCanvasAndGetReturnsIt() throws {
            let fixture = try Fixture()
            let server = try fixture.server()
            let meetingID = TypeID.encode(fixture.meetingA, as: .meeting)
            let empty = try #require(Self.call(server, "get_meeting_canvas", ["meeting_id": meetingID])["structuredContent"] as? [String: Any])
            #expect(empty["revision"] as? Int == 0 && (empty["block_ids"] as? [String])?.isEmpty == true)

            let first = try #require(Self.update(server, fixture.meetingA, [Self.label("a"), ["title": "Weekly"]])["structuredContent"] as? [String: Any])
            #expect(first["meeting_id"] as? String == meetingID)
            #expect(first["canvas_url"] as? String == MeetingCanvasLink.url(meetingID: fixture.meetingA).absoluteString)
            #expect(first["revision"] as? Int == 1 && first["block_ids"] as? [String] == ["a"])
            #expect(first["canvas"] == nil)
            let second = try #require(Self.update(server, fixture.meetingA, [Self.label("b")])["structuredContent"] as? [String: Any])
            #expect(second["revision"] as? Int == 2 && second["block_ids"] as? [String] == ["a", "b"])

            let stored = try #require(Self.call(server, "get_meeting_canvas", ["meeting_id": meetingID])["structuredContent"] as? [String: Any])
            let canvas = try #require(stored["canvas"] as? [String: Any])
            #expect(stored["canvas_url"] as? String == first["canvas_url"] as? String)
            #expect(canvas["apiVersion"] as? String == "canvas/v1" && canvas["title"] as? String == "Weekly")
            #expect((canvas["blocks"] as? [[String: Any]])?.compactMap { $0["id"] as? String } == ["a", "b"])
        }

        @Test
        func invalidOperationRejectsTheWholeCall() throws {
            let fixture = try Fixture()
            let server = try fixture.server()
            _ = try Self.update(server, fixture.meetingA, [Self.label("a")])
            let failed = try Self.update(server, fixture.meetingA, [Self.label("b"), ["upsert": ["id": "c", "type": "chart"]]])
            #expect(failed["isError"] as? Bool == true)
            let error = (failed["structuredContent"] as? [String: Any])?["error"] as? [String: Any]
            #expect(error?["code"] as? String == "invalid_input")
            #expect((error?["message"] as? String)?.hasPrefix("operations[1].upsert: type must be one of") == true)
            let body = try fixture.manager.dbQueue.read { db in try MeetingCanvasRecord.fetchOne(db, key: fixture.meetingA) }
            #expect(body?.revision == 1)
            #expect(try MeetingCanvas(data: Data(#require(body).body.utf8)).blockIDs == ["a"])
        }

        @Test
        func callSizeIsBoundedBeforeTheWrite() throws {
            let fixture = try Fixture()
            let server = try fixture.server()
            let tooMany = try Self.update(server, fixture.meetingA, (0 ... 50).map { Self.label("b\($0)") })
            #expect((tooMany["message"] as? String)?.contains("1 to 50 operations") == true)
            let big = String(repeating: "x", count: MeetingCanvas.maximumBytes)
            let tooLarge = try Self.update(server, fixture.meetingA, [["upsert": ["id": "a", "type": "text", "text": big]]])
            #expect((tooLarge["message"] as? String)?.contains("at most 1048576 bytes") == true)
            #expect(try fixture.manager.dbQueue.read { db in try MeetingCanvasRecord.fetchCount(db) } == 0)
        }

        @Test
        func writesNeedWriteAccessAndStayInScope() throws {
            let fixture = try Fixture()
            let readOnly = try fixture.server(allowsWrites: false)
            #expect(try Self.toolNames(readOnly).contains("get_meeting_canvas"))
            #expect(try !Self.toolNames(readOnly).contains("update_meeting_canvas"))
            #expect(try Self.toolNames(fixture.server()).isSuperset(of: ["get_meeting_canvas", "update_meeting_canvas"]))

            let scoped = try fixture.server(workspaceID: fixture.workspaceB)
            let outside = try Self.update(scoped, fixture.meetingA, [Self.label("a")])
            #expect(((outside["structuredContent"] as? [String: Any])?["error"] as? [String: Any])?["code"] as? String == "not_found")
            let read = try Self.call(scoped, "get_meeting_canvas", ["meeting_id": TypeID.encode(fixture.meetingA, as: .meeting)])
            #expect(read["isError"] as? Bool == true)
            #expect(try fixture.manager.dbQueue.read { db in try MeetingCanvasRecord.fetchCount(db) } == 0)
        }

        @Test
        func updateAfterTheUserDeletesStartsAFreshCanvas() throws {
            let fixture = try Fixture()
            let server = try fixture.server()
            _ = try Self.update(server, fixture.meetingA, [Self.label("a"), Self.label("b")])
            _ = try fixture.manager.dbQueue.write { db in try MeetingCanvasRecord.deleteOne(db, key: fixture.meetingA) }
            let next = try #require(Self.update(server, fixture.meetingA, [Self.label("c")])["structuredContent"] as? [String: Any])
            #expect(next["revision"] as? Int == 1 && next["block_ids"] as? [String] == ["c"])
        }

        @Test
        func migrationKeepsMeetingsAndCanvasFollowsMeetingDeletion() throws {
            let queue = try DatabaseQueue(configuration: AppDatabaseManager.configuration())
            try AppDatabaseManager.migrator.migrate(queue, upTo: "v70_schemaScaling")
            let workspace = UUID.v7()
            let meeting = UUID.v7()
            let now = Date.now
            try queue.write { db in
                try WorkspaceRecord(id: workspace, path: nil, name: "W", createdAt: now, lastOpenedAt: now).insert(db)
                try MeetingRecord(
                    id: meeting, workspaceId: workspace, projectId: nil, name: "Kept", status: .ready,
                    duration: nil, createdAt: now, updatedAt: now
                ).insert(db)
            }
            try AppDatabaseManager.migrator.migrate(queue)
            try queue.write { db in
                #expect(try MeetingRecord.fetchOne(db, key: meeting)?.name == "Kept")
                #expect(try AppDatabaseManager.hasExpectedCurrentSchema(db))
                try MeetingCanvasRecord(meetingId: meeting, body: "{}", revision: 1, createdAt: now, updatedAt: now).insert(db)
                _ = try MeetingRecord.deleteOne(db, key: meeting)
                #expect(try MeetingCanvasRecord.fetchCount(db) == 0)
            }
        }
    }

    @MainActor
    @Suite(.serialized)
    struct MeetingCanvasNotificationTests {
        @Test(.timeLimit(.minutes(1)))
        func helperUpdatePostsTheMeetingNotification() async throws {
            let fixture = try MeetingCanvasMCPTests.Fixture()
            let server = try fixture.server()
            let center = DistributedNotificationCenter.default()
            let (notifications, continuation) = AsyncStream<Void>.makeStream()
            let observer = center.addObserver(
                forName: DahliaMeetingCanvasChangeNotification.name(meetingID: fixture.meetingA), object: nil, queue: nil
            ) { _ in continuation.yield() }
            defer {
                center.removeObserver(observer)
                continuation.finish()
            }
            var iterator = notifications.makeAsyncIterator()
            _ = try MeetingCanvasMCPTests.update(server, fixture.meetingA, [MeetingCanvasMCPTests.label("a")])
            #expect(await iterator.next() != nil)
        }
    }

    @MainActor
    @Suite(.serialized)
    struct MeetingCanvasDisplayTests {
        @Test
        func chatMarkdownPreservesAndHandlesTheCanvasLinkInThisApp() throws {
            let meetingID = UUID.v7()
            let url = MeetingCanvasLink.url(meetingID: meetingID)
            let markdown = try AttributedString(markdown: "[キャンバスを開く](\(url.absoluteString))")
            #expect(markdown.runs.first?.link == url)
            let view = ChatSelectableTextView.makeConfigured()
            var opened: [UUID] = []
            view.openAppLink = { link in
                guard let id = MeetingCanvasLink.meetingID(from: link) else { return false }
                opened.append(id)
                return true
            }
            view.clicked(onLink: url, at: 0)
            view.clicked(onLink: url.absoluteString, at: 0)
            #expect(opened == [meetingID, meetingID])
        }

        @Test
        func initialMissingCanvasPublishesResolvedAbsenceAfterLoading() async throws {
            let fixture = try MeetingCanvasMCPTests.Fixture()
            let model = MeetingCanvasModel()
            model.show(meetingID: fixture.meetingA, dbQueue: fixture.manager.dbQueue)
            #expect(!model.isLoaded)
            #expect(await pollUntil { model.isLoaded })
            #expect(model.isLoaded && model.canvas == nil)
            model.show(meetingID: fixture.meetingB, dbQueue: fixture.manager.dbQueue)
            #expect(!model.isLoaded)
            #expect(await pollUntil { model.isLoaded })
            #expect(model.isLoaded && model.canvas == nil)
        }

        @Test(.timeLimit(.minutes(1)))
        func deletionUpdatesOtherOpenCanvasViews() async throws {
            let fixture = try MeetingCanvasMCPTests.Fixture()
            _ = try MeetingCanvasMCPTests.update(fixture.server(), fixture.meetingA, [MeetingCanvasMCPTests.label("a")])
            let main = MeetingCanvasModel()
            let popup = MeetingCanvasModel()
            for model in [main, popup] {
                model.show(meetingID: fixture.meetingA, dbQueue: fixture.manager.dbQueue)
                #expect(await pollUntil { model.isLoaded })
                #expect(model.canvas?.blockIDs == ["a"])
            }
            try await main.delete()
            #expect(await pollUntil { main.canvas == nil })
            #expect(await pollUntil { popup.canvas == nil })
        }

        @Test
        func deletionReloadsACanvasRecreatedBeforeItsContinuationResumes() async throws {
            let fixture = try MeetingCanvasMCPTests.Fixture()
            let meetingID = fixture.meetingA
            let originalBody = try String(decoding: MeetingCanvas(title: "Original").data(), as: UTF8.self)
            try await fixture.manager.dbQueue.write { db in
                try MeetingCanvasRecord(
                    meetingId: meetingID, body: originalBody, revision: 1, createdAt: .now, updatedAt: .now
                ).insert(db)
            }
            let model = MeetingCanvasModel()
            model.show(meetingID: fixture.meetingA, dbQueue: fixture.manager.dbQueue)
            #expect(await pollUntil { model.isLoaded })
            let body = try String(decoding: MeetingCanvas(title: "Recreated").data(), as: UTF8.self)
            // Recreate immediately after DELETE commits, before the writer returns to the deletion task.
            try await fixture.manager.dbQueue.writeWithoutTransaction { db in
                db.afterNextTransaction { db in
                    try? MeetingCanvasRecord(
                        meetingId: meetingID, body: body, revision: 1, createdAt: .now, updatedAt: .now
                    ).insert(db)
                    // Deliver the notification's reload before the deletion continuation can clear it.
                    // The main actor is free because delete() awaits the asynchronous database write.
                    DispatchQueue.main.sync {
                        MainActor.assumeIsolated { model.reload() }
                    }
                }
            }
            try await model.delete()
            #expect(await pollUntil { model.canvas?.title == "Recreated" })
        }

        @Test(.timeLimit(.minutes(1)), arguments: [false, true])
        func meetingRenameAndDeletionUpdateOpenCanvasViews(bulkDeletion: Bool) async throws {
            let fixture = try MeetingCanvasMCPTests.Fixture()
            _ = try MeetingCanvasMCPTests.update(fixture.server(), fixture.meetingA, [MeetingCanvasMCPTests.label("a")])
            let model = MeetingCanvasModel()
            model.show(meetingID: fixture.meetingA, dbQueue: fixture.manager.dbQueue)
            #expect(await pollUntil { model.isLoaded })
            let repository = MeetingRepository(dbQueue: fixture.manager.dbQueue)
            try repository.renameMeeting(id: fixture.meetingA, newName: "Renamed")
            #expect(await pollUntil { model.meetingName == "Renamed" })
            if bulkDeletion {
                try repository.deleteMeetings(ids: [fixture.meetingA])
            } else {
                try repository.deleteMeeting(id: fixture.meetingA)
            }
            #expect(await pollUntil { model.canvas == nil && model.meetingName == nil })
        }

        @Test(.timeLimit(.minutes(1)), arguments: ["project", "workspace"])
        func parentDeletionClearsTheOpenCanvas(parent: String) async throws {
            let fixture = try MeetingCanvasMCPTests.Fixture()
            let repository = MeetingRepository(dbQueue: fixture.manager.dbQueue)
            let project = try repository.createProject(
                workspaceId: fixture.workspaceA, parentProjectId: nil, name: "Parent", description: "", projectType: nil
            )
            try await fixture.manager.dbQueue.write { db in
                try db.execute(sql: "UPDATE meetings SET projectId = ? WHERE id = ?", arguments: [project.id, fixture.meetingA])
            }
            _ = try MeetingCanvasMCPTests.update(fixture.server(), fixture.meetingA, [MeetingCanvasMCPTests.label("a")])
            let model = MeetingCanvasModel()
            model.show(meetingID: fixture.meetingA, dbQueue: fixture.manager.dbQueue)
            #expect(await pollUntil { model.canvas?.blockIDs == ["a"] })
            if parent == "project" {
                _ = try repository.deleteProjectHierarchy(
                    projectId: project.id, workspaceId: fixture.workspaceA, meetingDisposition: .deleteMeetings
                )
            } else {
                try repository.deleteWorkspace(id: fixture.workspaceA)
            }
            #expect(await pollUntil { model.canvas == nil && model.meetingName == nil })
        }

        @Test(.timeLimit(.minutes(1)))
        func openingAMeetingShowsItsCanvasAndFollowsHelperUpdates() async throws {
            let fixture = try MeetingCanvasMCPTests.Fixture()
            let server = try fixture.server()
            // Written while the meeting was not shown, as by an agent while the app was closed.
            _ = try MeetingCanvasMCPTests.update(server, fixture.meetingA, [MeetingCanvasMCPTests.label("before")])
            let model = MeetingCanvasModel()
            model.show(meetingID: fixture.meetingA, dbQueue: fixture.manager.dbQueue)
            #expect(await pollUntil { model.isLoaded })
            #expect(model.canvas?.blockIDs == ["before"])

            _ = try MeetingCanvasMCPTests.update(server, fixture.meetingA, [MeetingCanvasMCPTests.label("after")])
            #expect(await pollUntil { model.canvas?.blockIDs == ["before", "after"] })

            try await model.delete()
            #expect(await pollUntil { model.canvas == nil })
            #expect(try await fixture.manager.dbQueue.read { db in try MeetingCanvasRecord.fetchCount(db) } == 0)
        }

        @Test
        func aReadForTheMeetingBeforeASwitchIsDiscarded() async throws {
            let fixture = try MeetingCanvasMCPTests.Fixture()
            _ = try MeetingCanvasMCPTests.update(try fixture.server(), fixture.meetingA, [MeetingCanvasMCPTests.label("a")])
            let model = MeetingCanvasModel()
            model.show(meetingID: fixture.meetingA, dbQueue: fixture.manager.dbQueue)
            let stale = model.loading
            model.show(meetingID: fixture.meetingB, dbQueue: fixture.manager.dbQueue)
            #expect(model.canvas == nil)
            await stale?.value
            #expect(await pollUntil { model.isLoaded })
            #expect(model.canvas == nil && model.meetingID == fixture.meetingB)
        }

        @Test
        func navigationLoadsOnlyThePageAndOpensClickedWebLinksInTheBrowser() throws {
            let page = try #require(Bundle.appModule.url(forResource: "canvas-surface", withExtension: "html"))
            let web = try #require(URL(string: "https://example.com/doc"))
            func decision(_ url: URL?, main: Bool = true, click: Bool = true) -> CanvasWebSurface.NavigationDecision {
                CanvasWebSurface.decision(url: url, isMainFrame: main, isLinkClick: click)
            }
            #expect(decision(page, click: false) == .allow)
            #expect(decision(URL(string: "about:srcdoc"), main: false, click: false) == .allow)
            #expect(decision(web) == .openInBrowser(web))
            // A link inside an html block, a navigation nobody clicked, and other schemes do nothing.
            #expect(decision(web, main: false) == .cancel)
            #expect(decision(web, click: false) == .cancel)
            #expect(decision(URL(string: "mailto:a@example.com")) == .cancel)
            #expect(decision(URL(string: "file:///etc/hosts"), main: false) == .cancel)
            #expect(decision(URL(string: "about:blank")) == .cancel)
        }

        @Test(.timeLimit(.minutes(1)))
        func pageRebuildsOnlyChangedBlocksAndIsolatesHTML() async throws {
            let harness = Harness()
            defer { harness.stop() }
            var canvas = MeetingCanvas()
            try canvas.apply(MeetingCanvasTests.values([
                MeetingCanvasMCPTests.label("a"), MeetingCanvasMCPTests.label("b"),
                ["upsert": [
                    "id": "raw", "type": "html", "height": 80,
                    "html": "<p id=p>static</p><script>document.body.dataset.ran = '1'</script><img src='canvas-probe://load/x.png'>",
                ]],
            ]))
            harness.show(canvas)
            #expect(await harness.waitFor("document.querySelectorAll('#blocks > .block').length === 3"))
            _ = try await harness.webView.evaluateJavaScript("document.querySelector('[data-block-id=a]').dataset.kept = '1'; true")
            try canvas.apply(MeetingCanvasTests.values([["upsert": ["id": "b", "type": "label", "text": "changed"]], ["title": "T"]]))
            harness.show(canvas)
            #expect(await harness.waitFor("document.querySelector('[data-block-id=b]').textContent === 'changed'"))
            #expect(try await harness.evaluate("document.querySelector('[data-block-id=a]').dataset.kept") as? String == "1")
            #expect(try await harness.evaluate("document.getElementById('title').textContent") as? String == "T")

            #expect(await harness.waitFor("document.querySelector('iframe').contentDocument?.getElementById('p') != null"))
            #expect(try await harness.evaluate("document.querySelector('iframe').contentDocument.body.dataset.ran ?? 'no'") as? String == "no")
            #expect(harness.probe.requests.isEmpty)
        }

        @MainActor private final class Probe: NSObject, WKURLSchemeHandler {
            private(set) var requests: [URL] = []
            func webView(_: WKWebView, start task: any WKURLSchemeTask) {
                if let url = task.request.url { requests.append(url) }
                task.didFailWithError(URLError(.cancelled))
            }

            func webView(_: WKWebView, stop _: any WKURLSchemeTask) {}
        }

        @MainActor private final class Harness {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
            let webView: WKWebView
            let probe = Probe()
            let coordinator = CanvasWebSurface(contentID: UUID(), canvas: MeetingCanvas()).makeCoordinator()
            let meetingID = UUID()

            init() {
                window.isReleasedWhenClosed = false
                let configuration = WKWebViewConfiguration()
                configuration.userContentController.add(coordinator, name: "canvas")
                // Any load the html block attempts would reach this handler; the page's policy must stop it first.
                configuration.setURLSchemeHandler(probe, forURLScheme: "canvas-probe")
                webView = WKWebView(frame: window.contentLayoutRect, configuration: configuration)
                webView.navigationDelegate = coordinator
                window.contentView = webView
                coordinator.view = webView
                coordinator.load()
            }

            func show(_ canvas: MeetingCanvas) {
                coordinator.parent = CanvasWebSurface(contentID: meetingID, canvas: canvas)
                coordinator.send()
            }

            func evaluate(_ script: String) async throws -> Any? {
                try await webView.evaluateJavaScript(script)
            }

            func waitFor(_ script: String) async -> Bool {
                await pollUntil { (try? await self.evaluate(script)) as? Bool == true }
            }

            func stop() {
                webView.configuration.userContentController.removeScriptMessageHandler(forName: "canvas")
                webView.stopLoading()
                window.contentView = nil
                window.close()
            }
        }
    }
#endif
