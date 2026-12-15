import AppKit
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB
import SwiftUI
import WebKit
@testable import DahliaDomain
@testable import DahliaMCPServerLib
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    struct MeetingCanvasTests {
        @Test
        func validatesGraphReferencesWithKumu() throws {
            let source = #"{"apiVersion":"canvas/v1","kind":"canvas","name":"Plan","nodes":[{"id":"a","type":"card","title":"A"}],"edges":[{"id":"ab","from":"a","to":"missing"}]}"#
            let canvas = try MeetingCanvas(data: Data(source.utf8))
            #expect(throws: MeetingCanvasError.self) { try canvas.validate() }
            #expect(throws: MeetingCanvasError.self) {
                try MeetingCanvas(data: Data(#"{"apiVersion":"canvas/v1","blocks":[],"title":"Old"}"#.utf8))
            }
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
                manager = try AppDatabaseManager.migratedFile(path: databaseURL.path, usesDatabasePool: true)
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

            static func forDisplay() async throws -> Self {
                try await Task.detached { try Self() }.value
            }

            func updateLabels(_ ids: String...) async throws {
                try await Task.detached {
                    _ = try MeetingCanvasMCPTests.update(server(), meetingA, ids.map(MeetingCanvasMCPTests.label))
                }.value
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

        static func update(_ server: DahliaMCPServer, _ meetingID: UUID, _ nodes: [[String: Any]]) throws -> [String: Any] {
            try call(server, "update_meeting_canvas", [
                "meeting_id": TypeID.encode(meetingID, as: .meeting),
                "canvas": ["apiVersion": "canvas/v1", "kind": "canvas", "name": "Weekly", "nodes": nodes],
            ])
        }

        static func label(_ id: String) -> [String: Any] { ["id": id, "type": "card", "title": id] }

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
            #expect(empty["revision"] as? Int == 0 && (empty["node_ids"] as? [String])?.isEmpty == true)

            let first = try #require(Self.update(server, fixture.meetingA, [
                Self.label("a"),
            ])["structuredContent"] as? [String: Any])
            #expect(first["meeting_id"] as? String == meetingID)
            #expect(first["canvas_url"] as? String == MeetingCanvasLink.url(meetingID: fixture.meetingA).absoluteString)
            #expect(first["revision"] as? Int == 1 && first["node_ids"] as? [String] == ["a"])
            #expect(first["canvas"] == nil)
            let second = try #require(Self.update(server, fixture.meetingA, [Self.label("b")])["structuredContent"] as? [String: Any])
            #expect(second["revision"] as? Int == 2 && second["node_ids"] as? [String] == ["b"])

            let stored = try #require(Self.call(server, "get_meeting_canvas", ["meeting_id": meetingID])["structuredContent"] as? [String: Any])
            let canvas = try #require(stored["canvas"] as? [String: Any])
            #expect(stored["canvas_url"] as? String == first["canvas_url"] as? String)
            #expect(canvas["apiVersion"] as? String == "canvas/v1" && canvas["name"] as? String == "Weekly")
            #expect((canvas["nodes"] as? [[String: Any]])?.compactMap { $0["id"] as? String } == ["b"])
        }

        @Test
        func invalidNodeRejectsTheWholeBoard() throws {
            let fixture = try Fixture()
            let server = try fixture.server()
            _ = try Self.update(server, fixture.meetingA, [Self.label("a")])
            let failed = try Self.update(server, fixture.meetingA, [Self.label("b"), ["id": "c", "type": "chart"]])
            #expect(failed["isError"] as? Bool == true)
            let error = (failed["structuredContent"] as? [String: Any])?["error"] as? [String: Any]
            #expect(error?["code"] as? String == "invalid_input")
            #expect((error?["message"] as? String)?.contains("canvas.nodes (c)") == true)
            let body = try fixture.manager.dbQueue.read { db in try MeetingCanvasRecord.fetchOne(db, key: fixture.meetingA) }
            #expect(body?.revision == 1)
            #expect(try MeetingCanvas(data: Data(#require(body).body.utf8)).nodeIDs == ["a"])
        }

        @Test
        func callSizeIsBoundedBeforeTheWrite() throws {
            let fixture = try Fixture()
            let server = try fixture.server()
            let tooMany = try Self.update(server, fixture.meetingA, (0 ... 200).map { Self.label("b\($0)") })
            #expect((tooMany["isError"] as? Bool) == true)
            let big = String(repeating: "x", count: MeetingCanvas.maximumBytes)
            let tooLarge = try Self.update(server, fixture.meetingA, [["id": "a", "type": "card", "text": big]])
            #expect((tooLarge["isError"] as? Bool) == true)
            #expect(try fixture.manager.dbQueue.read { db in try MeetingCanvasRecord.fetchCount(db) } == 0)
        }

        @Test
        func writesNeedWriteAccessAndStayInScope() throws {
            let fixture = try Fixture()
            let readOnly = try fixture.server(allowsWrites: false)
            #expect(try Self.toolNames(readOnly).isSuperset(of: ["get_meeting_canvas", "get_meeting_canvas_image"]))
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
            #expect(next["revision"] as? Int == 1 && next["node_ids"] as? [String] == ["c"])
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
            let fixture = try await MeetingCanvasMCPTests.Fixture.forDisplay()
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
            try await fixture.updateLabels("a")
            #expect(await iterator.next() != nil)
        }
    }

    @MainActor
    @Suite(.serialized)
    struct MeetingCanvasDisplayTests {
        @Test
        func chatHandsTheCanvasLinkToThisApp() {
            let meetingID = UUID.v7()
            let url = MeetingCanvasLink.url(meetingID: meetingID)
            // The chat page hands a clicked Canvas link to the app instead of loading it.
            #expect(ChatWebSurface.decision(url: url, isMainFrame: true, isLinkClick: true) == .open(url))
            #expect(MeetingCanvasLink.meetingID(from: url) == meetingID)
        }

        @Test
        func unreadableBoardRequiresDeletionBeforeReplacement() async throws {
            let fixture = try await MeetingCanvasMCPTests.Fixture.forDisplay()
            let legacy = #"{"apiVersion":"canvas/v1","title":"Old","blocks":[{"id":"a","type":"label","text":"Keep this"}]}"#
            try await fixture.manager.dbQueue.write { db in
                try MeetingCanvasRecord(
                    meetingId: fixture.meetingA, body: legacy,
                    revision: 3, createdAt: .now, updatedAt: .now
                ).insert(db)
            }
            let meetingID = TypeID.encode(fixture.meetingA, as: .meeting)
            let model = MeetingCanvasModel()
            let store = MeetingCanvasPresentationStore(database: fixture.manager.dbQueue)
            model.show(meetingID: fixture.meetingA, store: store)
            #expect(await pollUntil { model.readFailed && model.hasCanvas })
            try await Task.detached {
                let server = try fixture.server()
                let failed = try MeetingCanvasMCPTests.call(server, "get_meeting_canvas", ["meeting_id": meetingID])
                #expect(failed["isError"] as? Bool == true)
                let rejected = try MeetingCanvasMCPTests.update(server, fixture.meetingA, [MeetingCanvasMCPTests.label("new")])
                #expect(rejected["isError"] as? Bool == true)
            }.value
            let preserved = try await fixture.manager.dbQueue.read { db in try MeetingCanvasRecord.fetchOne(db, key: fixture.meetingA) }
            #expect(preserved?.body == legacy)
            #expect(preserved?.revision == 3)
            try await model.delete()
            #expect(await pollUntil { model.isLoaded && !model.readFailed && !model.hasCanvas })
            try await Task.detached {
                let server = try fixture.server()
                let board: [String: Any] = [
                    "apiVersion": "canvas/v1", "kind": "canvas", "name": "Map", "layout": "mindmap",
                    "nodes": [MeetingCanvasMCPTests.label("root"), MeetingCanvasMCPTests.label("child")],
                    "edges": [["id": "link", "from": "root", "to": "child"]],
                ]
                let result = try MeetingCanvasMCPTests.call(server, "update_meeting_canvas", ["meeting_id": meetingID, "canvas": board])
                let saved = try #require(result["structuredContent"] as? [String: Any])
                #expect(saved["revision"] as? Int == 1)
                #expect(saved["node_ids"] as? [String] == ["root", "child"])
                let read = try MeetingCanvasMCPTests.call(server, "get_meeting_canvas", ["meeting_id": meetingID])
                let content = try #require(read["structuredContent"] as? [String: Any])
                #expect(content["canvas"] as? NSDictionary == board as NSDictionary)
            }.value
            #expect(await pollUntil { model.canvas?.title == "Map" && !model.readFailed })
        }

        @Test
        func initialMissingCanvasPublishesResolvedAbsenceAfterLoading() async throws {
            let fixture = try await MeetingCanvasMCPTests.Fixture.forDisplay()
            let model = MeetingCanvasModel()
            model.show(meetingID: fixture.meetingA, store: MeetingCanvasPresentationStore(database: fixture.manager.dbQueue))
            #expect(!model.isLoaded)
            #expect(await pollUntil { model.isLoaded })
            #expect(model.isLoaded && model.canvas == nil)
            model.show(meetingID: fixture.meetingB, store: MeetingCanvasPresentationStore(database: fixture.manager.dbQueue))
            #expect(!model.isLoaded)
            #expect(await pollUntil { model.isLoaded })
            #expect(model.isLoaded && model.canvas == nil)
        }

        @Test(.timeLimit(.minutes(1)))
        func deletionUpdatesOtherOpenCanvasViews() async throws {
            let fixture = try await MeetingCanvasMCPTests.Fixture.forDisplay()
            try await fixture.updateLabels("a")
            let main = MeetingCanvasModel()
            let popup = MeetingCanvasModel()
            for model in [main, popup] {
                model.show(meetingID: fixture.meetingA, store: MeetingCanvasPresentationStore(database: fixture.manager.dbQueue))
                #expect(await pollUntil { model.isLoaded })
                #expect(model.canvas?.nodeIDs == ["a"])
            }
            try await main.delete()
            #expect(await pollUntil { main.canvas == nil })
            #expect(await pollUntil { popup.canvas == nil })
        }

        @Test
        func deletionReloadsACanvasRecreatedBeforeItsContinuationResumes() async throws {
            let fixture = try await MeetingCanvasMCPTests.Fixture.forDisplay()
            let meetingID = fixture.meetingA
            let originalBody = #"{"apiVersion":"canvas/v1","kind":"canvas","name":"Original","nodes":[]}"#
            try await fixture.manager.dbQueue.write { db in
                try MeetingCanvasRecord(
                    meetingId: meetingID, body: originalBody, revision: 1, createdAt: .now, updatedAt: .now
                ).insert(db)
            }
            let model = MeetingCanvasModel()
            model.show(meetingID: fixture.meetingA, store: MeetingCanvasPresentationStore(database: fixture.manager.dbQueue))
            #expect(await pollUntil { model.isLoaded })
            let body = #"{"apiVersion":"canvas/v1","kind":"canvas","name":"Recreated","nodes":[]}"#
            // Recreate immediately after DELETE commits, before the writer returns to the deletion task.
            try await fixture.manager.dbQueue.writer.writeWithoutTransaction { db in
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
            let fixture = try await MeetingCanvasMCPTests.Fixture.forDisplay()
            try await fixture.updateLabels("a")
            let model = MeetingCanvasModel()
            model.show(meetingID: fixture.meetingA, store: MeetingCanvasPresentationStore(database: fixture.manager.dbQueue))
            #expect(await pollUntil { model.isLoaded })
            let repository = fixture.manager.dbQueue
            try await MeetingWriteStore(database: repository).renameMeeting(id: fixture.meetingA, newName: "Renamed")
            #expect(await pollUntil { model.meetingName == "Renamed" })
            if bulkDeletion {
                try await MeetingDeletionStore(database: repository).deleteMeetings(ids: [fixture.meetingA])
            } else {
                try await MeetingDeletionStore(database: repository).deleteMeeting(id: fixture.meetingA)
            }
            #expect(await pollUntil { model.canvas == nil && model.meetingName == nil })
        }

        @Test(.timeLimit(.minutes(1)), arguments: ["project", "workspace"])
        func parentDeletionClearsTheOpenCanvas(parent: String) async throws {
            let fixture = try await MeetingCanvasMCPTests.Fixture.forDisplay()
            let repository = fixture.manager.dbQueue
            let project = try ProjectStore(dbQueue: repository).createProject(
                workspaceId: fixture.workspaceA, parentProjectId: nil, name: "Parent", description: "", projectType: nil
            )
            try await fixture.manager.dbQueue.write { db in
                try db.execute(sql: "UPDATE meetings SET projectId = ? WHERE id = ?", arguments: [project.id, fixture.meetingA])
            }
            try await fixture.updateLabels("a")
            let model = MeetingCanvasModel()
            model.show(meetingID: fixture.meetingA, store: MeetingCanvasPresentationStore(database: fixture.manager.dbQueue))
            #expect(await pollUntil { model.canvas?.nodeIDs == ["a"] })
            if parent == "project" {
                try ProjectStore(dbQueue: repository).deleteProjectHierarchy(
                    projectId: project.id, workspaceId: fixture.workspaceA, meetingDisposition: .deleteMeetings
                )
            } else {
                try await MeetingDeletionStore(database: repository).deleteWorkspace(id: fixture.workspaceA)
            }
            #expect(await pollUntil { model.canvas == nil && model.meetingName == nil })
        }

        @Test(.timeLimit(.minutes(1)))
        func openingAMeetingShowsItsCanvasAndFollowsHelperUpdates() async throws {
            let fixture = try await MeetingCanvasMCPTests.Fixture.forDisplay()
            // Written while the meeting was not shown, as by an agent while the app was closed.
            try await fixture.updateLabels("before")
            let model = MeetingCanvasModel()
            model.show(meetingID: fixture.meetingA, store: MeetingCanvasPresentationStore(database: fixture.manager.dbQueue))
            #expect(await pollUntil { model.isLoaded })
            #expect(model.canvas?.nodeIDs == ["before"])

            try await fixture.updateLabels("after")
            #expect(await pollUntil { model.canvas?.nodeIDs == ["after"] })

            try await model.delete()
            #expect(await pollUntil { model.canvas == nil })
            #expect(try await fixture.manager.dbQueue.read { db in try MeetingCanvasRecord.fetchCount(db) } == 0)
        }

        @Test
        func aReadForTheMeetingBeforeASwitchIsDiscarded() async throws {
            let fixture = try await MeetingCanvasMCPTests.Fixture.forDisplay()
            try await fixture.updateLabels("a")
            let model = MeetingCanvasModel()
            model.show(meetingID: fixture.meetingA, store: MeetingCanvasPresentationStore(database: fixture.manager.dbQueue))
            let stale = model.loading
            model.show(meetingID: fixture.meetingB, store: MeetingCanvasPresentationStore(database: fixture.manager.dbQueue))
            #expect(model.canvas == nil)
            await stale?.value
            #expect(await pollUntil { model.isLoaded })
            #expect(model.canvas == nil && model.meetingID == fixture.meetingB)
        }

        @Test
        func navigationLoadsOnlyThePageAndOpensClickedWebLinksInTheBrowser() throws {
            let page = try #require(ResourceLocator.testApplication.url(forResource: "canvas-surface", withExtension: "html"))
            let web = try #require(URL(string: "https://example.com/doc"))
            func decision(_ url: URL?, main: Bool? = true, click: Bool = true) -> CanvasWebSurface.NavigationDecision {
                CanvasWebSurface.decision(url: url, isMainFrame: main, isLinkClick: click)
            }
            #expect(decision(page, click: false) == .allow)
            #expect(decision(URL(string: "about:srcdoc"), main: false, click: false) == .cancel)
            #expect(decision(web) == .openInBrowser(web))
            #expect(decision(web, main: nil) == .openInBrowser(web))
            #expect(decision(web, main: nil, click: false) == .cancel)
            #expect(decision(page, main: nil) == .cancel)
            // A link inside a subframe, a navigation nobody clicked, and other schemes do nothing.
            #expect(decision(web, main: false) == .cancel)
            #expect(decision(web, click: false) == .cancel)
            #expect(decision(URL(string: "mailto:a@example.com")) == .cancel)
            #expect(decision(URL(string: "file:///etc/hosts"), main: false) == .cancel)
            #expect(decision(URL(string: "about:blank")) == .cancel)
        }

        @Test
        func standaloneWindowUsesTheAvailableDisplayAndShowsTheBoard() async throws {
            let size = MeetingCanvasWindowView.initialSize(in: CGSize(width: 2000, height: 1200))
            #expect(size == CGSize(width: 1800, height: 1080))
            #expect(MeetingCanvasWindowView.initialSize(in: CGSize(width: 1000, height: 1600)) == CGSize(width: 900, height: 1440))
            let fixture = try await MeetingCanvasMCPTests.Fixture.forDisplay()
            try await Task.detached {
                let meetingID = TypeID.encode(fixture.meetingA, as: .meeting)
                let board: [String: Any] = [
                    "apiVersion": "canvas/v1", "kind": "canvas", "name": "Plan",
                    "nodes": [
                        ["id": "root", "type": "card", "title": "Root", "text": "[Link](https://example.com/doc)"],
                        MeetingCanvasMCPTests.label("a"), MeetingCanvasMCPTests.label("b"),
                    ],
                    "edges": [["id": "one", "from": "root", "to": "a"], ["id": "two", "from": "root", "to": "b"]],
                ]
                _ = try MeetingCanvasMCPTests.call(fixture.server(), "update_meeting_canvas", ["meeting_id": meetingID, "canvas": board])
            }.value
            // AppKit shrinks a titled window to the screen, and a CI runner's display is narrower than the Canvas.
            final class UnconstrainedWindow: NSWindow {
                override func constrainFrameRect(_ frameRect: NSRect, to _: NSScreen?) -> NSRect { frameRect }
            }
            let window = UnconstrainedWindow(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            let hosting = NSHostingView(rootView: MeetingCanvasWindowView(
                meetingID: fixture.meetingA,
                store: MeetingCanvasPresentationStore(database: fixture.manager.dbQueue)
            )
            .environment(\.resourceLocator, .testApplication)
            .dahliaSimpleWindowStyle())
            window.contentView = hosting
            window.setContentSize(size)
            window.makeKeyAndOrderFront(nil)
            defer {
                window.orderOut(nil)
                window.contentView = nil
                window.close()
            }
            func webView(in view: NSView) -> WKWebView? {
                if let web = view as? WKWebView { return web }
                return view.subviews.lazy.compactMap { webView(in: $0) }.first
            }
            #expect(await pollUntil {
                hosting.layoutSubtreeIfNeeded()
                return webView(in: hosting)?.frame.size == NSSize(width: size.width, height: size.height - DahliaDesign.windowHeaderHeight - 1)
            })
            let web = try #require(webView(in: hosting))
            #expect(await pollUntil {
                await (try? web.evaluateJavaScript("document.querySelector('.kumu-canvas-board')?.textContent.includes('a')")) as? Bool == true
            })
            let coordinator = try #require(web.navigationDelegate as? CanvasWebSurface.Coordinator)
            var openedURL: URL?
            coordinator.openURL = { openedURL = $0 }
            _ = try await web.evaluateJavaScript("""
            document.querySelector('.kumu-canvas-board a[href]').dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true }))
            """)
            #expect(await pollUntil { openedURL?.absoluteString == "https://example.com/doc" })
            _ = try await web.evaluateJavaScript("window.firstBoard = document.querySelector('.kumu-canvas-board'); true")
            #expect(try await web.evaluateJavaScript("""
            window.flowDrawing = firstBoard.innerHTML
            window.mindmap = document.querySelector('.kumu-canvas-layout-toggle button:first-child')
            window.flow = document.querySelector('.kumu-canvas-layout-toggle button:last-child')
            window.directionButton = document.querySelector('.kumu-canvas-layout [data-direction]')
            !document.querySelector('.kumu-canvas-brand') && document.querySelector('.kumu-canvas-title').textContent === 'Plan'
            """) as? Bool == true)
            _ = try await web.evaluateJavaScript("mindmap.click()")
            #expect(await pollUntil {
                await (try? web.evaluateJavaScript("""
                mindmap.ariaPressed === 'true' && directionButton.disabled && firstBoard.innerHTML !== flowDrawing
                """)) as? Bool == true
            })
            let record = try await fixture.manager.dbQueue.read { db in try MeetingCanvasRecord.fetchOne(db, key: fixture.meetingA) }
            #expect(record?.revision == 1)
            _ = try await web.evaluateJavaScript("flow.click()")
            #expect(await pollUntil {
                await (try? web.evaluateJavaScript("flow.ariaPressed === 'true'")) as? Bool == true
            })
            _ = try await web.evaluateJavaScript("directionButton.click()")
            #expect(await pollUntil {
                await (try? web.evaluateJavaScript("directionButton.dataset.direction === 'down'")) as? Bool == true
            })
            try await fixture.updateLabels("revised", "separate")
            #expect(await pollUntil {
                await (try? web.evaluateJavaScript("""
                window.firstBoard === document.querySelector('.kumu-canvas-board') && window.firstBoard.textContent.includes('revised')
                  && directionButton.dataset.direction === 'down'
                """)) as? Bool == true
            })
            _ = try await web.evaluateJavaScript("mindmap.click()")
            #expect(await pollUntil {
                await (try? web.evaluateJavaScript("""
                !!document.querySelector('.kumu-canvas-status [role=alert]') && flow.ariaPressed === 'true'
                  && firstBoard.textContent.includes('revised')
                """)) as? Bool == true
            })
        }

    }
#endif
