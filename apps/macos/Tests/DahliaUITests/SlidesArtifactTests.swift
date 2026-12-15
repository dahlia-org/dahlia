import AppKit
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB
@testable import DahliaDomain
@testable import DahliaMCPServerLib
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    struct SlidesArtifactTests {
        struct Fixture {
            let databaseURL = URL.temporaryDirectory.appending(path: "dahlia-slides-\(UUID.v7().uuidString).sqlite")
            let manager: AppDatabaseManager
            let workspaceA = UUID.v7()
            let workspaceB = UUID.v7()
            let meetingA = UUID.v7()
            let meetingA2 = UUID.v7()
            let meetingB = UUID.v7()

            init() throws {
                manager = try AppDatabaseManager.migratedFile(path: databaseURL.path, usesDatabasePool: true)
                let now = Date.now
                try manager.dbQueue.write { [self] db in
                    for workspace in [workspaceA, workspaceB] {
                        try WorkspaceRecord(id: workspace, path: nil, name: "W", createdAt: now, lastOpenedAt: now).insert(db)
                    }
                    for (meeting, workspace) in [(meetingA, workspaceA), (meetingA2, workspaceA), (meetingB, workspaceB)] {
                        try MeetingRecord(
                            id: meeting, workspaceId: workspace, projectId: nil, name: "M", status: .ready,
                            duration: nil, createdAt: now, updatedAt: now
                        ).insert(db)
                    }
                }
            }

            func server(allowsWrites: Bool = true, workspaceID: UUID? = nil) throws -> DahliaMCPServer {
                let server = try DahliaMCPServer(databaseURL: databaseURL, workspaceID: workspaceID, allowsWrites: allowsWrites, isAppInternal: true)
                _ = server.handleLine(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
                return server
            }
        }

        static func call(_ server: DahliaMCPServer, _ name: String, _ arguments: [String: Any]) throws -> [String: Any] {
            try MeetingCanvasMCPTests.call(server, name, arguments)
        }

        static func content(_ result: [String: Any]) throws -> [String: Any] {
            try #require(result["structuredContent"] as? [String: Any])
        }

        static func errorCode(_ result: [String: Any]) -> String? {
            ((result["structuredContent"] as? [String: Any])?["error"] as? [String: Any])?["code"] as? String
        }

        static func page(_ title: String, link: String? = nil) -> [String: Any] {
            var page: [String: Any] = ["title": title]
            if let link { page["body"] = [["type": "text", "text": "[next](#\(link))"]] }
            return page
        }

        static func mtg(_ id: UUID) -> String { TypeID.encode(id, as: .meeting) }

        static func pageIDs(_ content: [String: Any]) -> [String] {
            (content["pages"] as? [[String: Any]])?.compactMap { $0["page_id"] as? String } ?? []
        }

        static func revisions(_ content: [String: Any]) -> [Int] {
            (content["pages"] as? [[String: Any]])?.compactMap { $0["revision"] as? Int } ?? []
        }

        @Test(arguments: [false, true], [false, true])
        func externalMCPHidesSlidesAndRejectsDirectAccess(allowsWrites: Bool, scoped: Bool) throws {
            let fixture = try Fixture()
            let server = try DahliaMCPServer(
                databaseURL: fixture.databaseURL, workspaceID: scoped ? fixture.workspaceA : nil, allowsWrites: allowsWrites
            )
            _ = server.handleLine(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
            func rpc(_ method: String, _ arguments: [String: Any] = [:], modern: Bool = false) throws -> [String: Any] {
                var params = arguments
                if modern {
                    params["_meta"] = [
                        "io.modelcontextprotocol/protocolVersion": "2026-07-28",
                        "io.modelcontextprotocol/clientCapabilities": [:],
                    ] as [String: Any]
                }
                let data = try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 1, "method": method, "params": params])
                let reply = try #require(server.handleLine(String(decoding: data, as: UTF8.self)))
                return try #require(JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [String: Any])
            }
            for modern in [false, true] {
                let list = try #require(rpc("tools/list", modern: modern)["result"] as? [String: Any])
                let tools = try #require(list["tools"] as? [[String: Any]])
                #expect(tools.contains { $0["name"] as? String == "get_meeting_canvas" })
                #expect(!tools.contains { ($0["name"] as? String)?.contains("slides") == true })
                for name in ["list_slides", "get_slides", "get_slides_image", "update_slides"] {
                    let reply = try rpc("tools/call", ["name": name, "arguments": [:]], modern: modern)
                    #expect((reply["error"] as? [String: Any])?["code"] as? Int == -32602)
                }
                let resources = try #require(rpc("resources/list", modern: modern)["result"] as? [String: Any])
                #expect(!String(describing: resources).contains("skill://dahlia/slides/"))
                for path in ["SKILL.md", "references/authoring.md", "references/components.md"] {
                    let reply = try rpc("resources/read", ["uri": "skill://dahlia/slides/\(path)"], modern: modern)
                    #expect(reply["error"] != nil)
                }
            }
            let skills = try #require(rpc("skills/list", modern: true)["result"] as? [String: Any])
            #expect(!String(describing: skills).contains("skill://dahlia/slides/"))
            #expect(try rpc("skills/get", ["uri": "skill://dahlia/slides/SKILL.md"], modern: true)["error"] != nil)
            let discovery = try rpc("server/discover", modern: true)
            #expect(!String(describing: discovery).contains("skill://dahlia/slides/"))
        }

        @Test
        func internalMCPExposesSlideToolsAndSkill() throws {
            let fixture = try Fixture()
            let server = try fixture.server()
            #expect(server.skills.contains { $0.name == "slides" })
            let names = Set(server.workspaceToolDefinitions.compactMap { $0["name"]?.stringValue })
            #expect(MCPToolCatalog.slidesToolNames.isSubset(of: names))
            let external = try MCPCommandLineOptions(arguments: ["--write", "--telemetry-origin", "codexChat"])
            #expect(!external.isAppInternal)
        }

        @Test
        func preparedUpdateDoesNotOverwriteConcurrentEditsOrDeletedMeetings() throws {
            let fixture = try Fixture()
            let store = try MeetingAccessStore(databaseURL: fixture.databaseURL, workspaceID: fixture.workspaceA, allowsWrites: true)
            let created = try store.updateSlides(artifactID: nil, meetingID: fixture.meetingA, operations: [.object(["title": .string("Initial")])])
            let prepared = try store.prepareSlidesUpdate(
                artifactID: created.state.id, meetingID: nil, operations: [.object(["insert": .array([.object(["title": .string("Prepared")])])])]
            )
            _ = try store.updateSlides(artifactID: created.state.id, meetingID: nil, operations: [.object(["title": .string("Concurrent")])])
            #expect(throws: MeetingAccessError.slidesRevisionConflict) { try store.saveSlidesUpdate(prepared) }
            let saved = try store.slides(artifactID: created.state.id, pageIDs: nil)
            #expect(saved.title == "Concurrent" && saved.pages.isEmpty && saved.revision == 2)

            let newDeck = try store.prepareSlidesUpdate(
                artifactID: nil, meetingID: fixture.meetingA2, operations: [.object(["title": .string("Deleted meeting")])]
            )
            try fixture.manager.dbQueue.write { db in try db.execute(sql: "DELETE FROM meetings WHERE id = ?", arguments: [fixture.meetingA2]) }
            #expect(throws: MeetingAccessError.meetingNotFound) { try store.saveSlidesUpdate(newDeck) }
            #expect(try store.listSlides(meetingID: nil, limit: 100).count == 1)
        }

        @Test
        func insertCreatesTheArtifactInTheMeetingsWorkspaceAndGetReturnsBodies() throws {
            let fixture = try Fixture()
            let server = try fixture.server()
            let created = try Self.content(Self.call(server, "update_slides", [
                "meeting_id": Self.mtg(fixture.meetingA),
                "operations": [["title": "Weekly"], ["insert": [Self.page("One"), Self.page("Two")]]],
            ]))
            let artifactID = try #require(created["artifact_id"] as? String)
            #expect(artifactID.hasPrefix("art_"))
            #expect(created["slides_url"] as? String == "dahlia://artifacts/\(artifactID)")
            let inserted = try #require(created["inserted_page_ids"] as? [String])
            #expect(inserted.count == 2 && inserted.allSatisfy { $0.hasPrefix("page_") })
            #expect(Self.pageIDs(created) == inserted && created["revision"] as? Int == 1)
            #expect(created["meeting_ids"] as? [String] == [Self.mtg(fixture.meetingA)])
            let stored = try fixture.manager.dbQueue.read { db in try ArtifactRecord.fetchOne(db, key: TypeID.decode(artifactID, as: .artifact)) }
            #expect(stored?.workspaceId == fixture.workspaceA && stored?.title == "Weekly" && stored?.apiVersion == "slides/v1")

            let read = try Self.content(Self.call(server, "get_slides", ["artifact_id": artifactID, "page_ids": [inserted[1]]]))
            let pages = try #require(read["pages"] as? [[String: Any]])
            #expect(pages[0]["body"] == nil && (pages[1]["body"] as? [String: Any])?["title"] as? String == "Two")
            #expect(read["title"] as? String == "Weekly")
        }

        @Test
        func imageSnapshotKeepsBodiesAndOrderFromOneRevision() throws {
            let fixture = try Fixture()
            let store = try MeetingAccessStore(databaseURL: fixture.databaseURL, workspaceID: fixture.workspaceA, allowsWrites: true)
            let created = try store.updateSlides(artifactID: nil, meetingID: fixture.meetingA, operations: [
                .object(["insert": .array([.object(["title": .string("A")]), .object(["title": .string("B")])])]),
            ])
            let first = created.insertedPageIDs[0], second = created.insertedPageIDs[1]
            let snapshot = try store.slides(artifactID: created.state.id, pageIDs: nil)
            _ = try store.updateSlides(artifactID: created.state.id, meetingID: nil, operations: [
                .object(["move": .string(TypeID.encode(second, as: .page)), "before": .string(TypeID.encode(first, as: .page))]),
                .object(["insert": .array([.object(["title": .string("C")])])]),
                .object(["delete": .string(TypeID.encode(first, as: .page))]),
            ])
            let current = try store.slides(artifactID: created.state.id, pageIDs: nil)
            #expect(snapshot.pages.map(\.id) == [first, second])
            #expect(snapshot.pages.map { $0.body?.objectValue?["title"]?.stringValue } == ["A", "B"])
            #expect(current.pages.first?.id == second)
            #expect(current.pages.map { $0.body?.objectValue?["title"]?.stringValue } == ["B", "C"])
            #expect(current.revision > snapshot.revision)
            #expect(try store.slides(artifactID: created.state.id, pageIDs: []).pages.allSatisfy { $0.body == nil })
        }

        @Test
        func updateMoveAndDeleteKeepUnchangedPageRevisions() throws {
            let fixture = try Fixture()
            let server = try fixture.server()
            let created = try Self.content(Self.call(server, "update_slides", [
                "meeting_id": Self.mtg(fixture.meetingA), "operations": [["insert": [Self.page("A"), Self.page("B"), Self.page("C")]]],
            ]))
            let artifactID = try #require(created["artifact_id"] as? String)
            let ids = try #require(created["inserted_page_ids"] as? [String])
            let (pageA, pageB, pageC) = (ids[0], ids[1], ids[2])
            let moved = try Self.content(Self.call(server, "update_slides", [
                "artifact_id": artifactID, "operations": [["move": pageC, "before": pageA]],
            ]))
            #expect(Self.pageIDs(moved) == [pageC, pageA, pageB] && Self.revisions(moved) == [1, 1, 1] && moved["revision"] as? Int == 2)

            let updated = try Self.content(Self.call(server, "update_slides", [
                "artifact_id": artifactID,
                "operations": [
                    ["update": ["id": pageB, "title": "B2"], "after": pageC],
                    ["delete": pageA],
                    ["insert": [Self.page("D")], "after": pageB],
                ],
            ]))
            let pageD = try #require((updated["inserted_page_ids"] as? [String])?.first)
            #expect(Self.pageIDs(updated) == [pageC, pageB, pageD] && Self.revisions(updated) == [1, 2, 1])
        }

        @Test
        func creationNeedsAWorkspaceAndLinksStayInIt() throws {
            let fixture = try Fixture()
            let server = try fixture.server()
            let missing = try Self.call(server, "update_slides", ["operations": [["insert": [Self.page("A")]]]])
            #expect((missing["message"] as? String)?.contains("workspace_id") == true)
            let mismatched = try Self.call(server, "update_slides", [
                "workspace_id": TypeID.encode(fixture.workspaceB, as: .workspace), "meeting_id": Self.mtg(fixture.meetingA),
                "operations": [["insert": [Self.page("A")]]],
            ])
            #expect(Self.errorCode(mismatched) == "not_found")

            let created = try Self.content(Self.call(server, "update_slides", [
                "workspace_id": TypeID.encode(fixture.workspaceA, as: .workspace), "operations": [["insert": [Self.page("A")]]],
            ]))
            let artifactID = try #require(created["artifact_id"] as? String)
            #expect((created["meeting_ids"] as? [String])?.isEmpty == true)
            let outside = try Self.call(server, "update_slides", [
                "artifact_id": artifactID, "operations": [["link_meeting": Self.mtg(fixture.meetingB)]],
            ])
            #expect(Self.errorCode(outside) == "not_found")
            let linked = try Self.content(Self.call(server, "update_slides", [
                "artifact_id": artifactID,
                "operations": [
                    ["link_meeting": Self.mtg(fixture.meetingA)],
                    ["link_meeting": Self.mtg(fixture.meetingA2)],
                    ["unlink_meeting": Self.mtg(fixture.meetingB)],
                ],
            ]))
            #expect(Set(linked["meeting_ids"] as? [String] ?? []) == [Self.mtg(fixture.meetingA), Self.mtg(fixture.meetingA2)])

            // Deleting a meeting removes only its link.
            _ = try fixture.manager.dbQueue.write { db in try MeetingRecord.deleteOne(db, key: fixture.meetingA) }
            let after = try Self.content(Self.call(server, "get_slides", ["artifact_id": artifactID]))
            #expect(after["meeting_ids"] as? [String] == [Self.mtg(fixture.meetingA2)] && Self.pageIDs(after).count == 1)
            let listed = try Self.content(Self.call(server, "list_slides", ["meeting_id": Self.mtg(fixture.meetingA2)]))
            #expect((listed["artifacts"] as? [[String: Any]])?.first?["artifact_id"] as? String == artifactID)
        }

        @Test
        func invalidOperationsRejectTheWholeCallAndBrokenLinksAreReported() throws {
            let fixture = try Fixture()
            let server = try fixture.server()
            let created = try Self.content(Self.call(server, "update_slides", [
                "meeting_id": Self.mtg(fixture.meetingA), "operations": [["insert": [Self.page("A")]]],
            ]))
            let artifactID = try #require(created["artifact_id"] as? String)
            let first = try #require((created["inserted_page_ids"] as? [String])?.first)
            for page in [
                ["title": "x", "raw": ["zebra": false]],
                ["title": "x", "apiVersion": "slides/v1"],
                ["body": [["type": "image", "src": "/Users/someone/secret.png", "h": 1]]],
            ] as [[String: Any]] {
                let failed = try Self.call(server, "update_slides", [
                    "artifact_id": artifactID, "operations": [["title": "Changed"], ["insert": [page]]],
                ])
                #expect(Self.errorCode(failed) == "invalid_input")
            }
            let unchanged = try Self.content(Self.call(server, "get_slides", ["artifact_id": artifactID]))
            #expect(unchanged["revision"] as? Int == 1 && (unchanged["title"] as? String)?.isEmpty == true)

            let linked = try Self.content(Self.call(server, "update_slides", [
                "artifact_id": artifactID,
                "operations": [["update": ["id": first, "title": "A", "body": [["type": "text", "text": "[x](#page_00000000000000000000000000)"]]]]],
            ]))
            let broken = try #require(linked["broken_links"] as? [[String: Any]])
            #expect(broken.count == 1 && broken[0]["page_id"] as? String == first)
            let next = try #require((Self.content(Self.call(server, "update_slides", [
                "artifact_id": artifactID, "operations": [["insert": [Self.page("B")]]],
            ]))["inserted_page_ids"] as? [String])?.first)
            let fixed = try Self.content(Self.call(server, "update_slides", [
                "artifact_id": artifactID, "operations": [["update": ["id": first].merging(Self.page("A", link: next)) { $1 }]],
            ]))
            #expect((fixed["broken_links"] as? [Any])?.isEmpty == true)
        }

        @Test
        func pagesSavedByDahlia203StayAndTheArtifactStaysWritable() throws {
            let fixture = try Fixture()
            let artifact = UUID.v7()
            let saved = #"{"title":"a","body":[{"type":"card","head":"b","text":"c","fill":"RED_SOFT"}]}"#
            try fixture.manager.dbQueue.write { db in
                try ArtifactRecord(
                    id: artifact, workspaceId: fixture.workspaceA, kind: "slides", apiVersion: "slides/v1", title: "Old",
                    header: #"{"theme":"navy"}"#, revision: 1, createdAt: .now, updatedAt: .now
                ).insert(db)
                try ArtifactPageRecord(id: .v7(), artifactId: artifact, position: 0, body: saved, revision: 1, updatedAt: .now).insert(db)
            }
            let server = try fixture.server()
            let id = TypeID.encode(artifact, as: .artifact)
            let old = ["title": "old", "body": [["type": "card", "head": "x", "text": "y"]]] as [String: Any]
            let rejected = try Self.call(server, "update_slides", ["artifact_id": id, "operations": [["insert": [old]]]])
            #expect(Self.errorCode(rejected) == "invalid_input")
            let page = ["title": "new", "body": [["type": "card", "title": "x", "text": "y", "backgroundColor": "ACCENT_SOFT"]]] as [String: Any]
            let operations: [[String: Any]] = [["insert": [page]], ["header": ["theme": "white"]]]
            #expect(try Self.call(server, "update_slides", ["artifact_id": id, "operations": operations])["isError"] as? Bool == false)
            let pages = try #require(Self.content(Self.call(server, "get_slides", ["artifact_id": id]))["pages"] as? [[String: Any]])
            #expect(pages.count == 2)
            let body = try fixture.manager.dbQueue.read { db in
                try String.fetchOne(db, sql: "SELECT body FROM artifact_pages WHERE artifactId = ? ORDER BY position LIMIT 1", arguments: [artifact])
            }
            #expect(body == saved)
        }

        /// The helper answers on its worker thread while the main thread renders, as `dahlia-mcp` does.
        @Test
        func imageShowsOnePageAsTheWindowDrawsIt() throws {
            let fixture = try Fixture()
            let server = try fixture.server()
            server.slidesPageURL = ResourceLocator.testApplication.url(forResource: "slides-surface", withExtension: "html")
            let created = try Self.content(Self.call(server, "update_slides", [
                "meeting_id": Self.mtg(fixture.meetingA),
                "operations": [["insert": [
                    Self.page("Cover"),
                    ["title": "流れを 1 本にする", "body": [["type": "card", "title": "a", "text": "b", "backgroundColor": "PANEL"]]],
                ]]],
            ]))
            let artifactID = try #require(created["artifact_id"] as? String)
            let second = try #require((created["inserted_page_ids"] as? [String])?.last)
            let result = try Self.call(server, "get_slides_image", ["artifact_id": artifactID, "page_id": second])
            let image = try #require((result["content"] as? [[String: Any]])?.last, "\(result)")
            #expect(image["type"] as? String == "image" && image["mimeType"] as? String == "image/webp", "\(result)")
            let pixels = try #require(NSBitmapImageRep(data: Data(base64Encoded: image["data"] as? String ?? "") ?? Data()))
            #expect(pixels.pixelsWide == 1920 && pixels.pixelsHigh == 1080)
            let colors = Set((0 ..< 40).map { pixels.colorAt(x: 1920 * $0 / 40, y: 300) })
            #expect(colors.count > 1)
            let missing = try Self.call(server, "get_slides_image", ["artifact_id": artifactID, "page_id": TypeID.encode(.v7(), as: .page)])
            #expect(Self.errorCode(missing) == "invalid_input")
        }

        @Test
        func readsWorkWithoutWriteAccessAndWritesStayInScope() throws {
            let fixture = try Fixture()
            let created = try Self.content(Self.call(fixture.server(), "update_slides", [
                "meeting_id": Self.mtg(fixture.meetingA), "operations": [["insert": [Self.page("A")]]],
            ]))
            let artifactID = try #require(created["artifact_id"] as? String)
            let readOnly = try fixture.server(allowsWrites: false)
            let names = try MeetingCanvasMCPTests.toolNames(readOnly)
            #expect(names.isSuperset(of: ["list_slides", "get_slides", "get_slides_image"]) && !names.contains("update_slides"))
            #expect(try Self.call(readOnly, "get_slides", ["artifact_id": artifactID])["isError"] as? Bool == false)
            let grouped = try Self.content(Self.call(readOnly, "list_slides", [:]))
            #expect((grouped["workspaces"] as? [Any])?.count == 2)

            let scoped = try fixture.server(workspaceID: fixture.workspaceB)
            #expect(try Self.call(scoped, "get_slides", ["artifact_id": artifactID])["isError"] as? Bool == true)
            let write = try Self.call(scoped, "update_slides", ["artifact_id": artifactID, "operations": [["title": "x"]]])
            #expect(Self.errorCode(write) == "not_found")
        }

        @Test
        func migrationKeepsExistingRowsAndArtifactsFollowTheirWorkspace() throws {
            let queue = try DatabaseQueue(configuration: AppDatabaseManager.configuration())
            try AppDatabaseManager.migrator.migrate(queue, upTo: "v73_agentTimers")
            let workspace = UUID.v7()
            let meeting = UUID.v7()
            try queue.write { db in
                try db.execute(
                    sql: "INSERT INTO workspaces (id, name, createdAt, lastOpenedAt) VALUES (?, 'Kept', ?, ?)",
                    arguments: [workspace, Date.now, Date.now]
                )
                try MeetingRecord(
                    id: meeting, workspaceId: workspace, projectId: nil, name: "Kept", status: .ready, duration: nil,
                    createdAt: .now, updatedAt: .now
                ).insert(db)
            }
            try AppDatabaseManager.migrator.migrate(queue)
            let artifact = UUID.v7()
            try queue.write { db in
                #expect(try MeetingRecord.fetchOne(db, key: meeting)?.name == "Kept")
                try ArtifactRecord(
                    id: artifact, workspaceId: workspace, kind: "slides", apiVersion: "slides/v1", title: "T", header: "{}",
                    revision: 1, createdAt: .now, updatedAt: .now
                ).insert(db)
                try ArtifactPageRecord(id: .v7(), artifactId: artifact, position: 0, body: "{}", revision: 1, updatedAt: .now).insert(db)
                try MeetingArtifactRecord(meetingId: meeting, artifactId: artifact, createdAt: .now).insert(db)
                #expect(try Row.fetchAll(db, sql: "PRAGMA foreign_key_check").isEmpty)
                #expect(try AppDatabaseManager.hasExpectedCurrentSchema(db))
                _ = try WorkspaceRecord.deleteOne(db, key: workspace)
                #expect(try ArtifactRecord.fetchCount(db) == 0 && ArtifactPageRecord.fetchCount(db) == 0 && MeetingArtifactRecord.fetchCount(db) == 0)
            }
        }

        @Test
        func newWorkspaceRestoreRewritesPageLinks() throws {
            let old = UUID.v7()
            let new = UUID.v7()
            let other = TypeID.encode(.v7(), as: .page)
            let body = #"{"body":[{"text":"[a](#\#(TypeID.encode(old, as: .page))) [b](#\#(other))","type":"text"}]}"#
            let rewritten = try WorkspaceBackupTransfer.remapPageLinks(body, pages: [old.databaseValue: new.databaseValue])
            #expect(rewritten.contains(TypeID.encode(new, as: .page)) && rewritten.contains(other))
            #expect(!rewritten.contains(TypeID.encode(old, as: .page)))
        }
    }

    @MainActor
    struct SlidesWindowTests {
        @Test
        func standaloneWindowFitsSmallScreensWithoutChangingTheViewportRatio() {
            #expect(SlidesWindowView.initialSize(in: CGSize(width: 1728, height: 1084)) == SlidesWindowView.defaultSize)
            #expect(SlidesWindowView.defaultSize.width == 1440)
            for visible in [CGSize(width: 1280, height: 800), CGSize(width: 1440, height: 800)] {
                let size = SlidesWindowView.initialSize(in: visible)
                let viewportHeight = size.height - DahliaDesign.windowHeaderHeight - 1
                #expect(size.width <= visible.width)
                #expect(size.height <= visible.height)
                #expect(abs(size.width / viewportHeight - 16 / 9) < 0.000001)
            }
            #expect(SlidesWindowView.initialSize(in: CGSize(width: 1280, height: 800)).width == 1280)
            #expect(SlidesWindowView.initialSize(in: CGSize(width: 1440, height: 800)).height == 800)
        }

        @Test
        func linksRoundTripPublicIDsAndAcceptUUIDs() throws {
            let id = UUID.v7()
            let url = SlidesLink.url(artifactID: id)
            #expect(url.absoluteString == "dahlia://artifacts/\(TypeID.encode(id, as: .artifact))")
            #expect(SlidesLink.artifactID(from: url) == id)
            #expect(try SlidesLink.artifactID(from: #require(URL(string: "dahlia://artifacts/\(id.uuidString)"))) == id)
            #expect(try SlidesLink.artifactID(from: #require(URL(string: "dahlia://meetings/\(id.uuidString)/canvas"))) == nil)
            #expect(ChatWebSurface.decision(url: url, isMainFrame: true, isLinkClick: true) == .open(url))
        }

        @Test
        func modelsReadPagesInOrderAndListOnlyLinkedSlidesForAMeeting() async throws {
            let fixture = try SlidesArtifactTests.Fixture()
            let server = try fixture.server()
            let created = try SlidesArtifactTests.content(SlidesArtifactTests.call(server, "update_slides", [
                "meeting_id": SlidesArtifactTests.mtg(fixture.meetingA),
                "operations": [
                    ["title": "Deck"],
                    ["header": ["theme": "blue"]],
                    ["insert": [SlidesArtifactTests.page("A"), SlidesArtifactTests.page("B")]],
                ],
            ]))
            let artifactID = try TypeID.decode(#require(created["artifact_id"] as? String), as: .artifact)
            let pages = try #require(created["inserted_page_ids"] as? [String])
            _ = try SlidesArtifactTests.call(server, "update_slides", [
                "artifact_id": TypeID.encode(artifactID, as: .artifact), "operations": [["move": pages[1], "before": pages[0]]],
            ])
            _ = try SlidesArtifactTests.call(server, "update_slides", [
                "workspace_id": TypeID.encode(fixture.workspaceA, as: .workspace), "operations": [["title": "Unlinked"]],
            ])

            let model = SlidesArtifactModel()
            model.show(artifactID: artifactID, store: ArtifactPresentationStore(database: fixture.manager.dbQueue))
            #expect(await pollUntil { model.isLoaded })
            let deck = try #require(model.deck)
            #expect(deck.title == "Deck" && deck.header == .object(["theme": .string("blue")]))
            #expect(deck.pages.map { TypeID.encode($0.id, as: .page) } == [pages[1], pages[0]])

            let all = SlidesListModel()
            all.show(workspaceID: fixture.workspaceA, store: ArtifactPresentationStore(database: fixture.manager.dbQueue))
            #expect(await pollUntil { all.items.count == 2 })
            #expect(Set(all.items.map(\.title)) == ["Deck", "Unlinked"])
            let linked = SlidesListModel()
            linked.show(
                workspaceID: fixture.workspaceA,
                meetingID: fixture.meetingA,
                store: ArtifactPresentationStore(database: fixture.manager.dbQueue)
            )
            #expect(await pollUntil { !linked.items.isEmpty })
            #expect(linked.items.map(\.title) == ["Deck"] && linked.items.first?.pageCount == 2)

            try await all.delete(artifactID)
            #expect(await pollUntil { all.items.map(\.title) == ["Unlinked"] })
            // The open window follows the deletion through its local observation.
            #expect(await pollUntil { model.deck == nil })
        }

        @Test
        func workspacePagesBelongToTheProjectsSectionAndKeepHistory() {
            let navigation = MainWindowNavigation(openMainWindow: {})
            for location in [MainWindowLocation.workspaceHome, .artifacts] {
                #expect(location.section == .projects && !location.isWorkspaceIndependent)
            }
            navigation.recordNavigation(to: .workspaceHome)
            navigation.recordNavigation(to: .artifacts)
            #expect(navigation.section == .projects && navigation.currentLocation == .artifacts && navigation.canGoBack)
        }

        @Test
        func recentMeetingsListTheLatestUpdatedOfTheWorkspace() async throws {
            let fixture = try SlidesArtifactTests.Fixture()
            try await fixture.manager.dbQueue.write { db in
                for (offset, id) in [fixture.meetingA, fixture.meetingA2].enumerated() {
                    try db.execute(
                        sql: "UPDATE meetings SET name = ?, updatedAt = ? WHERE id = ?",
                        arguments: ["M\(offset)", Date(timeIntervalSinceNow: Double(offset) * 60), id]
                    )
                }
            }
            let model = RecentMeetingsModel()
            model.show(workspaceID: fixture.workspaceA, store: WorkspaceReadStore(database: fixture.manager.dbQueue))
            #expect(await pollUntil { model.items.count == 2 })
            #expect(model.items.map(\.name) == ["M1", "M0"])
        }
    }
#endif
