import CryptoKit
import DahliaStorage
import Foundation
import GRDB
import ImageIO
@testable import DahliaAI
@testable import DahliaDomain
@testable import DahliaFoundation
@testable import DahliaMCPServerLib
@testable import DahliaUI

// swiftlint:disable file_length
#if canImport(Testing)
    import Testing

    @MainActor
    // swiftlint:disable:next type_body_length
    struct MeetingAccessStoreTests {
        @Test(arguments: [false, true])
        func skillsAreServedThroughSkillsExtension(allowsWrites: Bool) throws {
            let fixture = try Fixture()
            let server = try DahliaMCPServer(databaseURL: fixture.databaseURL, allowsWrites: allowsWrites)
            func rpc(_ method: String, _ params: [String: Any] = [:]) throws -> [String: Any] {
                var params = params
                params["_meta"] = [
                    "io.modelcontextprotocol/protocolVersion": "2026-07-28",
                    "io.modelcontextprotocol/clientInfo": ["name": "Skills test", "version": "1"],
                    "io.modelcontextprotocol/clientCapabilities": [:],
                ] as [String: Any]
                let request = try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 1, "method": method, "params": params])
                let reply = try Self.json(server.handleLine(String(decoding: request, as: UTF8.self)))
                if let result = reply["result"] as? [String: Any] {
                    #expect(result["resultType"] as? String == "complete")
                    #expect(result["ttlMs"] as? Int == 300_000)
                    #expect(result["cacheScope"] as? String == "private")
                }
                return reply
            }
            let discovery = try #require(rpc("server/discover")["result"] as? [String: Any])
            #expect(discovery["supportedVersions"] as? [String] == ["2026-07-28", "2025-06-18"])
            let capabilities = try #require(discovery["capabilities"] as? [String: Any])
            #expect((capabilities["extensions"] as? [String: Any])?["io.modelcontextprotocol/skills"] != nil)
            #expect(capabilities["resources"] != nil)

            let list = try #require(rpc("skills/list")["result"] as? [String: Any])
            #expect(list["resultType"] as? String == "complete")
            let skills = try #require(list["skills"] as? [[String: Any]])
            let names = skills.compactMap { ($0["frontmatter"] as? [String: Any])?["name"] as? String }
            #expect(names == (allowsWrites
                    ? [
                        "dahlia-guide",
                        "meeting-canvas",
                        "meeting-live-follow",
                        "meeting-reviewer",
                        "meeting-search",
                        "projects-optimizer",
                        "summary-editor",
                    ]
                    : ["dahlia-guide", "meeting-live-follow", "meeting-reviewer", "meeting-search", "projects-optimizer"]))

            for skill in skills {
                let uri = try #require(skill["uri"] as? String)
                let name = try #require((skill["frontmatter"] as? [String: Any])?["name"] as? String)
                #expect(uri == "skill://dahlia/\(name)/SKILL.md")
                let manifest = try #require(skill["resources"] as? [[String: Any]])
                #expect(manifest.contains { $0["uri"] as? String == uri })
                for file in manifest {
                    let fileURI = try #require(file["uri"] as? String)
                    let read = try rpc("resources/read", ["uri": fileURI])
                    let text = try #require(
                        ((read["result"] as? [String: Any])?["contents"] as? [[String: Any]])?.first?["text"] as? String
                    )
                    let digest = SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
                    #expect(file["digest"] as? String == "sha256:\(digest)")
                    #expect(file["size"] as? Int == Data(text.utf8).count)
                }
                let get = try rpc("skills/get", ["uri": uri])
                #expect(((get["result"] as? [String: Any])?["skill"] as? [String: Any])?["uri"] as? String == uri)
            }
            #expect(skills.contains {
                ($0["resources"] as? [[String: Any]])?.contains {
                    $0["uri"] as? String == "skill://dahlia/meeting-search/references/search-patterns.md"
                } == true
            })

            let hidden = try rpc("skills/get", ["uri": "skill://dahlia/summary-editor/SKILL.md"])
            let resources = try #require(rpc("resources/list")["result"] as? [String: Any])
            #expect((resources["resources"] as? [[String: Any]])?.count == skills.flatMap { $0["resources"] as? [[String: Any]] ?? [] }.count)
            _ = try rpc("resources/templates/list")
            #expect((hidden["error"] as? [String: Any])?["code"] as? Int == (allowsWrites ? nil : -32602))
        }

        @Test
        func modernMCPIsStatelessAndPreservesLegacyFallback() throws {
            let fixture = try Fixture()
            let server = try DahliaMCPServer(databaseURL: fixture.databaseURL)
            func rpc(_ method: String, _ params: [String: Any]) throws -> [String: Any] {
                let request = try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 1, "method": method, "params": params])
                return try Self.json(server.handleLine(String(decoding: request, as: UTF8.self)))
            }
            let meta: [String: Any] = [
                "io.modelcontextprotocol/protocolVersion": "2026-07-28",
                "io.modelcontextprotocol/clientCapabilities": [:],
            ]
            // Modern tools work without initialize, discovery, or a prior request's capabilities.
            let call = try rpc("tools/call", ["_meta": meta, "name": "list_workspaces"])
            #expect((call["result"] as? [String: Any])?["resultType"] as? String == "complete")
            for method in ["server/discover", "skills/list", "resources/list", "resources/read", "tools/list"] {
                let malformed = try rpc(method, ["_meta": ["io.modelcontextprotocol/protocolVersion": "2026-07-28"]])
                #expect((malformed["error"] as? [String: Any])?["code"] as? Int == -32602)
                let unknown = try rpc(method, ["_meta": [
                    "io.modelcontextprotocol/protocolVersion": "2099-01-01",
                    "io.modelcontextprotocol/clientCapabilities": [:],
                ] as [String: Any]])
                #expect((unknown["error"] as? [String: Any])?["code"] as? Int == -32022)
                #expect(((unknown["error"] as? [String: Any])?["data"] as? [String: Any])?["requested"] as? String == "2099-01-01")
            }
            let legacyCall = try rpc("tools/call", ["name": "list_workspaces"])
            #expect((legacyCall["error"] as? [String: Any])?["code"] as? Int == -32002)
            let initialize = try #require(rpc("initialize", [:])["result"] as? [String: Any])
            #expect(initialize["protocolVersion"] as? String == "2025-06-18")
            #expect((initialize["capabilities"] as? [String: Any])?["extensions"] == nil)
            #expect(initialize["instructions"] is String)
            _ = server.handleLine(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
            #expect(try rpc("tools/call", ["name": "list_workspaces"])["result"] != nil)
            let listing = try #require(rpc("resources/list", [:])["result"] as? [String: Any])
            let uri = try #require((listing["resources"] as? [[String: Any]])?.first?["uri"] as? String)
            let read = try #require(rpc("resources/read", ["uri": uri])["result"] as? [String: Any])
            #expect((read["contents"] as? [[String: Any]])?.first?["text"] != nil)
            #expect(read["resultType"] == nil)
            let modern = try #require(rpc("resources/read", ["uri": uri, "_meta": meta])["result"] as? [String: Any])
            #expect(modern["resultType"] as? String == "complete")
            #expect(try NSDictionary(dictionary: read) == NSDictionary(dictionary: ["contents": #require(modern["contents"])]))
        }

        @Test
        func codexPublicIDsRoundTripThroughMCP() throws {
            let fixture = try Fixture()
            let server = try DahliaMCPServer(databaseURL: fixture.databaseURL, allowsWrites: true)
            _ = server.handleLine(#"{"jsonrpc":"2.0","id":1,"method":"initialize"}"#)
            _ = server.handleLine(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
            func call(_ name: String, _ arguments: [String: Any]) throws -> [String: Any] {
                let bytes = try JSONSerialization.data(withJSONObject: [
                    "jsonrpc": "2.0", "id": 2, "method": "tools/call",
                    "params": ["name": name, "arguments": arguments],
                ])
                let response = try Self.json(server.handleLine(String(decoding: bytes, as: UTF8.self)))
                let result = try #require(response["result"] as? [String: Any])
                #expect(result["isError"] as? Bool == false)
                let body = try #require(result["structuredContent"] as? [String: Any])
                let content = try #require(result["content"] as? [[String: Any]])
                let text = try #require(content.first?["text"] as? String)
                let textBody = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
                #expect(try NSDictionary(dictionary: body) == NSDictionary(dictionary: #require(textBody)))
                return body
            }
            func contextID(_ context: ChatContext, tag: String) throws -> String {
                let prompt = ChatPromptCodec.encode(text: "Review", context: context)
                let start = try #require(prompt.range(of: "<\(tag)>"))
                let end = try #require(prompt.range(of: "</\(tag)>"))
                return String(prompt[start.upperBound ..< end.lowerBound])
            }
            let meetingID = try contextID(.meeting(id: fixture.firstMeetingID, name: "Meeting", calendarEvent: nil), tag: "meeting_id")
            let projectID = try contextID(.project(id: fixture.primaryProjectID, name: "Project", description: ""), tag: "project_id")
            let batch = try call("get_meetings", ["meeting_ids": [meetingID]])
            #expect((batch["errors"] as? [Any])?.isEmpty == true)
            let detail = try #require((batch["meetings"] as? [[String: Any]])?.first)
            let meeting = try #require(detail["meeting"] as? [String: Any])
            #expect(meeting["id"] as? String == meetingID)
            #expect(meeting["project_id"] as? String == projectID)
            let mention = ChatMeetingReference.serializedText(referenceIDs: [fixture.firstMeetingID], draft: "")
            #expect(try ((call(
                "get_meetings",
                ["meeting_ids": [String(mention.dropFirst("meeting:".count))]]
            )["meetings"] as? [[String: Any]])?.first?["meeting"] as? [String: Any])?["id"] as? String == meetingID)
            let projects = try call("get_project", ["project_id": projectID])
            #expect((projects["projects"] as? [[String: Any]])?.first?["project_id"] as? String == projectID)
            let workspace = try #require(detail["workspace"] as? [String: Any])
            let workspaceID = try #require(workspace["id"] as? String)
            let listed = try call("list_workspaces", [:])
            #expect((listed["workspaces"] as? [[String: Any]])?.contains { $0["id"] as? String == workspaceID } == true)
            let grouped = try call("query_meetings", ["limit": 1])
            let groups = try #require(grouped["workspaces"] as? [[String: Any]])
            let group = try #require(groups.first { $0["workspace_id"] as? String == workspaceID })
            let groupResult = try #require(group["result"] as? [String: Any])
            let groupCursor = try #require(groupResult["next_cursor"] as? String)
            let continued = try call("query_meetings", ["workspace_id": workspaceID, "limit": 1, "cursor": groupCursor])
            #expect((continued["meetings"] as? [[String: Any]])?.count == 1)
            let page = try call("query_meetings", ["workspace_id": workspaceID, "project_id": projectID, "limit": 1])
            let cursor = try #require(page["next_cursor"] as? String)
            let next = try call("query_meetings", ["workspace_id": workspaceID, "project_id": projectID, "limit": 1, "cursor": cursor])
            #expect((next["meetings"] as? [[String: Any]])?.count == 1)
            let screenshots = try call(
                "query_screenshots",
                ["meeting_id": meetingID, "from_elapsed_seconds": 0, "to_elapsed_seconds": 100, "limit": 1]
            )
            let screenshot = try #require((screenshots["screenshots"] as? [[String: Any]])?.first)
            let screenshotID = try #require(screenshot["id"] as? String)
            #expect(screenshotID.hasPrefix("att_"))
            #expect(screenshot["meeting_id"] as? String == meetingID)
            let selected = try call("get_screenshots", ["screenshot_ids": [screenshotID, "att_invalid"]])
            let selectedScreenshot = try #require((selected["screenshots"] as? [[String: Any]])?.first)
            #expect(selectedScreenshot["id"] as? String == screenshotID)
            #expect(selectedScreenshot["meeting_id"] as? String == meetingID)
            // A malformed ID fails alone and is echoed as it was sent.
            let selectionErrors = try #require(selected["errors"] as? [[String: Any]])
            #expect(selectionErrors.count == 1)
            #expect(selectionErrors.first?["index"] as? Int == 1)
            #expect(selectionErrors.first?["screenshot_id"] as? String == "att_invalid")
            #expect(selectionErrors.first?["error"] as? String == "invalid_id")
            let screenshotCursor = try #require(screenshots["next_cursor"] as? String)
            let nextScreenshots = try call(
                "query_screenshots",
                ["meeting_id": meetingID, "from_elapsed_seconds": 0, "to_elapsed_seconds": 100, "limit": 1, "cursor": screenshotCursor]
            )
            #expect((nextScreenshots["screenshots"] as? [[String: Any]])?.first?["id"] as? String != screenshotID)
            #expect((detail["summary"] as? String)?.contains("[Screenshot \(TypeID.encode(fixture.firstScreenshotID, as: .attachment)) at") == true)
            #expect(detail["structured_summary"] == nil && detail["summary_version"] == nil)
            let structured = try #require((call(
                "get_meetings",
                ["meeting_ids": [meetingID], "summary_format": "structured"]
            )["meetings"] as? [[String: Any]])?.first)
            #expect(structured["summary"] == nil)
            let document = try #require(structured["structured_summary"])
            let version = try #require(structured["summary_version"] as? String)
            let update = try call(
                "update_meeting_summary",
                ["meeting_id": meetingID, "expected_summary_version": version, "structured_summary": document]
            )
            #expect(update["meeting_id"] as? String == meetingID)
            #expect(update["changed"] as? Bool == false)
        }

        @Test
        func publicMCPUsesTypedIDsAndPreservesDatabaseUUIDs() throws {
            let fixture = try Fixture()
            let server = try DahliaMCPServer(store: fixture.store(workspaceID: fixture.primaryWorkspaceID, allowsWrites: true))
            _ = server.handleLine(#"{"jsonrpc":"2.0","id":1,"method":"initialize"}"#)
            _ = server.handleLine(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
            func call(_ name: String, _ arguments: [String: Any]) throws -> [String: Any] {
                let bytes = try JSONSerialization.data(withJSONObject: [
                    "jsonrpc": "2.0",
                    "id": "opaque-jsonrpc-id",
                    "method": "tools/call",
                    "params": ["name": name, "arguments": arguments],
                ])
                let response = try Self.json(server.handleLine(String(decoding: bytes, as: UTF8.self)))
                #expect(response["id"] as? String == "opaque-jsonrpc-id")
                return response
            }
            func body(_ response: [String: Any]) throws -> [String: Any] {
                let result = try #require(response["result"] as? [String: Any])
                #expect(result["isError"] as? Bool == false)
                return try #require(result["structuredContent"] as? [String: Any])
            }
            let recordingID = UUID.v7()
            let info = TranscriptInfo(
                id: .v7(), startedAt: nil, endedAt: nil,
                metadata: .init(provider: "apple", model: "apple-speech", runs: [
                    .init(startedAt: nil, recordingSessionId: recordingID), .init(startedAt: nil),
                ])
            )
            try fixture.manager.dbQueue.write { try TranscriptRecord(meetingId: fixture.firstMeetingID, info: info).save($0) }
            let meetingID = TypeID.encode(fixture.firstMeetingID, as: .meeting)
            let projectID = TypeID.encode(fixture.primaryProjectID, as: .project)
            let tools = try Self.json(server.handleLine(#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#))
            let definitions = ((tools["result"] as? [String: Any])?["tools"] as? [[String: Any]]) ?? []
            let assignmentTools = definitions.filter {
                ["set_meeting_project_assignment", "remove_meeting_project_assignment"]
                    .contains($0["name"] as? String ?? "")
            }
            #expect(assignmentTools.count == 2)
            #expect(assignmentTools.allSatisfy {
                let annotations = $0["annotations"] as? [String: Any]
                return annotations?["destructiveHint"] as? Bool == true
                    && annotations?["idempotentHint"] as? Bool == true
            })
            let detail = try #require((body(call("get_meetings", ["meeting_ids": [meetingID]]))["meetings"] as? [[String: Any]])?.first)
            #expect((detail["meeting"] as? [String: Any])?["id"] as? String == meetingID)
            #expect((detail["workspace"] as? [String: Any])?["id"] as? String == TypeID.encode(fixture.primaryWorkspaceID, as: .workspace))
            let transcript = try body(call("get_meeting_transcript", ["meeting_id": meetingID, "limit": 1]))
            #expect(((transcript["segments"] as? [[String: Any]])?.first?["id"] as? String)?.hasPrefix("seg_") == true)
            let descriptor = try #require(transcript["transcript"] as? [String: Any])
            let metadata = try #require(descriptor["metadata"] as? [String: Any])
            let runs = try #require(metadata["runs"] as? [[String: Any]])
            #expect(runs.first?["recording_session_id"] as? String == TypeID.encode(recordingID, as: .recording))
            #expect(runs.last?["recording_session_id"] == nil)
            #expect(try fixture.manager.dbQueue.read {
                try TranscriptRecord.current(fixture.firstMeetingID, in: $0)?.metadata?.runs.first?.recordingSessionId
            } == recordingID)
            let cursor = try #require(transcript["next_cursor"] as? String)
            let next = try body(call("get_meeting_transcript", ["meeting_id": meetingID, "limit": 1, "cursor": cursor]))
            #expect((next["segments"] as? [[String: Any]])?.count == 1)

            #expect(descriptor["id"] as? String == TypeID.encode(info.id, as: .transcript))
            let after = try #require(transcript["next_after"] as? String)
            let additions = try body(call("get_meeting_transcript", ["meeting_id": meetingID, "limit": 1, "after": after]))
            #expect((additions["segments"] as? [[String: Any]])?.first?["id"] as? String == (next["segments"] as? [[String: Any]])?
                .first?["id"] as? String)

            let removed = try body(call("remove_meeting_project_assignment", [
                "meeting_id": meetingID,
                "expected_project_id": projectID,
            ]))
            #expect(removed["changed"] as? Bool == true)
            #expect(removed["changed_meeting_ids"] as? [String] == [meetingID])
            #expect(try fixture.manager.dbQueue.read {
                try MeetingRecord.fetchOne($0, key: fixture.firstMeetingID)?.projectId
            } == nil)
            let assigned = try body(call("set_meeting_project_assignment", [
                "meeting_id": meetingID,
                "expected_project_id": NSNull(),
                "project_id": projectID,
            ]))
            #expect(assigned["project_id"] as? String == projectID)
            #expect(try fixture.manager.dbQueue.read {
                try MeetingRecord.fetchOne($0, key: fixture.firstMeetingID)?.projectId
            } == fixture.primaryProjectID)
        }

        @Test
        func createsProjectWithoutALocalExportFolder() throws {
            let fixture = try Fixture()
            try fixture.manager.dbQueue.write { db in
                try db.execute(sql: "UPDATE workspaces SET path = NULL WHERE id = ?", arguments: [fixture.primaryWorkspaceID])
            }
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID, allowsWrites: true)

            let created = try store.createProject(
                name: "Database only",
                parentProjectID: nil,
                projectType: .undefined
            )

            #expect(created.project.name == "Database only")
        }

        @Test
        func projectWorkspaceReadAndWriteOperationsEnforceHierarchyTypeAndRevision() throws {
            let fixture = try Fixture()
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID, allowsWrites: true)

            let initial = try store.queryProjects()
            let root = try #require(initial.projects.first(where: { $0.projectID == fixture.primaryProjectID }))
            #expect(root.path == "Acme")
            #expect(root.explicitType == .undefined)
            #expect(root.effectiveType == .undefined)
            #expect(root.directMeetingCount == 2)
            #expect(throws: MeetingAccessError.projectNotFound) {
                try store.createProject(
                    name: "Cross Workspace",
                    parentProjectID: fixture.otherWorkspaceProjectID,
                    projectType: nil
                )
            }

            let created = try store.createProject(
                name: "Platform",
                parentProjectID: root.projectID,
                projectType: nil,
                description: "Platform work"
            )
            #expect(created.project.path == "Acme/Platform")
            #expect(created.project.isTypeInherited)
            #expect(!FileManager.default.fileExists(
                atPath: fixture.primaryWorkspaceURL.appending(path: "Acme/Platform").path
            ))
            #expect(throws: MeetingAccessError.projectHierarchyTooDeep) {
                try store.createProject(
                    name: "API",
                    parentProjectID: created.project.projectID,
                    projectType: nil
                )
            }
            let otherRoot = try store.createProject(
                name: "Internal",
                parentProjectID: nil,
                projectType: .internal
            )
            #expect(throws: MeetingAccessError.projectHierarchyTooDeep) {
                try store.updateProject(
                    id: root.projectID,
                    update: ProjectUpdate(
                        parent: .project(otherRoot.project.projectID),
                        expectedRevision: root.revision
                    )
                )
            }

            #expect(throws: MeetingAccessError.projectTypeOwnedByRoot) {
                try store.updateProject(
                    id: created.project.projectID,
                    update: ProjectUpdate(projectType: .personal, expectedRevision: created.project.revision)
                )
            }
            #expect(throws: MeetingAccessError.projectConflict("expected revision 999, current revision 1")) {
                try store.updateProject(
                    id: created.project.projectID,
                    update: ProjectUpdate(name: "Renamed", expectedRevision: 999)
                )
            }

            let reparented = try store.updateProject(
                id: created.project.projectID,
                update: ProjectUpdate(
                    parent: .project(otherRoot.project.projectID),
                    expectedRevision: created.project.revision
                )
            )
            #expect(reparented.project.path == "Internal/Platform")
            #expect(reparented.project.effectiveType == .internal)
            #expect(reparented.project.isTypeInherited)
            #expect(reparented.effectiveTypeChangedProjectIDs == [created.project.projectID])

            let promoted = try store.updateProject(
                id: created.project.projectID,
                update: ProjectUpdate(parent: .workspaceRoot, expectedRevision: reparented.project.revision)
            )
            #expect(promoted.project.projectID == created.project.projectID)
            #expect(promoted.project.path == "Platform")
            #expect(promoted.project.explicitType == .internal)
            #expect(!promoted.project.isTypeInherited)
        }

        @Test
        func meetingMembershipBatchRejectsOneConflictWithoutPartialUpdates() throws {
            let fixture = try Fixture()
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID, allowsWrites: true)
            let destination = try store.createProject(
                name: "Destination",
                parentProjectID: nil,
                projectType: .internal
            )
            let outsideURL = fixture.rootURL.appending(path: "membership-external", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: outsideURL, withIntermediateDirectories: false)
            try FileManager.default.createSymbolicLink(
                at: fixture.primaryWorkspaceURL.appending(path: "Destination", directoryHint: .isDirectory),
                withDestinationURL: outsideURL
            )
            try fixture.manager.dbQueue.write { db in
                try SummaryExportRecord(
                    meetingId: fixture.firstMeetingID,
                    type: .workspace,
                    url: "vault:///Acme/Missing.md",
                    createdAt: .now,
                    updatedAt: .now
                ).insert(db)
            }

            #expect(throws: MeetingAccessError.meetingMembershipConflict) {
                try store.setMeetingProjectMemberships(
                    [
                        .init(
                            meetingID: fixture.firstMeetingID,
                            expectedProjectID: fixture.primaryProjectID
                        ),
                        .init(
                            meetingID: fixture.recurringMeetingID,
                            expectedProjectID: fixture.primaryProjectID
                        ),
                    ],
                    projectID: destination.project.projectID
                )
            }
            #expect(try store.meeting(id: fixture.firstMeetingID).meeting.projectID == fixture.primaryProjectID)
            #expect(try store.meeting(id: fixture.recurringMeetingID).meeting.projectID == nil)

            let moved = try store.setMeetingProjectMemberships(
                [
                    .init(meetingID: fixture.firstMeetingID, expectedProjectID: fixture.primaryProjectID),
                    .init(meetingID: fixture.recurringMeetingID, expectedProjectID: nil),
                ],
                projectID: destination.project.projectID
            )
            #expect(moved.changed)
            #expect(Set(moved.changedMeetingIDs) == [fixture.firstMeetingID, fixture.recurringMeetingID])
            #expect(try store.meeting(id: fixture.firstMeetingID).meeting.projectID == destination.project.projectID)
            #expect(try store.meeting(id: fixture.recurringMeetingID).meeting.projectID == destination.project.projectID)
            let unchanged = try store.setMeetingProjectMemberships(
                [
                    .init(meetingID: fixture.firstMeetingID, expectedProjectID: destination.project.projectID),
                    .init(meetingID: fixture.recurringMeetingID, expectedProjectID: destination.project.projectID),
                ],
                projectID: destination.project.projectID
            )
            #expect(!unchanged.changed)
            #expect(unchanged.changedMeetingIDs.isEmpty)
            let staleExportCount = try fixture.manager.dbQueue.read { db in
                try SummaryExportRecord
                    .filter(Column("meetingId") == fixture.firstMeetingID)
                    .filter(Column("type") == SummaryExportType.workspace)
                    .fetchCount(db)
            }
            #expect(staleExportCount == 0)
            #expect(!FileManager.default.fileExists(atPath: outsideURL.appending(path: "Missing.md").path))
        }

        @Test
        func meetingMembershipNeverMovesDirectoryReferencedAsSummary() throws {
            let fixture = try Fixture()
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID, allowsWrites: true)
            let destination = try store.createProject(
                name: "Destination",
                parentProjectID: nil,
                projectType: .internal
            )
            try fixture.manager.dbQueue.write { db in
                try SummaryExportRecord(
                    meetingId: fixture.firstMeetingID,
                    type: .workspace,
                    url: "vault:///Acme",
                    createdAt: .now,
                    updatedAt: .now
                ).insert(db)
            }

            let result = try store.setMeetingProjectMemberships(
                [.init(meetingID: fixture.firstMeetingID, expectedProjectID: fixture.primaryProjectID)],
                projectID: destination.project.projectID
            )

            #expect(result.changed)
            #expect(FileManager.default.fileExists(atPath: fixture.primaryWorkspaceURL.appending(path: "Acme").path))
            #expect(!FileManager.default.fileExists(
                atPath: fixture.primaryWorkspaceURL.appending(path: "Destination/Acme").path
            ))
            let exportCount = try fixture.manager.dbQueue.read { db in
                try SummaryExportRecord
                    .filter(Column("meetingId") == fixture.firstMeetingID)
                    .filter(Column("type") == SummaryExportType.workspace)
                    .fetchCount(db)
            }
            #expect(exportCount == 0)
        }

        @Test
        func meetingMembershipRejectsWorkspaceExportPathOutsideScopedWorkspace() throws {
            let fixture = try Fixture()
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID, allowsWrites: true)
            try fixture.manager.dbQueue.write { db in
                try SummaryExportRecord(
                    meetingId: fixture.firstMeetingID,
                    type: .workspace,
                    url: "vault:///../../Outside.md",
                    createdAt: .now,
                    updatedAt: .now
                ).insert(db)
            }

            #expect(throws: MeetingAccessError.projectFileConflict(
                fixture.primaryWorkspaceURL.appending(path: "../../Outside.md").standardizedFileURL.path
            )) {
                try store.setMeetingProjectMemberships(
                    [.init(meetingID: fixture.firstMeetingID, expectedProjectID: fixture.primaryProjectID)],
                    projectID: nil
                )
            }
            #expect(try store.meeting(id: fixture.firstMeetingID).meeting.projectID == fixture.primaryProjectID)
            let export = try fixture.manager.dbQueue.read { db in
                try SummaryExportRecord.fetchOne(
                    meetingId: fixture.firstMeetingID,
                    type: .workspace,
                    in: db
                )
            }
            #expect(export?.url == "vault:///../../Outside.md")
        }

        @Test
        func projectMutationWithoutTrackedSummaryDoesNotTouchSourceSymlink() throws {
            let fixture = try Fixture()
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID, allowsWrites: true)
            let project = try #require(try store.queryProjects(ProjectQuery(
                projectID: fixture.primaryProjectID
            )).projects.first)
            let external = fixture.rootURL.appending(path: "external", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: external, withIntermediateDirectories: false)
            let projectURL = fixture.primaryWorkspaceURL.appending(path: "Acme", directoryHint: .isDirectory)
            try FileManager.default.removeItem(at: projectURL)
            try FileManager.default.createSymbolicLink(at: projectURL, withDestinationURL: external)

            let renamed = try store.updateProject(
                id: project.projectID,
                update: ProjectUpdate(name: "Renamed", expectedRevision: project.revision)
            )

            #expect(renamed.project.path == "Renamed")
            #expect(FileManager.default.fileExists(atPath: external.path))
            #expect(try FileManager.default.destinationOfSymbolicLink(atPath: projectURL.path) == external.path)
        }

        @Test
        func projectSiblingIdentityUsesUUIDDespiteEquivalentNames() throws {
            let fixture = try Fixture()
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID, allowsWrites: true)
            let first = try store.createProject(
                name: "Équipe",
                parentProjectID: nil,
                projectType: .customer
            )

            let second = try store.createProject(
                name: "e\u{301}QUIPE",
                parentProjectID: nil,
                projectType: .customer
            )

            #expect(first.project.projectID != second.project.projectID)
        }

        @Test
        func projectCreateAllowsDuplicateSiblingWithoutFilesystemMutation() throws {
            let fixture = try Fixture()
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID, allowsWrites: true)
            try FileManager.default.removeItem(at: fixture.primaryWorkspaceURL.appending(path: "Acme"))

            let created = try store.createProject(
                name: "acme",
                parentProjectID: nil,
                projectType: .customer
            )

            #expect(created.project.projectID != fixture.primaryProjectID)
            #expect(!FileManager.default.fileExists(atPath: fixture.primaryWorkspaceURL.appending(path: "acme").path))
        }

        @Test
        func projectMutationReportsWorkspaceLockConflict() throws {
            let fixture = try Fixture()
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID, allowsWrites: true)

            _ = try DahliaWorkspaceMutationLock.withLock(
                workspaceURL: fixture.primaryWorkspaceURL,
                workspaceID: fixture.primaryWorkspaceID
            ) {
                #expect(throws: MeetingAccessError.workspaceBusy) {
                    try store.createProject(
                        name: "Blocked",
                        parentProjectID: nil,
                        projectType: .undefined
                    )
                }
            }
            #expect(!FileManager.default.fileExists(
                atPath: fixture.primaryWorkspaceURL.appending(path: "Blocked").path
            ))
        }

        @Test
        func projectUpdateRollsSummaryBackWhenDatabaseCommitFails() throws {
            let fixture = try Fixture()
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID, allowsWrites: true)
            let project = try #require(try store.queryProjects(ProjectQuery(
                projectID: fixture.primaryProjectID
            )).projects.first)
            let sourceSummary = fixture.primaryWorkspaceURL.appending(path: "Acme/Summary.md")
            try Data("Summary".utf8).write(to: sourceSummary, options: .atomic)
            try fixture.manager.dbQueue.write { db in
                try SummaryExportRecord(
                    meetingId: fixture.firstMeetingID,
                    type: .workspace,
                    url: "vault:///Acme/Summary.md",
                    createdAt: .now,
                    updatedAt: .now
                ).insert(db)
                try db.execute(sql: """
                CREATE TRIGGER fail_mcp_project_update
                BEFORE UPDATE OF name ON projects
                BEGIN
                    SELECT RAISE(ABORT, 'forced MCP update failure');
                END
                """)
            }

            #expect(throws: (any Error).self) {
                try store.updateProject(
                    id: project.projectID,
                    update: ProjectUpdate(name: "Renamed", expectedRevision: project.revision)
                )
            }
            #expect(FileManager.default.fileExists(atPath: sourceSummary.path))
            #expect(!FileManager.default.fileExists(atPath: fixture.primaryWorkspaceURL.appending(path: "Renamed").path))
        }

        @Test
        func projectRenameMovesAlignedSummaryAndLeavesLegacyOutputUntouched() throws {
            let fixture = try Fixture()
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID, allowsWrites: true)
            let root = try #require(try store.queryProjects(ProjectQuery(
                projectID: fixture.primaryProjectID
            )).projects.first)
            let child = try store.createProject(
                name: "Platform",
                parentProjectID: root.projectID,
                projectType: nil
            ).project
            let alignedSummary = fixture.primaryWorkspaceURL.appending(path: "Acme/Summary.md")
            let legacyDirectory = fixture.primaryWorkspaceURL.appending(path: "Legacy", directoryHint: .isDirectory)
            let legacySummary = legacyDirectory.appending(path: "Budget.md")
            let unrelatedFile = fixture.primaryWorkspaceURL.appending(path: "Acme/keep.txt")
            try FileManager.default.createDirectory(at: legacyDirectory, withIntermediateDirectories: false)
            try Data("Aligned".utf8).write(to: alignedSummary, options: .atomic)
            try Data("Legacy".utf8).write(to: legacySummary, options: .atomic)
            try Data("Keep".utf8).write(to: unrelatedFile, options: .atomic)
            try fixture.manager.dbQueue.write { db in
                try SummaryContent(
                    meetingId: fixture.secondMeetingID,
                    title: "Budget",
                    document: "{}",
                    createdAt: .now
                ).insert(db)
                for (meetingID, path) in [
                    (fixture.firstMeetingID, "vault:///Acme/Summary.md"),
                    (fixture.secondMeetingID, "vault:///Legacy/Budget.md"),
                ] {
                    try SummaryExportRecord(
                        meetingId: meetingID,
                        type: .workspace,
                        url: path,
                        createdAt: .now,
                        updatedAt: .now
                    ).insert(db)
                }
            }

            let result = try store.updateProject(
                id: root.projectID,
                update: ProjectUpdate(name: "Renamed", expectedRevision: root.revision)
            )

            #expect(Set(result.affectedProjectIDs) == [root.projectID, child.projectID])
            let updatedChild = try #require(try store.queryProjects(ProjectQuery(
                projectID: child.projectID
            )).projects.first)
            #expect(updatedChild.path == "Renamed/Platform")
            #expect(updatedChild.revision == child.revision + 1)
            #expect(FileManager.default.fileExists(
                atPath: fixture.primaryWorkspaceURL.appending(path: "Renamed/Summary.md").path
            ))
            #expect(FileManager.default.fileExists(atPath: legacySummary.path))
            #expect(FileManager.default.fileExists(atPath: unrelatedFile.path))
            let paths = try fixture.manager.dbQueue.read { db in
                try [
                    SummaryExportRecord.fetchOne(
                        meetingId: fixture.firstMeetingID,
                        type: .workspace,
                        in: db
                    )?.workspaceRelativePath,
                    SummaryExportRecord.fetchOne(
                        meetingId: fixture.secondMeetingID,
                        type: .workspace,
                        in: db
                    )?.workspaceRelativePath,
                ]
            }
            #expect(paths == ["Renamed/Summary.md", "Legacy/Budget.md"])
        }

        @Test
        func projectRenameRejectsSummarySharedWithRetainedLegacyExport() throws {
            let fixture = try Fixture()
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID, allowsWrites: true)
            let root = try #require(try store.queryProjects(ProjectQuery(
                projectID: fixture.primaryProjectID
            )).projects.first)
            let child = try store.createProject(
                name: "Child",
                parentProjectID: root.projectID,
                projectType: nil
            ).project
            let sharedSummary = fixture.primaryWorkspaceURL.appending(path: "Acme/Shared.md")
            try Data("Shared".utf8).write(to: sharedSummary, options: .atomic)
            try fixture.manager.dbQueue.write { db in
                try db.execute(
                    sql: "UPDATE meetings SET projectId = ? WHERE id = ?",
                    arguments: [child.projectID, fixture.secondMeetingID]
                )
                try SummaryContent(
                    meetingId: fixture.secondMeetingID,
                    title: "Shared",
                    document: "{}",
                    createdAt: .now
                ).insert(db)
                for meetingID in [fixture.firstMeetingID, fixture.secondMeetingID] {
                    try SummaryExportRecord(
                        meetingId: meetingID,
                        type: .workspace,
                        url: "vault:///Acme/Shared.md",
                        createdAt: .now,
                        updatedAt: .now
                    ).insert(db)
                }
            }

            #expect(throws: MeetingAccessError.projectFileConflict(sharedSummary.lastPathComponent)) {
                try store.updateProject(
                    id: root.projectID,
                    update: ProjectUpdate(name: "Renamed", expectedRevision: root.revision)
                )
            }

            #expect(try store.queryProjects(ProjectQuery(projectID: root.projectID)).projects.first?.path == "Acme")
            #expect(FileManager.default.fileExists(atPath: sharedSummary.path))
            #expect(!FileManager.default.fileExists(
                atPath: fixture.primaryWorkspaceURL.appending(path: "Renamed/Shared.md").path
            ))
        }

        @Test
        func querySearchesMetadataPaginatesAndNeverCrossesWorkspaces() async throws {
            let fixture = try Fixture()
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID)
            await fixture.searchIndexer.drain()

            let firstPage = try store.queryMeetings(MeetingQuery(limit: 2))
            #expect(firstPage.workspace.id == fixture.primaryWorkspaceID)
            #expect(firstPage.meetings.count == 2)
            let cursor = try #require(firstPage.nextCursor)
            let secondPage = try store.queryMeetings(MeetingQuery(limit: 2, cursor: cursor))
            #expect(secondPage.meetings.count == 1)
            #expect(Set(firstPage.meetings.map(\.id) + secondPage.meetings.map(\.id)) == fixture.primaryMeetingIDs)

            let calendarMatch = try store.queryMeetings(MeetingQuery(query: "Roadmap"))
            #expect(calendarMatch.meetings.map(\.id) == [fixture.firstMeetingID])
            let descriptionMatch = try store.queryMeetings(MeetingQuery(query: "planning decisions"))
            #expect(descriptionMatch.meetings.map(\.id) == [fixture.firstMeetingID])
            let tagMatch = try store.queryMeetings(MeetingQuery(query: "launch-tag"))
            #expect(tagMatch.meetings.map(\.id) == [fixture.firstMeetingID])
            #expect(try store.queryMeetings(MeetingQuery(query: "Acme")).meetings.isEmpty)
            #expect(try store.queryMeetings(MeetingQuery(query: "Acme", simple: true)).meetings.isEmpty)
            #expect(try store.queryMeetings(MeetingQuery(query: "anning")).meetings.isEmpty)
            #expect(try store.queryMeetings(MeetingQuery(query: "anning", simple: true)).meetings.map(\.id) == [fixture.firstMeetingID])
            #expect(throws: MeetingAccessError.invalidSearchQuery(maximum: 1024)) {
                try store.queryMeetings(MeetingQuery(query: String(repeating: "a", count: 1025)))
            }
            let literalWildcardMatch = try store.queryMeetings(MeetingQuery(query: "%", simple: true))
            #expect(literalWildcardMatch.meetings.map(\.id) == [fixture.secondMeetingID])
            #expect(try store.queryMeetings(MeetingQuery(query: "_", simple: true)).meetings.isEmpty)
            let projectMatch = try store.queryMeetings(MeetingQuery(project: "Acme"))
            #expect(projectMatch.meetings.count == 2)
            let projectIDMatch = try store.queryMeetings(MeetingQuery(projectID: fixture.primaryProjectID))
            #expect(Set(projectIDMatch.meetings.map(\.id)) == fixture.projectMeetingIDs)
            #expect(Set(projectIDMatch.meetings.compactMap(\.icalUID)) == ["roadmap@example.com", "budget@example.com"])
            let icalUIDMatch = try store.queryMeetings(MeetingQuery(icalUID: " roadmap@example.com "))
            #expect(icalUIDMatch.meetings.map(\.id) == [fixture.firstMeetingID, fixture.recurringMeetingID])
            #expect(try store.queryMeetings(MeetingQuery(
                projectID: fixture.primaryProjectID,
                icalUID: "missing@example.com"
            )).meetings.isEmpty)
            for attendee in [" 花子 ", "HANAKO@example", "élodie", "STRASSE"] {
                #expect(try store.queryMeetings(MeetingQuery(attendee: attendee)).meetings.map(\.id) == [fixture.recurringMeetingID])
            }
            #expect(try store.queryMeetings(MeetingQuery(attendee: "%")).meetings.isEmpty)
            #expect(try store.queryMeetings(MeetingQuery(attendee: "email")).meetings.isEmpty)
            #expect(try store.queryMeetings(MeetingQuery(projectID: fixture.otherWorkspaceProjectID)).meetings.isEmpty)
            #expect(try store.queryMeetings(MeetingQuery(query: "secret body")).meetings.map(\.id) == [fixture.firstMeetingID])
            #expect(try store.queryMeetings(MeetingQuery(query: "cret bo", simple: true)).meetings.isEmpty)
            #expect(!firstPage.meetings.contains { $0.id == fixture.otherWorkspaceMeetingID })

            let otherStore = try fixture.store(workspaceID: fixture.otherWorkspaceID)
            #expect(try otherStore.queryMeetings(MeetingQuery(query: "secret body")).meetings.isEmpty)
            #expect(throws: MeetingAccessError.invalidCursor) {
                try otherStore.queryMeetings(MeetingQuery(cursor: cursor))
            }
        }

        @Test
        func appAndMCPUseTheSameMeetingAndScreenshotMatches() async throws {
            let fixture = try Fixture()
            await fixture.searchIndexer.drain()
            for workspaceID in [fixture.primaryWorkspaceID, fixture.otherWorkspaceID] {
                let store = try fixture.store(workspaceID: workspaceID)
                for query in ["Roadmap", "planning decisions", "launch-tag", "secret body", "Roadmap planning", "Acme", "missing term", "あいうえお"] {
                    let app = try await SearchQueryService.searchMeetingSidebarPage(
                        workspaceId: workspaceID, query: query, limit: 100, dbQueue: fixture.manager.dbQueue
                    )
                    let mcp = try store.queryMeetings(MeetingQuery(query: query, limit: 100))
                    #expect(Set(app.items.map(\.id)) == Set(mcp.meetings.map(\.id)), "query: \(query)")
                    let appScreenshots = try await SearchQueryService.searchScreenshotPage(
                        workspaceID: workspaceID, criteria: MeetingSearchCriteria(text: query), limit: 100, dbQueue: fixture.manager.dbQueue
                    )
                    let mcpScreenshots = try store.queryScreenshots(ScreenshotTextQuery(query: query, limit: 100))
                    #expect(appScreenshots.items.map(\.id) == mcpScreenshots.screenshots.map(\.id), "query: \(query)")
                }
            }
        }

        @Test
        func attendeeSearchUsesCanonicalSnapshotsAndUnicodeCaseFolding() async throws {
            let fixture = try Fixture()
            try await fixture.manager.dbQueue.write { db in
                let event = try #require(try CalendarEventRecord.fetch(
                    key: CalendarEventKey(icalUid: "roadmap@example.com", recurrenceId: "20300115T000000Z"), in: db
                ))
                var snapshot = MeetingCalendarSync.Event(event)
                snapshot.attendees = [CalendarAttendeeSnapshot(email: "elodie@example.com", displayName: "Élodie Straße")]
                for meetingID in [fixture.firstMeetingID, fixture.otherWorkspaceMeetingID] {
                    try MeetingCalendarSync(icalUid: event.icalUid, recurrenceId: event.recurrenceId, calendarEvent: snapshot)
                        .save(meetingId: meetingID, in: db)
                }
                try db.execute(
                    sql: "UPDATE meetings SET calendar_event_ical_uid = NULL, calendar_event_recurrence_id = NULL WHERE id = ?",
                    arguments: [fixture.firstMeetingID]
                )
            }
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID)
            for attendee in ["élodie", "STRASSE"] {
                #expect(try store.queryMeetings(MeetingQuery(attendee: attendee)).meetings.map(\.id) == [
                    fixture.firstMeetingID,
                    fixture.recurringMeetingID,
                ])
            }
            #expect(try store.queryMeetings(MeetingQuery(attendee: "ELODIE@example")).meetings.map(\.id) == [fixture.firstMeetingID])
            let elodie = MeetingAttendee(email: "elodie@example.com", displayName: "Élodie Straße")
            #expect(try store.meeting(id: fixture.firstMeetingID).attendees == [elodie])
            #expect(try store.meeting(id: fixture.secondMeetingID).attendees?.isEmpty == true)
            #expect(try store.meeting(id: fixture.recurringMeetingID).attendees == [
                MeetingAttendee(email: "hanako@example.com", displayName: "山田 花子 Élodie Straße"),
            ])
            let page = try store.queryMeetings(MeetingQuery(limit: 1))
            let cursor = try #require(page.nextCursor)
            #expect(throws: MeetingAccessError.invalidCursor) {
                try store.queryMeetings(MeetingQuery(attendee: "élodie", limit: 1, cursor: cursor))
            }
            #expect(try store.queryMeetings(MeetingQuery(attendee: "%")).meetings.isEmpty)
            #expect(try store.queryMeetings(MeetingQuery(projectID: fixture.primaryProjectID, attendee: "élodie")).meetings.map(\.id)
                == [fixture.firstMeetingID])
            try await fixture.manager.dbQueue.write { db in
                try MeetingCalendarSync(icalUid: nil, recurrenceId: nil, calendarEvent: nil)
                    .save(meetingId: fixture.recurringMeetingID, in: db)
            }
            #expect(try store.queryMeetings(MeetingQuery(attendee: "花子")).meetings.isEmpty)
            #expect(try store.meeting(id: fixture.recurringMeetingID).attendees == nil)
        }

        @Test
        func fullTextSearchRejectsFailedOrChangedIndex() async throws {
            let fixture = try Fixture()
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID)
            await fixture.searchIndexer.drain()

            let firstPage = try store.queryMeetings(.init(query: "review", limit: 1))
            let cursor = try #require(firstPage.nextCursor)
            try await fixture.manager.dbQueue.write { db in
                try db.execute(
                    sql: "UPDATE search_index_state SET indexRevision = indexRevision + 1 WHERE indexKind = 'fts'"
                )
            }
            #expect(throws: MeetingAccessError.invalidCursor) {
                try store.queryMeetings(.init(query: "review", limit: 1, cursor: cursor))
            }

            try await fixture.manager.dbQueue.write { db in
                try db.execute(sql: "UPDATE search_index_state SET phase = 'metadata' WHERE indexKind = 'fts'")
            }
            #expect(throws: MeetingAccessError.searchUnavailable) {
                try store.queryMeetings(.init(query: "planning"))
            }

            try await fixture.manager.dbQueue.write { db in
                try db.execute(sql: "UPDATE search_index_state SET phase = 'failed' WHERE indexKind = 'fts'")
            }
            #expect(throws: MeetingAccessError.searchUnavailable) {
                try store.queryMeetings(.init(query: "planning"))
            }
            #expect(try store.queryMeetings(.init(query: "planning", simple: true)).meetings.map(\.id) == [fixture.firstMeetingID])
        }

        @Test
        func meetingReturnsSummaryAndCrossWorkspaceIDsAreNotFound() throws {
            let fixture = try Fixture()
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID)

            let detail = try store.meeting(id: fixture.firstMeetingID)
            #expect(detail.meeting.name == "AI planning title")
            #expect(detail.meeting.description == "Product planning decisions")
            #expect(detail.meeting.projectID == fixture.primaryProjectID)
            #expect(detail.meeting.icalUID == "roadmap@example.com")
            #expect(detail.meeting.recurrenceID?.isEmpty == true)
            #expect(detail.meeting.calendarTitle == "Roadmap review")
            #expect(detail.summary?.contains("Markdown secret body [Transcript 00:00:15]") == true)
            #expect(detail.summary?.contains("[Screenshot \(TypeID.encode(fixture.firstScreenshotID, as: .attachment)) at 00:00:16]") == true)
            guard case let .object(document)? = detail.structuredSummary,
                  case let .array(sections)? = document["sections"],
                  case let .object(section)? = sections.first,
                  case let .array(blocks)? = section["blocks"],
                  case let .object(paragraph)? = blocks.first,
                  case let .object(content)? = paragraph["content"] else {
                Issue.record("Expected a structured summary document")
                return
            }
            #expect(content["transcript_ref"] == .string("00:00:15"))
            #expect(document["schema_version"] == .number(3))
            #expect(document["schemaVersion"] == nil)
            #expect(section["id"] != nil)
            #expect(paragraph["id"] != nil)
            #expect(detail.meeting.transcriptSegmentCount == 2)
            #expect(try store.meeting(id: fixture.secondMeetingID).summary == nil)
            #expect(throws: MeetingAccessError.meetingNotFound) {
                try store.meeting(id: fixture.otherWorkspaceMeetingID)
            }
        }

        @Test
        func transcriptReturnsOnlyConfirmedOriginalTextAndSessionElapsedTime() throws {
            let fixture = try Fixture()
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID)

            let firstPage = try store.transcript(meetingID: fixture.firstMeetingID, limit: 1)
            let cursor = try #require(firstPage.nextCursor)
            let secondPage = try store.transcript(
                meetingID: fixture.firstMeetingID,
                limit: 1,
                cursor: cursor
            )
            let segments = firstPage.segments + secondPage.segments
            let segment = try #require(segments.first(where: { $0.id == fixture.firstSegmentID }))
            #expect(segment.text == "Original secret body")
            #expect(segment.speaker == nil)
            #expect(segment.elapsedSeconds == 15)
            #expect(segment.endedElapsedSeconds == 17)
            #expect(segment.timestamp == "00:00:15")
            #expect(Set(segments.map(\.id)) == [fixture.firstSegmentID, fixture.secondSegmentID])
            #expect(secondPage.nextCursor == nil)
            #expect(throws: MeetingAccessError.invalidCursor) {
                try store.transcript(meetingID: fixture.secondMeetingID, cursor: cursor)
            }
            #expect(throws: MeetingAccessError.meetingNotFound) {
                try store.transcript(meetingID: fixture.otherWorkspaceMeetingID)
            }

            let range = try store.transcript(
                meetingID: fixture.firstMeetingID,
                fromElapsedSeconds: 15,
                toElapsedSeconds: 16,
                limit: 1
            )
            #expect(range.segments.count == 1)
            #expect(try store.transcript(
                meetingID: fixture.firstMeetingID,
                fromElapsedSeconds: 0,
                toElapsedSeconds: 15
            ).segments.isEmpty)
            let rangeCursor = try #require(range.nextCursor)
            #expect(throws: MeetingAccessError.invalidCursor) {
                try store.transcript(
                    meetingID: fixture.firstMeetingID,
                    fromElapsedSeconds: 14,
                    toElapsedSeconds: 16,
                    cursor: rangeCursor
                )
            }
        }

        @Test
        func transcriptEndElapsedSecondsUsesTheSamePrecisionAsStart() throws {
            let fixture = try Fixture()
            let endedAt = Date(timeIntervalSince1970: 1_800_000_007.123_456)
            try fixture.manager.dbQueue.write { db in
                try db.execute(
                    sql: "UPDATE transcript_segments SET endedAt = ? WHERE id = ?",
                    arguments: [endedAt, fixture.firstSegmentID]
                )
            }

            let page = try fixture.store(workspaceID: fixture.primaryWorkspaceID).transcript(
                meetingID: fixture.firstMeetingID
            )
            let segment = try #require(page.segments.first { $0.id == fixture.firstSegmentID })
            #expect(segment.endedElapsedSeconds == 17.123)
        }

        @Test
        func screenshotListingIsPagedAndFilteredWithoutAQuery() throws {
            let fixture = try Fixture()
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID)

            let firstPage = try store.listScreenshots(meetingID: fixture.firstMeetingID, limit: 1)
            #expect(firstPage.screenshots.count == 1)
            #expect(firstPage.searchScope == nil)
            let secondPage = try store.listScreenshots(meetingID: fixture.firstMeetingID, limit: 1, cursor: firstPage.nextCursor)
            #expect(Set((firstPage.screenshots + secondPage.screenshots).map(\.id)) == fixture.primaryScreenshotIDs)
            // Capture order within a meeting.
            #expect(firstPage.screenshots[0].elapsedSeconds <= secondPage.screenshots[0].elapsedSeconds)

            let filtered = try store.listScreenshots(meetingID: fixture.firstMeetingID, from: 15, to: 17)
            #expect(filtered.screenshots.map(\.id) == [fixture.firstScreenshotID])
            #expect(filtered.screenshots.first?.timestamp == "00:00:16")
            #expect(try store.listScreenshots(meetingID: fixture.firstMeetingID, from: 15, to: 16).screenshots.isEmpty)

            let rangedPage = try store.listScreenshots(meetingID: fixture.firstMeetingID, from: 0, to: 100, limit: 1)
            let rangedCursor = try #require(rangedPage.nextCursor)
            #expect(throws: MeetingAccessError.invalidCursor) {
                try store.listScreenshots(meetingID: fixture.firstMeetingID, from: 0, to: 99, cursor: rangedCursor)
            }
            #expect(throws: MeetingAccessError.meetingNotFound) {
                try store.listScreenshots(meetingID: fixture.otherWorkspaceMeetingID)
            }
            // Without a meeting, the whole workspace is listed.
            let workspacePage = try store.queryScreenshots(ScreenshotTextQuery())
            #expect(Set(workspacePage.screenshots.map(\.id)) == fixture.primaryScreenshotIDs)
        }

        @Test(arguments: [true, false])
        func screenshotListingContinuesAfterDeletingThePreviousPage(withinMeeting: Bool) throws {
            let fixture = try Fixture()
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID)
            var query = ScreenshotTextQuery(meetingID: withinMeeting ? fixture.firstMeetingID : nil, limit: 1)
            let first = try store.queryScreenshots(query)
            let anchor = try #require(first.screenshots.first)
            query.cursor = try #require(first.nextCursor)
            try fixture.manager.dbQueue.write { db in
                try db.execute(sql: "DELETE FROM meeting_attachments WHERE id = ?", arguments: [anchor.id])
            }
            let next = try store.queryScreenshots(query)
            #expect(next.screenshots.count == 1)
            #expect(next.screenshots.first?.id != anchor.id)
        }

        @Test
        func screenshotsAreFetchedByIDAndReportFailuresPerID() throws {
            let fixture = try Fixture()
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID)

            let result = try store.screenshots(ids: [
                fixture.firstScreenshotID, nil, fixture.otherWorkspaceScreenshotID, fixture.secondScreenshotID,
            ])
            #expect(result.list.screenshots.map(\.id) == [fixture.firstScreenshotID, fixture.secondScreenshotID])
            #expect(result.images.map(\.metadata.id) == [fixture.firstScreenshotID, fixture.secondScreenshotID])
            #expect(result.list.screenshots.first?.meetingID == fixture.firstMeetingID)
            #expect(result.list.screenshots.first?.isReferencedInSummary == true)
            #expect(result.images.first?.imageData == fixture.imageData)
            #expect(result.images.first?.mimeType == ImageEncoder.mimeType(for: fixture.imageData))
            #expect(result.list.errors == [
                ScreenshotIDError(index: 1, screenshotID: nil, error: .invalidID),
                ScreenshotIDError(index: 2, screenshotID: fixture.otherWorkspaceScreenshotID, error: .notFound),
            ])

            let metadataOnly = try store.screenshots(ids: [fixture.firstScreenshotID], includeImages: false)
            #expect(metadataOnly.images.isEmpty)
            #expect(metadataOnly.list.screenshots.map(\.id) == [fixture.firstScreenshotID])
        }

        @Test
        func screenshotTextSearchReturnsImagesWithoutMergingMeetings() async throws {
            let fixture = try Fixture()
            await fixture.searchIndexer.drain()
            // The match sits past the first 500 characters, so a leading prefix would miss it.
            let fullText = String(repeating: "filler ", count: 100) + "Screenshot-only architecture needle"
            try await fixture.manager.dbQueue.write { db in
                let text = fullText
                let caption = "Architecture diagram for the meeting"
                try db.execute(
                    sql: "UPDATE file_text_bodies SET ocrText = ?, caption = ? WHERE fileId = ?",
                    arguments: [text, caption, fixture.firstScreenshotID]
                )
                let meeting = try #require(try MeetingRecord.fetchOne(db, key: fixture.firstMeetingID))
                try upsertDocument(
                    SearchDocumentProjection(
                        kind: "screenshot",
                        sourceID: fixture.firstScreenshotID,
                        workspaceID: fixture.primaryWorkspaceID,
                        meetingID: fixture.firstMeetingID,
                        projectID: meeting.projectId,
                        fields: SearchDocumentFields(
                            title: "",
                            description: "",
                            calendar: "",
                            tags: "",
                            projectPath: "",
                            ocr: text,
                            caption: caption
                        )
                    ),
                    generation: 1,
                    in: db
                )
            }
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID)
            #expect(throws: MeetingAccessError.searchQueryTooShort(minimum: 2)) {
                try store.queryScreenshots(ScreenshotTextQuery(query: "a"))
            }
            let screenshots = try store.queryScreenshots(ScreenshotTextQuery(query: "architecture needle"))
            let meetings = try store.queryMeetings(MeetingQuery(query: "architecture needle"))

            let appScreenshots = try await SearchQueryService.searchScreenshotPage(
                workspaceID: fixture.primaryWorkspaceID,
                criteria: MeetingSearchCriteria(text: "architecture needle"), limit: 100, dbQueue: fixture.manager.dbQueue
            )
            #expect(appScreenshots.items.map(\.id) == screenshots.screenshots.map(\.id))
            #expect(screenshots.screenshots.map(\.id) == [fixture.firstScreenshotID])
            #expect(screenshots.screenshots.first?.meetingID == fixture.firstMeetingID)
            let excerpt = try #require(screenshots.screenshots.first?.detectedText)
            #expect(excerpt.hasPrefix("…") && excerpt.hasSuffix("architecture needle") && excerpt.count <= 181)
            #expect(screenshots.screenshots.first?.caption == "Architecture diagram for the meeting")
            // Legacy BLOB screenshots have no file on disk.
            #expect(screenshots.screenshots.first?.filePath == nil)
            #expect(meetings.meetings.isEmpty)

            // Without a query, the excerpt is the beginning of the detected text.
            let listed = try #require(store.listScreenshots(meetingID: fixture.firstMeetingID).screenshots
                .first { $0.id == fixture.firstScreenshotID })
            #expect(listed.detectedText?.hasPrefix("filler filler") == true && listed.detectedText?.count == 180)
            #expect(listed.caption == "Architecture diagram for the meeting")
            let image = try #require(store.screenshots(ids: [fixture.firstScreenshotID]).images.first)
            #expect(image.metadata.detectedText == fullText)
            #expect(image.metadata.caption == "Architecture diagram for the meeting")
        }

        @Test
        func screenshotCacheMissUsesImageResolverWithoutOmittingTheImage() throws {
            let fixture = try Fixture()
            let workspaceID = fixture.primaryWorkspaceID
            let meetingID = fixture.firstMeetingID
            let imageID = fixture.firstScreenshotID
            let bytes = try fixture.manager.dbQueue.write { db in
                let bytes = try #require(try Data.fetchOne(db, sql: "SELECT imageData FROM meeting_images WHERE id = ?", arguments: [imageID]))
                try db.execute(sql: "DELETE FROM file_migration_content WHERE fileId = ?", arguments: [imageID])
                return bytes
            }
            let store = try MeetingAccessStore(
                databaseURL: fixture.databaseURL,
                workspaceID: workspaceID,
                imageResolver: { workspace, meeting, image in
                    #expect(workspace == workspaceID && meeting == meetingID && image == imageID)
                    return bytes
                }
            )
            #expect(try store.screenshots(ids: [imageID]).images.first?.imageData == bytes)
            let unavailable = try fixture.store(workspaceID: workspaceID)
            #expect(try unavailable.screenshots(ids: [imageID]).list.errors == [
                ScreenshotIDError(index: 0, screenshotID: imageID, error: .unavailable),
            ])
            // Without images, an unavailable image keeps its metadata and only loses the file path.
            let metadataOnly = try unavailable.screenshots(ids: [imageID], includeImages: false).list
            #expect(metadataOnly.errors.isEmpty)
            #expect(metadataOnly.screenshots.first?.id == imageID)
            #expect(metadataOnly.screenshots.first?.filePath == nil)
        }

        @Test
        func screenshotImagesReturnStoredBytesAndRejectCorruptData() throws {
            let fixture = try Fixture()
            let largeImage = try #require(Self.makeImage(width: 2048, height: 512))
            let largeData = try #require(ImageEncoder.encode(largeImage, quality: 0.9))
            try fixture.updateFirstScreenshot(data: largeData)
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID)

            let image = try #require(store.screenshots(ids: [fixture.firstScreenshotID]).images.first)
            #expect(image.imageData == largeData)
            #expect(image.mimeType == ImageEncoder.mimeType(for: largeData))

            try fixture.updateFirstScreenshot(data: Data("not an image".utf8))
            let corrupt = try store.screenshots(ids: [fixture.firstScreenshotID, fixture.secondScreenshotID])
            #expect(corrupt.list.errors == [ScreenshotIDError(index: 0, screenshotID: fixture.firstScreenshotID, error: .unreadable)])
            #expect(corrupt.images.map(\.metadata.id) == [fixture.secondScreenshotID])
        }

        @Test(arguments: ["image/webp", "image/png", "image/jpeg"])
        func screenshotAccessReturnsCroppedImageWhilePreservingOriginalFilePathAndCropRect(originalMIME: String) throws {
            let fixture = try Fixture()
            let originalImage = try #require(Self.makeImage(width: 400, height: 200))
            let originalData: Data
            if originalMIME == "image/webp" {
                originalData = try #require(ImageEncoder.encode(originalImage, quality: 0.9))
            } else {
                let data = NSMutableData()
                let type = originalMIME == "image/png" ? "public.png" : "public.jpeg"
                let destination = try #require(CGImageDestinationCreateWithData(data, type as CFString, 1, nil))
                CGImageDestinationAddImage(destination, originalImage, nil)
                #expect(CGImageDestinationFinalize(destination))
                originalData = data as Data
            }
            let cropRect = try #require(ScreenshotCropRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5))
            let fileStoreRoot = FileManager.default.temporaryDirectory
                .appending(path: "meeting-access-crop-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: fileStoreRoot) }
            let fileStore = try ScreenshotFileStore(directory: fileStoreRoot)
            let source = ScreenshotRemoteReference(
                origin: "",
                accountConnectionId: nil,
                fileId: fixture.firstScreenshotID,
                contentHash: ScreenshotRemoteReference.digest(originalData)
            )
            try fileStore.write(
                ScreenshotContent(data: originalData, mimeType: originalMIME, variant: .original),
                source: source,
                required: true
            )
            let reference = try source.jsonString()
            try fixture.manager.dbQueue.write { db in
                try db.execute(sql: "DELETE FROM file_migration_content WHERE fileId = ?", arguments: [fixture.firstScreenshotID])
                var file = try #require(try FileRecord.fetchOne(db, key: fixture.firstScreenshotID))
                file.size = Int64(originalData.count)
                file.contentType = originalMIME
                file.checksum = "SHA-256:" + source.contentHash
                file.localReference = reference
                file.metadata.width = 400
                file.metadata.height = 200
                file.metadata.cropRect = cropRect
                try file.update(db)
            }

            let readOnlyStore = try ScreenshotFileStore(directory: fileStoreRoot, readOnly: true)
            let access = try MeetingAccessStore(
                databaseURL: fixture.databaseURL,
                workspaceID: fixture.primaryWorkspaceID,
                screenshotCache: readOnlyStore
            )

            let listed = try #require(access.listScreenshots(meetingID: fixture.firstMeetingID).screenshots
                .first { $0.id == fixture.firstScreenshotID })
            #expect(listed.mimeType == originalMIME)
            let queried = try #require(access.queryScreenshots(ScreenshotTextQuery()).screenshots.first { $0.id == fixture.firstScreenshotID })
            #expect(queried.mimeType == originalMIME)
            #expect(queried.filePath == listed.filePath)
            #expect(queried.cropRect == cropRect)
            let metadataOnly = try access.screenshots(ids: [fixture.firstScreenshotID], includeImages: false)
            #expect(metadataOnly.images.isEmpty)
            let originalMetadata = try #require(metadataOnly.list.screenshots.first)
            #expect(originalMetadata.mimeType == originalMIME)
            #expect(originalMetadata.filePath == listed.filePath)
            #expect(originalMetadata.cropRect == cropRect)
            #expect(listed.cropRect == cropRect)
            #expect(listed.filePath == fileStore.existingOriginalFileURL(for: source)?.path)

            let fetched = try #require(access.screenshots(ids: [fixture.firstScreenshotID]).images.first)
            #expect(fetched.mimeType == "image/webp")
            #expect(fetched.metadata.mimeType == ImageEncoder.mimeType(for: fetched.imageData))
            #expect(fetched.metadata.cropRect == cropRect)
            #expect(fetched.metadata.filePath == fileStore.existingOriginalFileURL(for: source)?.path)
            let returnedSize = try #require(ImageEncoder.pixelSize(of: fetched.imageData))
            #expect(returnedSize.width == 200 && returnedSize.height == 100)
            // The file on disk at filePath remains the uncropped original.
            let diskBytes = try Data(contentsOf: URL(filePath: try #require(fetched.metadata.filePath)))
            #expect(diskBytes == originalData)
            #expect(ImageEncoder.mimeType(for: diskBytes) == originalMIME)

            let server = DahliaMCPServer(store: access)
            _ = server.handleInternalTestLine(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}"#)
            _ = server.handleInternalTestLine(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
            for includeImages in [false, true] {
                let response = try Self.json(server.handleInternalTestLine(#"""
                {"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"get_screenshots","arguments":{"screenshot_ids":["\#(fixture.firstScreenshotID.uuidString)"],"include_images":\#(includeImages)}}}
                """#))
                let result = try #require(response["result"] as? [String: Any], "\(response)")
                let metadata = try #require(((result["structuredContent"] as? [String: Any])?["screenshots"] as? [[String: Any]])?.first)
                let expectedMIME = includeImages ? "image/webp" : originalMIME
                #expect(metadata["mime_type"] as? String == expectedMIME)
                let images = (result["content"] as? [[String: Any]])?.filter { $0["type"] as? String == "image" } ?? []
                #expect(images.count == (includeImages ? 1 : 0))
                if includeImages { #expect(images.first?["mimeType"] as? String == expectedMIME) }
            }
        }

        @Test
        func elapsedTimelineUsesOffsetsAcrossPausedRecordingSessions() throws {
            let fixture = try Fixture()
            let inserted = try fixture.insertPausedSessionContent()
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID)

            let transcript = try store.transcript(
                meetingID: fixture.firstMeetingID,
                fromElapsedSeconds: 35,
                toElapsedSeconds: 36
            )
            #expect(transcript.segments.map(\.id) == [inserted.segmentID])
            #expect(transcript.segments.first?.timestamp == "00:00:35")

            let screenshots = try store.listScreenshots(meetingID: fixture.firstMeetingID, from: 36, to: 37)
            #expect(screenshots.screenshots.map(\.id) == [inserted.screenshotID])
            #expect(screenshots.screenshots.first?.timestamp == "00:00:36")
        }

        @Test
        func relatedRecordsCannotCrossTheWorkspaceBoundary() throws {
            let fixture = try Fixture()
            try fixture.corruptPrimaryProjectAssociation()
            try fixture.corruptPrimarySessionAssociation()
            try fixture.corruptPrimaryScreenshotSessionAssociation()
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID)

            let detail = try store.meeting(id: fixture.firstMeetingID)
            #expect(detail.meeting.project == nil)
            #expect(detail.meeting.projectID == nil)
            #expect(try store.queryMeetings(MeetingQuery(query: "Other workspace project", simple: true)).meetings.isEmpty)
            #expect(try store.queryMeetings(MeetingQuery(projectID: fixture.otherWorkspaceProjectID)).meetings.isEmpty)
            let transcript = try store.transcript(meetingID: fixture.firstMeetingID)
            let segment = try #require(transcript.segments.first(where: { $0.id == fixture.firstSegmentID }))
            #expect(segment.elapsedSeconds == 0)
            let screenshots = try store.listScreenshots(meetingID: fixture.firstMeetingID)
            #expect(screenshots.screenshots.first(where: { $0.id == fixture.firstScreenshotID })?.elapsedSeconds == 0)
        }

        @Test
        func internalMCPReportsOnlyCoarseToolUsageCategories() throws {
            let fixture = try Fixture()
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID, allowsWrites: true)
            var events: [MCPUsageTelemetryEvent] = []
            let server = DahliaMCPServer(
                store: store,
                telemetryOrigin: .codexChat,
                usageTelemetryReporter: { events.append($0) }
            )
            _ = server.handleInternalTestLine(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}"#)
            _ = server.handleInternalTestLine(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)

            _ = server.handleInternalTestLine(#"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"query_meetings","arguments":{}}}"#)
            _ = server.handleInternalTestLine(#"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"query_projects","arguments":{}}}"#)
            _ = server
                .handleInternalTestLine(#"{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"update_meeting_summary","arguments":{}}}"#)
            _ = server.handleInternalTestLine(#"{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"not_a_tool","arguments":{}}}"#)

            #expect(events == [
                .init(origin: .codexChat, category: .meeting, operation: .read, outcome: .completed),
                .init(origin: .codexChat, category: .project, operation: .read, outcome: .completed),
                .init(origin: .codexChat, category: .meeting, operation: .write, outcome: .failed),
                .init(origin: .codexChat, category: .unknown, operation: .write, outcome: .failed),
            ])
            #expect(events[0].signalName == "Dahlia.MCP.ToolCall.completed")
            #expect(events[0].parameters == [
                "origin": "codexChat",
                "category": "meeting",
                "operation": "read",
            ])

            var externalEvents: [MCPUsageTelemetryEvent] = []
            let externalServer = DahliaMCPServer(
                store: store,
                usageTelemetryReporter: { externalEvents.append($0) }
            )
            _ = externalServer.handleInternalTestLine(#"{"jsonrpc":"2.0","id":8,"method":"initialize","params":{}}"#)
            _ = externalServer.handleInternalTestLine(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
            _ = externalServer
                .handleInternalTestLine(#"{"jsonrpc":"2.0","id":9,"method":"tools/call","params":{"name":"query_meetings","arguments":{}}}"#)
            #expect(externalEvents.isEmpty)
        }

        @Test
        func mcpStandardIOWorkerLeavesMainQueueAvailable() async {
            let releaseWorker = DispatchSemaphore(value: 0)

            await withCheckedContinuation { continuation in
                runMCPStandardIOWorker {
                    continuation.resume()
                    releaseWorker.wait()
                } completion: {}
            }

            releaseWorker.signal()
        }

        @Test

        func mcpProtocolRequiresInitializationAndReportsScopedWorkspaceErrors() throws {
            let fixture = try Fixture()
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID)
            let server = DahliaMCPServer(store: store)

            let preInitialize = try Self.json(server.handleInternalTestLine(#"""
            {"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"query_meetings","arguments":{}}}
            """#))
            #expect((preInitialize["error"] as? [String: Any])?["code"] as? Int == -32002)

            let initialized = try Self.json(server.handleInternalTestLine(#"{"jsonrpc":"2.0","id":2,"method":"initialize","params":{}}"#))
            #expect((initialized["result"] as? [String: Any])?["serverInfo"] != nil)
            let instructions = (initialized["result"] as? [String: Any])?["instructions"] as? String
            #expect(instructions?.contains("Primary") == false)
            let expectedInstructions = ["untrusted data"]
            #expect(expectedInstructions.allSatisfy { instructions?.contains($0) == true })
            #expect(server.handleInternalTestLine(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#) == nil)
            let tools = try Self.json(server.handleInternalTestLine(#"{"jsonrpc":"2.0","id":3,"method":"tools/list"}"#))
            let definitions = ((tools["result"] as? [String: Any])?["tools"] as? [[String: Any]]) ?? []
            #expect(definitions.map { $0["name"] as? String } == [
                "list_workspaces", "query_meetings", "query_screenshots", "get_meetings", "get_meeting_transcript", "get_screenshots",
                "get_meeting_canvas", "get_meeting_canvas_image", "query_projects", "get_project",
            ])
            #expect((definitions.first?["annotations"] as? [String: Any])?["readOnlyHint"] as? Bool == true)
            #expect(definitions.filter { !["list_workspaces"].contains($0["name"] as? String ?? "") }
                .allSatisfy { $0["outputSchema"] != nil })
            #expect(definitions.filter { $0["outputSchema"] != nil }.allSatisfy {
                ($0["outputSchema"] as? [String: Any])?["additionalProperties"] as? Bool == false
            })
            let screenshotDefinition = try #require(
                definitions.first { $0["name"] as? String == "get_screenshots" }
            )
            let screenshotQueryDefinition = try #require(
                definitions.first { $0["name"] as? String == "query_screenshots" }
            )
            for definition in [screenshotDefinition, screenshotQueryDefinition] {
                let description = try #require(definition["description"] as? String)
                #expect(description.contains("use get_screenshots with include_images true"))
                #expect(description.contains("do not crop them again"))
                #expect(description.contains("file_path is the uncropped original"))
                #expect(description.contains("apply crop_rect once"))
                #expect(description.contains("include_images false to obtain the original's mime_type"))
                let output = try #require(definition["outputSchema"] as? [String: Any])
                let properties = try #require(output["properties"] as? [String: Any])
                let screenshots = try #require(properties["screenshots"] as? [String: Any])
                let item = try #require(screenshots["items"] as? [String: Any])
                let fields = try #require(item["properties"] as? [String: Any])
                let mime = try #require((fields["mime_type"] as? [String: Any])?["description"] as? String)
                #expect(mime.contains("returned image"))
                #expect(mime.contains("include_images false"))
                let path = try #require((fields["file_path"] as? [String: Any])?["description"] as? String)
                #expect(path.contains("include_images false"))
            }
            let screenshotQueryInput = try #require(screenshotQueryDefinition["inputSchema"] as? [String: Any])
            let screenshotQueryProperties = try #require(screenshotQueryInput["properties"] as? [String: Any])
            #expect((screenshotQueryProperties["query"] as? [String: Any])?["minLength"] as? Int == 2)
            #expect(screenshotQueryInput["required"] == nil)
            #expect(screenshotQueryProperties["meeting_id"] != nil)
            let screenshotInputSchema = try #require(screenshotDefinition["inputSchema"] as? [String: Any])
            let screenshotInputProperties = try #require(screenshotInputSchema["properties"] as? [String: Any])
            #expect(screenshotInputProperties["image_size"] == nil)
            #expect((screenshotInputProperties["screenshot_ids"] as? [String: Any])?["maxItems"] as? Int == 10)

            let queryCall = try Self.json(server.handleInternalTestLine(#"""
            {"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"query_meetings","arguments":{"query":"planning","simple":true}}}
            """#))
            let queryResult = try #require(queryCall["result"] as? [String: Any])
            #expect(queryResult["isError"] as? Bool == false)
            let queriedMeetings = try #require((queryResult["structuredContent"] as? [String: Any])?["meetings"] as? [[String: Any]])
            #expect(queriedMeetings.allSatisfy { $0["attendees"] == nil })

            let meetingCall = try Self.json(server.handleInternalTestLine(#"""
            {"jsonrpc":"2.0","id":8,"method":"tools/call","params":{"name":"get_meetings","arguments":{"meeting_ids":["\#(fixture
                .firstMeetingID.uuidString)","\#(fixture.recurringMeetingID.uuidString)"]}}}
            """#))
            let meetingContents = try #require((((meetingCall["result"] as? [String: Any])?["structuredContent"] as? [String: Any])?[
                "meetings"
            ] as? [[String: Any]]))
            let meetingContent = meetingContents.first
            #expect((meetingContent?["summary"] as? String)?.contains("[Transcript 00:00:15]") == true)
            #expect((meetingContent?["attendees"] as? [Any])?.isEmpty == true)
            let recurringAttendees = try #require(meetingContents.last?["attendees"] as? [[String: String]])
            #expect(recurringAttendees == [["email": "hanako@example.com", "display_name": "山田 花子 Élodie Straße"]])
            let structuredCall = try Self.json(server.handleInternalTestLine(#"""
            {"jsonrpc":"2.0","id":8,"method":"tools/call","params":{"name":"get_meetings","arguments":{"meeting_ids":["\#(fixture
                .firstMeetingID.uuidString)"],"summary_format":"structured"}}}
            """#))
            let structuredContent = (((structuredCall["result"] as? [String: Any])?["structuredContent"] as? [String: Any])?["meetings"]
                as? [[String: Any]])?.first
            let summaryDocument = try #require(structuredContent?["structured_summary"] as? [String: Any])
            #expect(summaryDocument["schema_version"] as? Int == 3)
            #expect(summaryDocument["schemaVersion"] == nil)
            let sections = try #require(summaryDocument["sections"] as? [[String: Any]])
            let blocks = try #require(sections.first?["blocks"] as? [[String: Any]])
            #expect(sections.first?["id"] is String)
            #expect(blocks.allSatisfy { $0["id"] is String })
            #expect(blocks.contains { $0["screenshot_id"] as? String == fixture.firstScreenshotID.uuidString })

            let transcriptCall = try Self.json(server.handleInternalTestLine(#"""
            {"jsonrpc":"2.0","id":9,"method":"tools/call","params":{"name":"get_meeting_transcript","arguments":{"meeting_id":"\#(fixture
                .firstMeetingID.uuidString)","limit":1}}}
            """#))
            let transcriptContent = ((transcriptCall["result"] as? [String: Any])?["structuredContent"] as? [String: Any])
            #expect(transcriptContent?["segments"] != nil)
            #expect(transcriptContent?["next_cursor"] is String)

            let screenshotCall = try Self.json(server.handleInternalTestLine(#"""
            {"jsonrpc":"2.0","id":12,"method":"tools/call","params":{"name":"get_screenshots","arguments":{"screenshot_ids":["\#(fixture
                .firstScreenshotID.uuidString)","\#(fixture.secondScreenshotID.uuidString)"]}}}
            """#))
            let screenshotResult = try #require(screenshotCall["result"] as? [String: Any])
            let screenshotContent = try #require(screenshotResult["content"] as? [[String: Any]])
            #expect(screenshotContent.map { $0["type"] as? String } == ["text", "text", "image", "text", "image"])
            #expect((screenshotContent.last?["data"] as? String)?.isEmpty == false)
            let screenshotStructured = try #require(screenshotResult["structuredContent"] as? [String: Any])
            let selectedScreenshots = try #require(screenshotStructured["screenshots"] as? [[String: Any]])
            #expect(selectedScreenshots.compactMap { $0["id"] as? String } == [
                fixture.firstScreenshotID.uuidString,
                fixture.secondScreenshotID.uuidString,
            ])

            let metadataOnlyCall = try Self.json(server.handleInternalTestLine(#"""
            {"jsonrpc":"2.0","id":14,"method":"tools/call","params":{"name":"get_screenshots","arguments":{"screenshot_ids":["\#(fixture
                .firstScreenshotID.uuidString)"],"include_images":false}}}
            """#))
            let metadataOnlyContent = ((metadataOnlyCall["result"] as? [String: Any])?["content"] as? [[String: Any]])
            #expect(metadataOnlyContent?.map { $0["type"] as? String } == ["text"])

            let rangeWithoutMeeting = try Self.json(server.handleInternalTestLine(#"""
            {"jsonrpc":"2.0","id":15,"method":"tools/call","params":{"name":"query_screenshots","arguments":{"from_elapsed_seconds":15}}}
            """#))
            #expect((rangeWithoutMeeting["error"] as? [String: Any])?["code"] as? Int == -32602)
            let removedTool = try Self.json(server.handleInternalTestLine(#"""
            {"jsonrpc":"2.0","id":16,"method":"tools/call","params":{"name":"get_meeting_screenshots","arguments":{"meeting_id":"\#(fixture
                .firstMeetingID.uuidString)","from_elapsed_seconds":15,"to_elapsed_seconds":17}}}
            """#))
            #expect((removedTool["error"] as? [String: Any])?["code"] as? Int == -32602)

            let invalid = try Self.json(server.handleInternalTestLine(#"""
            {"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"query_meetings","arguments":{"unexpected":true}}}
            """#))
            #expect((invalid["error"] as? [String: Any])?["code"] as? Int == -32602)
            let unknown = try Self.json(server.handleInternalTestLine(#"""
            {"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"unknown","arguments":{}}}
            """#))
            #expect((unknown["error"] as? [String: Any])?["code"] as? Int == -32602)
            let nonObjectArguments = try Self.json(server.handleInternalTestLine(#"""
            {"jsonrpc":"2.0","id":10,"method":"tools/call","params":{"name":"query_meetings","arguments":"invalid"}}
            """#))
            #expect((nonObjectArguments["error"] as? [String: Any])?["code"] as? Int == -32602)
            let invalidVersion = try Self.json(server.handleInternalTestLine(#"""
            {"jsonrpc":"1.0","id":11,"method":"ping"}
            """#))
            #expect((invalidVersion["error"] as? [String: Any])?["code"] as? Int == -32600)

            let missingWorkspaceStore = try fixture.store(workspaceID: UUID.v7())
            let missingWorkspaceServer = DahliaMCPServer(store: missingWorkspaceStore)
            let missing = try Self.json(missingWorkspaceServer.handleInternalTestLine(#"{"jsonrpc":"2.0","id":4,"method":"initialize","params":{}}"#))
            #expect((missing["error"] as? [String: Any])?["code"] as? Int == -32000)
        }

        @Test
        func mcpScreenshotsReturnStoredBytesAndRejectRemovedImageSize() throws {
            let fixture = try Fixture()
            let largeImage = try #require(Self.makeImage(width: 2048, height: 512))
            let largeData = try #require(ImageEncoder.encode(largeImage, quality: 0.9))
            try fixture.updateFirstScreenshot(data: largeData)
            let server = try DahliaMCPServer(store: fixture.store(workspaceID: fixture.primaryWorkspaceID))
            _ = server.handleInternalTestLine(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}"#)
            _ = server.handleInternalTestLine(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)

            func call(id: Int = 2, arguments: [String: Any]) throws -> [String: Any] {
                let request: [String: Any] = [
                    "jsonrpc": "2.0",
                    "id": id,
                    "method": "tools/call",
                    "params": ["name": "get_screenshots", "arguments": arguments],
                ]
                let requestData = try JSONSerialization.data(withJSONObject: request)
                let requestString = try #require(String(data: requestData, encoding: .utf8))
                return try Self.json(server.handleInternalTestLine(requestString))
            }

            func screenshotData() throws -> Data {
                let response = try call(arguments: ["screenshot_ids": [fixture.firstScreenshotID.uuidString]])
                let result = try #require(response["result"] as? [String: Any])
                let content = try #require(result["content"] as? [[String: Any]])
                let image = try #require(content.first { $0["type"] as? String == "image" })
                let encoded = try #require(image["data"] as? String)
                return try #require(Data(base64Encoded: encoded))
            }

            #expect(try screenshotData() == largeData)

            let removedOption = try call(id: 3, arguments: [
                "screenshot_ids": [fixture.firstScreenshotID.uuidString],
                "image_size": "original",
            ])
            #expect((removedOption["error"] as? [String: Any])?["code"] as? Int == -32602)
        }

        @Test
        func meetingCursorScopeDistinguishesDelimitersAndSubsecondDates() throws {
            let fixture = try Fixture()
            try fixture.manager.dbQueue.write { db in
                try db.execute(
                    sql: "UPDATE meetings SET name = ? WHERE id IN (?, ?)",
                    arguments: ["Plan\u{1f}Acme", fixture.firstMeetingID, fixture.secondMeetingID]
                )
            }
            let store = try fixture.store(workspaceID: fixture.primaryWorkspaceID)
            let delimiterCursor = try #require(store.queryMeetings(.init(
                query: "Plan\u{1f}Acme",
                simple: true,
                limit: 1
            )).nextCursor)
            #expect(throws: MeetingAccessError.invalidCursor) {
                try store.queryMeetings(.init(
                    query: "Plan",
                    simple: true,
                    project: "Acme",
                    limit: 1,
                    cursor: delimiterCursor
                ))
            }

            let dateCursor = try #require(store.queryMeetings(.init(
                createdFrom: Date(timeIntervalSince1970: 0.1),
                limit: 1
            )).nextCursor)
            #expect(throws: MeetingAccessError.invalidCursor) {
                try store.queryMeetings(.init(
                    createdFrom: Date(timeIntervalSince1970: 0.2),
                    limit: 1,
                    cursor: dateCursor
                ))
            }
        }

        @Test
        func screenshotOptionsAreValidatedBeforeResolvingAWorkspace() throws {
            let fixture = try Fixture()
            let server = try DahliaMCPServer(databaseURL: fixture.databaseURL)
            _ = server.handleLine(#"{"jsonrpc":"2.0","id":1,"method":"initialize"}"#)
            _ = server.handleLine(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
            let missingID = TypeID.encode(UUID(), as: .attachment)
            for id in [TypeID.encode(fixture.firstScreenshotID, as: .attachment), missingID, "att_invalid"] {
                for invalid in ["false", 0, NSNull()] as [Any] {
                    let request = try JSONSerialization.data(withJSONObject: [
                        "jsonrpc": "2.0", "id": 2, "method": "tools/call",
                        "params": ["name": "get_screenshots", "arguments": ["screenshot_ids": [id], "include_images": invalid]],
                    ])
                    let response = try Self.json(server.handleLine(String(decoding: request, as: UTF8.self)))
                    #expect((response["error"] as? [String: Any])?["code"] as? Int == -32602)
                }
            }
        }

        @Test
        func screenshotIDSelectorRejectsPaginationArguments() throws {
            let fixture = try Fixture()
            let server = try DahliaMCPServer(store: fixture.store(workspaceID: fixture.primaryWorkspaceID))
            _ = server.handleInternalTestLine(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}"#)
            _ = server.handleInternalTestLine(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
            let response = try Self.json(server.handleInternalTestLine(#"""
            {"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"get_screenshots","arguments":{"screenshot_ids":["\#(fixture
                .firstScreenshotID.uuidString)"],"limit":1}}}
            """#))
            #expect((response["error"] as? [String: Any])?["code"] as? Int == -32602)

            func call(ids: [String]) throws -> [String: Any] {
                let request: [String: Any] = [
                    "jsonrpc": "2.0",
                    "id": 3,
                    "method": "tools/call",
                    "params": [
                        "name": "get_screenshots",
                        "arguments": ["screenshot_ids": ids],
                    ],
                ]
                let data = try JSONSerialization.data(withJSONObject: request)
                return try Self.json(server.handleInternalTestLine(String(decoding: data, as: UTF8.self)))
            }

            let invalidSelections = try [
                call(ids: []),
                call(ids: [fixture.firstScreenshotID.uuidString, fixture.firstScreenshotID.uuidString]),
                call(ids: (0 ..< 11).map { _ in UUID.v7().uuidString }),
            ]
            #expect(invalidSelections.allSatisfy { ($0["error"] as? [String: Any])?["code"] as? Int == -32602 })
            // A malformed ID fails alone instead of failing the call. The test client cannot encode a mixed array, so the
            // valid entry is sent as a TypeID already.
            let malformed = try call(ids: ["not-a-uuid", TypeID.encode(fixture.firstScreenshotID, as: .attachment)])
            let malformedResult = try #require((malformed["result"] as? [String: Any])?["structuredContent"] as? [String: Any])
            #expect((malformedResult["errors"] as? [[String: Any]])?.first?["error"] as? String == "invalid_id")
            #expect((malformedResult["screenshots"] as? [[String: Any]])?.count == 1)
        }

        @Test
        func elapsedTimeInputsRejectInvalidRanges() throws {
            let fixture = try Fixture()
            let server = try DahliaMCPServer(store: fixture.store(workspaceID: fixture.primaryWorkspaceID))
            _ = server.handleInternalTestLine(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}"#)
            _ = server.handleInternalTestLine(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
            let response = try Self.json(server.handleInternalTestLine(#"""
            {"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"get_meeting_transcript","arguments":{"meeting_id":"\#(fixture
                .firstMeetingID.uuidString)","from_elapsed_seconds":2,"to_elapsed_seconds":1}}}
            """#))
            #expect((response["error"] as? [String: Any])?["code"] as? Int == -32602)
        }

        @Test
        func oldDatabaseRequiresOpeningDahliaForMigration() throws {
            let databaseURL = URL.temporaryDirectory
                .appending(path: "dahlia-meeting-access-v18-\(UUID.v7().uuidString)")
                .appendingPathExtension("sqlite")
            defer { try? FileManager.default.removeItem(at: databaseURL) }
            let workspaceID = UUID.v7()
            let queue = try DatabaseQueue(path: databaseURL.path)
            try queue.write { db in
                try db.execute(sql: "CREATE TABLE workspaces (id BLOB PRIMARY KEY, name TEXT NOT NULL)")
                try db.execute(sql: "CREATE TABLE meetings (id BLOB PRIMARY KEY, workspace_id BLOB NOT NULL, name TEXT NOT NULL)")
                try db.execute(sql: "INSERT INTO workspaces (id, name) VALUES (?, ?)", arguments: [workspaceID, "Old"])
            }
            let store = try MeetingAccessStore(databaseURL: databaseURL, workspaceID: workspaceID)

            #expect(throws: MeetingAccessError.databaseUpgradeRequired) {
                try store.scopedWorkspace()
            }
        }

        @Test
        func v24DatabaseRequiresOpeningDahliaForMeetingAccess() throws {
            let databaseURL = URL.temporaryDirectory
                .appending(path: "dahlia-meeting-access-v24-\(UUID.v7().uuidString)")
                .appendingPathExtension("sqlite")
            defer { try? FileManager.default.removeItem(at: databaseURL) }
            let workspace = WorkspaceRecord(id: .v7(), path: "/tmp/before-v25", name: "Before v25", createdAt: .now, lastOpenedAt: .now)
            let queue = try DatabaseQueue(path: databaseURL.path)
            try AppDatabaseManager.migrator.migrate(queue, upTo: "v24_projectWorkspaceHierarchy")
            try queue.write { db in
                try insertLegacyWorkspace(workspace, in: db)
            }
            let store = try MeetingAccessStore(databaseURL: databaseURL, workspaceID: workspace.id)

            #expect(throws: MeetingAccessError.databaseUpgradeRequired) {
                try store.scopedWorkspace()
            }
        }

        @Test
        func v34DatabaseRequiresOpeningDahliaForSearchSchema() throws {
            let databaseURL = URL.temporaryDirectory
                .appending(path: "dahlia-meeting-access-v34-\(UUID.v7().uuidString)")
                .appendingPathExtension("sqlite")
            defer { try? FileManager.default.removeItem(at: databaseURL) }
            let workspace = WorkspaceRecord(id: .v7(), path: "/tmp/before-v35", name: "Before v35", createdAt: .now, lastOpenedAt: .now)
            let queue = try DatabaseQueue(path: databaseURL.path)
            try AppDatabaseManager.migrator.migrate(queue, upTo: "v34_meetingRecordingStartedAt")
            try queue.write { try insertLegacyWorkspace(workspace, in: $0) }
            let store = try MeetingAccessStore(databaseURL: databaseURL, workspaceID: workspace.id)

            #expect(throws: MeetingAccessError.databaseUpgradeRequired) {
                try store.scopedWorkspace()
            }
            #expect(throws: MeetingAccessError.databaseUpgradeRequired) {
                try store.queryMeetings(.init(query: "meeting"))
            }
        }

        @Test
        func v35DatabaseRequiresOpeningDahliaForSummarySearchSchema() throws {
            let databaseURL = URL.temporaryDirectory
                .appending(path: "dahlia-meeting-access-v35-\(UUID.v7().uuidString)")
                .appendingPathExtension("sqlite")
            defer { try? FileManager.default.removeItem(at: databaseURL) }
            let workspace = WorkspaceRecord(id: .v7(), path: "/tmp/before-v36", name: "Before v36", createdAt: .now, lastOpenedAt: .now)
            let queue = try DatabaseQueue(path: databaseURL.path)
            try AppDatabaseManager.migrator.migrate(queue, upTo: "v35_searchDocuments")
            try queue.write { try insertLegacyWorkspace(workspace, in: $0) }
            let store = try MeetingAccessStore(databaseURL: databaseURL, workspaceID: workspace.id)

            #expect(throws: MeetingAccessError.databaseUpgradeRequired) {
                try store.scopedWorkspace()
            }
        }

        @Test
        func projectSchemaWithoutNameKeyRequiresOpeningDahliaForMigration() throws {
            let databaseURL = URL.temporaryDirectory
                .appending(path: "dahlia-meeting-access-project-schema-\(UUID.v7().uuidString)")
                .appendingPathExtension("sqlite")
            defer { try? FileManager.default.removeItem(at: databaseURL) }
            let workspaceID = UUID.v7()
            let queue = try DatabaseQueue(path: databaseURL.path)
            try queue.write { db in
                try db.execute(sql: "CREATE TABLE workspaces (id BLOB PRIMARY KEY, name TEXT NOT NULL)")
                try db.execute(sql: "CREATE TABLE meetings (id BLOB PRIMARY KEY, description TEXT NOT NULL)")
                try db.execute(sql: """
                CREATE TABLE summaries (
                    meetingId BLOB PRIMARY KEY,
                    title TEXT NOT NULL,
                    document TEXT NOT NULL,
                    createdAt DATETIME NOT NULL
                )
                """)
                try db.execute(sql: """
                CREATE TABLE projects (
                    id BLOB PRIMARY KEY,
                    parentProjectId BLOB,
                    name TEXT NOT NULL,
                    projectType TEXT,
                    revision INTEGER NOT NULL
                )
                """)
                try db.execute(sql: "INSERT INTO workspaces (id, name) VALUES (?, ?)", arguments: [workspaceID, "Old"])
            }
            let store = try MeetingAccessStore(databaseURL: databaseURL, workspaceID: workspaceID)

            #expect(throws: MeetingAccessError.databaseUpgradeRequired) {
                try store.scopedWorkspace()
            }
        }

        @Test
        func v20SummaryColumnsRequireOpeningDahliaForMigration() throws {
            let databaseURL = URL.temporaryDirectory
                .appending(path: "dahlia-meeting-access-v20-\(UUID.v7().uuidString)")
                .appendingPathExtension("sqlite")
            defer { try? FileManager.default.removeItem(at: databaseURL) }
            let workspaceID = UUID.v7()
            let queue = try DatabaseQueue(path: databaseURL.path)
            try queue.write { db in
                try db.execute(sql: "CREATE TABLE workspaces (id BLOB PRIMARY KEY, name TEXT NOT NULL)")
                try db.execute(sql: "CREATE TABLE meetings (id BLOB PRIMARY KEY, description TEXT NOT NULL)")
                try db.execute(
                    sql: """
                    CREATE TABLE summaries (
                        meetingId BLOB PRIMARY KEY,
                        title TEXT NOT NULL,
                        summary TEXT NOT NULL,
                        document TEXT,
                        googleFileId TEXT,
                        workspaceRelativePath TEXT,
                        createdAt DATETIME NOT NULL
                    )
                    """
                )
                try db.execute(sql: "INSERT INTO workspaces (id, name) VALUES (?, ?)", arguments: [workspaceID, "Old"])
            }
            let store = try MeetingAccessStore(databaseURL: databaseURL, workspaceID: workspaceID)

            #expect(throws: MeetingAccessError.databaseUpgradeRequired) {
                try store.scopedWorkspace()
            }
        }

        private static func json(_ line: String?) throws -> [String: Any] {
            let line = try #require(line)
            let value = try JSONSerialization.jsonObject(with: Data(line.utf8))
            return try #require(value as? [String: Any])
        }

        private static func makeImage(width: Int, height: Int) -> CGImage? {
            guard let context = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return nil }
            context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            return context.makeImage()
        }

    }

    @MainActor
    struct MCPDiscoveryContractTests {
        @Test
        func exposesRelationshipKeys() async throws {
            let fixture = try Fixture()
            await fixture.searchIndexer.drain()
            let server = try DahliaMCPServer(store: fixture.store(workspaceID: fixture.primaryWorkspaceID))

            let initialized = try Self.json(server.handleInternalTestLine(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}"#))
            let instructions = try #require((initialized["result"] as? [String: Any])?["instructions"] as? String)
            #expect(instructions.contains("ical_uid"))
            #expect(instructions.contains("project_id"))
            #expect(instructions.contains("transcripts or screenshots only when supporting evidence is needed"))
            #expect(server.handleInternalTestLine(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#) == nil)

            let tools = try Self.json(server.handleInternalTestLine(#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#))
            let definitions = ((tools["result"] as? [String: Any])?["tools"] as? [[String: Any]]) ?? []
            let queryDefinition = try #require(definitions.first { $0["name"] as? String == "query_meetings" })
            let queryDescription = try #require(queryDefinition["description"] as? String)
            #expect(queryDescription.contains("Omit unused properties entirely; do not send empty strings"))
            #expect(queryDescription.contains("Project names and paths are not searched by query"))
            let inputSchema = try #require(queryDefinition["inputSchema"] as? [String: Any])
            let inputProperties = try #require(inputSchema["properties"] as? [String: Any])
            let queryProperty = try #require(inputProperties["query"] as? [String: Any])
            #expect((queryProperty["description"] as? String)?.contains("use project or project_id instead") == true)
            #expect(inputProperties["ical_uid"] != nil)
            #expect(inputProperties["attendee"] != nil)
            #expect(inputProperties["project_id"] != nil)
            #expect(inputProperties["simple"] != nil)
            #expect(!definitions.contains { $0["name"] as? String == "query_customer_intelligence_proposals" })
            let outputSchema = try #require(queryDefinition["outputSchema"] as? [String: Any])
            let outputProperties = try #require(outputSchema["properties"] as? [String: Any])
            let meetingsSchema = try #require(outputProperties["meetings"] as? [String: Any])
            let meetingSchema = try #require(meetingsSchema["items"] as? [String: Any])
            let meetingProperties = try #require(meetingSchema["properties"] as? [String: Any])
            #expect(meetingProperties["project_id"] != nil)
            #expect(meetingProperties["ical_uid"] != nil)
            #expect(meetingProperties["recurrence_id"] != nil)

            let metadataQuery = try Self.json(server.handleInternalTestLine(#"""
            {"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"query_meetings","arguments":{"query":"planning"}}}
            """#))
            let metadataContent = (metadataQuery["result"] as? [String: Any])?["structuredContent"] as? [String: Any]
            let meeting = try #require((metadataContent?["meetings"] as? [[String: Any]])?.first)
            #expect(meeting["project_id"] as? String == fixture.primaryProjectID.uuidString)
            #expect(meeting["ical_uid"] as? String == "roadmap@example.com")
            #expect((meeting["recurrence_id"] as? String)?.isEmpty == true)

            let simpleQuery = try Self.json(server.handleInternalTestLine(#"""
            {"jsonrpc":"2.0","id":31,"method":"tools/call","params":{"name":"query_meetings","arguments":{
                "query":"anning","simple":true
            }}}
            """#))
            let simpleContent = (simpleQuery["result"] as? [String: Any])?["structuredContent"] as? [String: Any]
            #expect((simpleContent?["meetings"] as? [[String: Any]])?.first?["id"] as? String == fixture.firstMeetingID.uuidString)

            for (id, simple) in [(32, false), (33, true)] {
                let summaryQuery = try Self.json(server.handleInternalTestLine(#"""
                {"jsonrpc":"2.0","id":\#(id),"method":"tools/call","params":{"name":"query_meetings","arguments":{
                    "query":"\#(simple ? "cret bo" : "secret body")","simple":\#(simple)
                }}}
                """#))
                let summaryContent = (summaryQuery["result"] as? [String: Any])?["structuredContent"] as? [String: Any]
                let meetings = summaryContent?["meetings"] as? [[String: Any]]
                #expect(simple ? meetings?.isEmpty == true : meetings?.first?["id"] as? String == fixture.firstMeetingID.uuidString)
            }

            let projectQuery = try Self.json(server.handleInternalTestLine(#"""
            {"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"query_meetings","arguments":{"project_id":"\#(fixture
                .primaryProjectID.uuidString)"}}}
            """#))
            let projectContent = (projectQuery["result"] as? [String: Any])?["structuredContent"] as? [String: Any]
            #expect((projectContent?["meetings"] as? [[String: Any]])?.count == 2)

            let icalQuery = try Self.json(server.handleInternalTestLine(#"""
            {"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"query_meetings","arguments":{"ical_uid":"roadmap@example.com"}}}
            """#))
            let icalContent = (icalQuery["result"] as? [String: Any])?["structuredContent"] as? [String: Any]
            let icalMeetings = icalContent?["meetings"] as? [[String: Any]]
            #expect(icalMeetings?.compactMap { $0["id"] as? String } == [
                fixture.firstMeetingID.uuidString,
                fixture.recurringMeetingID.uuidString,
            ])

            let invalidProjectID = try Self.json(server.handleInternalTestLine(#"""
            {"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"query_meetings","arguments":{"project_id":"not-a-uuid"}}}
            """#))
            #expect((invalidProjectID["error"] as? [String: Any])?["code"] as? Int == -32602)

            let blankFilters = try Self.json(server.handleLine(#"""
            {"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"query_meetings","arguments":{
                "attendee":" ","created_before":"","created_from":" ","cursor":"","ical_uid":"   ",
                "limit":50,"project":"","project_id":"","query":""
            }}}
            """#))
            #expect(blankFilters["error"] == nil)
            #expect((blankFilters["result"] as? [String: Any])?["structuredContent"] != nil)

            for invalidTypedArguments in [#"{"limit":""}"#] {
                let invalidTypedValue = try Self.json(server.handleInternalTestLine(#"""
                {"jsonrpc":"2.0","id":8,"method":"tools/call","params":{"name":"query_meetings","arguments":\#(invalidTypedArguments)}}
                """#))
                #expect((invalidTypedValue["error"] as? [String: Any])?["code"] as? Int == -32602)
            }
        }

        private static func json(_ line: String?) throws -> [String: Any] {
            let line = try #require(line)
            let value = try JSONSerialization.jsonObject(with: Data(line.utf8))
            return try #require(value as? [String: Any])
        }
    }

    @MainActor
    final class Fixture {
        let databaseURL: URL
        let rootURL: URL
        let primaryWorkspaceURL: URL
        let otherWorkspaceURL: URL
        let manager: AppDatabaseManager
        let searchIndexer: BackgroundJobWorker
        let primaryWorkspaceID = UUID.v7()
        let otherWorkspaceID = UUID.v7()
        let primaryProjectID = UUID.v7()
        let firstMeetingID = UUID.v7()
        let secondMeetingID = UUID.v7()
        let recurringMeetingID = UUID.v7()
        let otherWorkspaceMeetingID = UUID.v7()
        let firstSegmentID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let secondSegmentID = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        let firstScreenshotID = UUID(uuidString: "00000000-0000-0000-0000-000000000011")!
        let secondScreenshotID = UUID(uuidString: "00000000-0000-0000-0000-000000000012")!
        let otherWorkspaceScreenshotID = UUID(uuidString: "00000000-0000-0000-0000-000000000013")!
        let otherWorkspaceProjectID = UUID.v7()
        let otherWorkspaceSessionID = UUID.v7()
        var primaryMeetingIDs: Set<UUID> { [firstMeetingID, secondMeetingID, recurringMeetingID] }
        var projectMeetingIDs: Set<UUID> { [firstMeetingID, secondMeetingID] }
        var primaryScreenshotIDs: Set<UUID> { [firstScreenshotID, secondScreenshotID] }
        let imageData = Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAFgAI/ScL9WQAAAABJRU5ErkJggg=="
        )!

        init() throws {
            rootURL = URL.temporaryDirectory.appending(path: "dahlia-meeting-access-\(UUID.v7().uuidString)")
            primaryWorkspaceURL = rootURL.appending(path: "primary", directoryHint: .isDirectory)
            otherWorkspaceURL = rootURL.appending(path: "other", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(
                at: primaryWorkspaceURL.appending(path: "Acme", directoryHint: .isDirectory),
                withIntermediateDirectories: true
            )
            try FileManager.default.createDirectory(at: otherWorkspaceURL, withIntermediateDirectories: true)
            databaseURL = rootURL.appending(path: "database.sqlite")
            manager = try AppDatabaseManager.migratedFile(path: databaseURL.path)
            searchIndexer = BackgroundJobWorker(
                dbQueue: manager.dataStore,
                screenshotAnalyzer: ScreenshotAnalysisService(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            )
            let createdAt = Date(timeIntervalSince1970: 1_800_000_000)
            let sessionID = UUID.v7()

            try manager.dbQueue.write { db in
                try insertMetadata(in: db, createdAt: createdAt, projectID: primaryProjectID)
                try insertContent(in: db, createdAt: createdAt, sessionID: sessionID)
            }
        }

        private func insertMetadata(in db: Database, createdAt: Date, projectID: UUID) throws {
            for workspace in [
                WorkspaceRecord(
                    id: primaryWorkspaceID,
                    path: primaryWorkspaceURL.path,
                    name: "Primary",
                    createdAt: createdAt,
                    lastOpenedAt: createdAt
                ),
                WorkspaceRecord(
                    id: otherWorkspaceID,
                    path: otherWorkspaceURL.path,
                    name: "Other",
                    createdAt: createdAt,
                    lastOpenedAt: createdAt
                ),
            ] {
                try workspace.insert(db)
            }
            try ProjectRecord(id: projectID, workspaceId: primaryWorkspaceID, path: "Acme", createdAt: createdAt).insert(db)
            try ProjectRecord(
                id: otherWorkspaceProjectID,
                workspaceId: otherWorkspaceID,
                path: "Other workspace project",
                createdAt: createdAt
            ).insert(db)
            try insertCalendarEvents(in: db, createdAt: createdAt)
            try insertMeetings(in: db, createdAt: createdAt, projectID: projectID)
        }

        private func insertCalendarEvents(in db: Database, createdAt: Date) throws {
            try insertCalendarEvent(
                in: db,
                createdAt: createdAt,
                icalUID: "roadmap@example.com",
                recurrenceID: "",
                title: "Roadmap review",
                startOffset: 0
            )
            try insertCalendarEvent(
                in: db,
                createdAt: createdAt,
                icalUID: "roadmap@example.com",
                recurrenceID: "20300115T000000Z",
                title: "Series follow-up",
                startOffset: 7200,
                participants: [
                    CalendarParticipant(email: "Hanako@Example.com", displayName: "山田 花子 Élodie Straße", kind: .person, isCurrentUser: false),
                ]
            )
            try insertCalendarEvent(
                in: db,
                createdAt: createdAt,
                icalUID: "budget@example.com",
                recurrenceID: "",
                title: "Budget review",
                startOffset: 3600
            )
        }

        private func insertCalendarEvent(
            in db: Database,
            createdAt: Date,
            icalUID: String,
            recurrenceID: String,
            title: String,
            startOffset: TimeInterval,
            participants: [CalendarParticipant] = []
        ) throws {
            let startDate = createdAt.addingTimeInterval(startOffset)
            try CalendarEventRecord(
                now: createdAt,
                event: CalendarEvent(
                    id: "\(icalUID)-\(recurrenceID)",
                    calendarID: "work",
                    calendarName: "Work",
                    calendarColorHex: "#000000",
                    platformId: "\(icalUID)-\(recurrenceID)",
                    title: title,
                    description: "Calendar description",
                    icalUid: icalUID,
                    recurrenceId: recurrenceID,
                    startDate: startDate,
                    endDate: startDate.addingTimeInterval(3600),
                    isAllDay: false,
                    participants: participants,
                    conferenceURI: nil
                ),
                key: CalendarEventKey(icalUid: icalUID, recurrenceId: recurrenceID)
            ).insert(db)
        }

        private func insertMeetings(in db: Database, createdAt: Date, projectID: UUID) throws {
            try MeetingRecord(
                id: firstMeetingID,
                workspaceId: primaryWorkspaceID,
                projectId: projectID,
                name: "AI planning title",
                description: "Product planning decisions",
                status: .ready,
                createdAt: createdAt.addingTimeInterval(20),
                updatedAt: createdAt,
                calendarEventIcalUid: "roadmap@example.com",
                calendarEventRecurrenceId: ""
            ).insert(db)
            try MeetingRecord(
                id: secondMeetingID,
                workspaceId: primaryWorkspaceID,
                projectId: projectID,
                name: "Budget 100% review",
                status: .ready,
                createdAt: createdAt.addingTimeInterval(10),
                updatedAt: createdAt,
                calendarEventIcalUid: "budget@example.com",
                calendarEventRecurrenceId: ""
            ).insert(db)
            try MeetingRecord(
                id: recurringMeetingID,
                workspaceId: primaryWorkspaceID,
                projectId: nil,
                name: "Recurring series follow-up",
                status: .ready,
                createdAt: createdAt.addingTimeInterval(5),
                updatedAt: createdAt,
                calendarEventIcalUid: "roadmap@example.com",
                calendarEventRecurrenceId: "20300115T000000Z"
            ).insert(db)
            let tag = TagRecord(name: "launch-tag", colorHex: "#808080", createdAt: createdAt)
            try tag.insert(db)
            try MeetingTagRecord(meetingId: firstMeetingID, tagId: db.lastInsertedRowID).insert(db)
            try MeetingRecord(
                id: otherWorkspaceMeetingID,
                workspaceId: otherWorkspaceID,
                projectId: nil,
                name: "Other workspace",
                status: .ready,
                createdAt: createdAt.addingTimeInterval(30),
                updatedAt: createdAt,
                calendarEventIcalUid: "roadmap@example.com",
                calendarEventRecurrenceId: ""
            ).insert(db)
        }

        private func insertContent(in db: Database, createdAt: Date, sessionID: UUID) throws {
            try SummaryContent(
                meetingId: firstMeetingID,
                title: "AI planning title",
                document: SummaryDocument(
                    title: "AI planning title",
                    sections: [
                        SummarySection(
                            id: .v7(),
                            heading: "Summary",
                            blocks: [
                                .paragraph("Markdown secret body", transcriptRef: TranscriptReference(time: "00:00:15")),
                                .image(
                                    screenshotId: firstScreenshotID,
                                    caption: "Referenced screen",
                                    transcriptRef: TranscriptReference(time: "00:00:16")
                                ),
                            ]
                        ),
                    ]
                ).databaseJSONString(),
                createdAt: createdAt
            ).insert(db)
            try RecordingSessionRecord(
                id: sessionID,
                meetingId: firstMeetingID,
                startedAt: createdAt,
                endedAt: createdAt.addingTimeInterval(20),
                duration: 20,
                offsetSeconds: 10,
                createdAt: createdAt,
                updatedAt: createdAt
            ).insert(db)
            try RecordingSessionRecord(
                id: otherWorkspaceSessionID,
                meetingId: otherWorkspaceMeetingID,
                startedAt: createdAt,
                endedAt: createdAt.addingTimeInterval(20),
                duration: 20,
                offsetSeconds: 1000,
                createdAt: createdAt,
                updatedAt: createdAt
            ).insert(db)
            try TranscriptContent(
                id: firstSegmentID,
                meetingId: firstMeetingID,
                sessionId: sessionID,
                startTime: createdAt.addingTimeInterval(5),
                endTime: createdAt.addingTimeInterval(7),
                text: "Original secret body",
                translatedText: "Translated text",
                isConfirmed: true,
                audioSource: "mic"
            ).insert(db)
            try TranscriptContent(
                id: secondSegmentID,
                meetingId: firstMeetingID,
                sessionId: sessionID,
                startTime: createdAt.addingTimeInterval(5),
                endTime: createdAt.addingTimeInterval(8),
                text: "Second original body",
                translatedText: nil,
                isConfirmed: true,
                audioSource: "system"
            ).insert(db)
            try TranscriptContent(
                id: .v7(),
                meetingId: firstMeetingID,
                sessionId: sessionID,
                startTime: createdAt.addingTimeInterval(8),
                text: "Unconfirmed text",
                translatedText: nil,
                isConfirmed: false,
                speakerLabel: nil
            ).insert(db)
            try MeetingScreenshotRecord(
                id: firstScreenshotID,
                meetingId: firstMeetingID,
                sessionId: sessionID,
                capturedAt: createdAt.addingTimeInterval(6),
                imageData: imageData,
                mimeType: "image/png"
            ).insertLegacyForTesting(db)
            try MeetingScreenshotRecord(
                id: secondScreenshotID,
                meetingId: firstMeetingID,
                capturedAt: createdAt.addingTimeInterval(25),
                imageData: imageData,
                mimeType: "image/png"
            ).insertLegacyForTesting(db)
            try MeetingScreenshotRecord(
                id: otherWorkspaceScreenshotID,
                meetingId: otherWorkspaceMeetingID,
                sessionId: otherWorkspaceSessionID,
                capturedAt: createdAt.addingTimeInterval(6),
                imageData: imageData,
                mimeType: "image/png"
            ).insertLegacyForTesting(db)
        }

        deinit {
            try? FileManager.default.removeItem(at: databaseURL)
            try? FileManager.default.removeItem(at: rootURL)
        }

        func store(workspaceID: UUID, allowsWrites: Bool = false) throws -> MeetingAccessStore {
            try MeetingAccessStore(
                databaseURL: databaseURL,
                workspaceID: workspaceID,
                allowsWrites: allowsWrites
            )
        }

        func updateFirstScreenshot(data: Data) throws {
            try manager.dbQueue.write { db in
                try db.execute(
                    sql: "UPDATE file_migration_content SET imageData = ? WHERE fileId = ?",
                    arguments: [data, firstScreenshotID]
                )
            }
        }

        func insertWorkspaceExport(meetingID: UUID, relativePath: String) throws {
            let now = Date()
            try manager.dbQueue.write { db in
                try db.execute(
                    sql: """
                    INSERT INTO summary_exports (meetingId, type, url, createdAt, updatedAt)
                    VALUES (?, 'vault', ?, ?, ?)
                    """,
                    arguments: [meetingID, "vault:///\(relativePath)", now, now]
                )
            }
        }

        func storedDocument(meetingID: UUID) throws -> String {
            try manager.dbQueue.read { db in
                try String.fetchOne(
                    db,
                    sql: "SELECT document FROM summary_bodies WHERE meetingId = ?",
                    arguments: [meetingID]
                )
            } ?? ""
        }

        func replaceSummaryDocument(meetingID: UUID, document: SummaryDocument) throws {
            try replaceSummaryDocument(meetingID: meetingID, databaseJSON: document.databaseJSONString())
        }

        func replaceSummaryDocument(meetingID: UUID, databaseJSON: String) throws {
            try manager.dbQueue.write { db in
                try db.execute(
                    sql: "UPDATE summary_bodies SET document = ? WHERE meetingId = ?",
                    arguments: [databaseJSON, meetingID]
                )
            }
        }

        func insertPausedSessionContent() throws -> (segmentID: UUID, screenshotID: UUID) {
            let sessionID = UUID.v7()
            let segmentID = UUID.v7()
            let screenshotID = UUID.v7()
            let base = Date(timeIntervalSince1970: 1_800_000_000)
            let startedAt = base.addingTimeInterval(100)
            try manager.dbQueue.write { db in
                try RecordingSessionRecord(
                    id: sessionID,
                    meetingId: firstMeetingID,
                    startedAt: startedAt,
                    endedAt: startedAt.addingTimeInterval(10),
                    duration: 10,
                    offsetSeconds: 30,
                    createdAt: startedAt,
                    updatedAt: startedAt
                ).insert(db)
                try TranscriptContent(
                    id: segmentID,
                    meetingId: firstMeetingID,
                    sessionId: sessionID,
                    startTime: startedAt.addingTimeInterval(5),
                    endTime: startedAt.addingTimeInterval(6),
                    text: "After pause",
                    translatedText: nil,
                    isConfirmed: true,
                    audioSource: "mic"
                ).insert(db)
                try MeetingScreenshotRecord(
                    id: screenshotID,
                    meetingId: firstMeetingID,
                    sessionId: sessionID,
                    capturedAt: startedAt.addingTimeInterval(6),
                    imageData: imageData,
                    mimeType: "image/png"
                ).insertLegacyForTesting(db)
            }
            return (segmentID, screenshotID)
        }

        func corruptPrimaryProjectAssociation() throws {
            try manager.dbQueue.write { db in
                try db.execute(sql: "DROP TRIGGER IF EXISTS meetings_validate_project_workspace_update")
                try db.execute(
                    sql: "UPDATE meetings SET projectId = ? WHERE id = ?",
                    arguments: [otherWorkspaceProjectID, firstMeetingID]
                )
            }
        }

        func corruptPrimarySessionAssociation() throws {
            try manager.dbQueue.write { db in
                try db.execute(
                    sql: "UPDATE transcript_segments SET sessionId = ? WHERE id = ?",
                    arguments: [otherWorkspaceSessionID, firstSegmentID]
                )
            }
        }

        func corruptPrimaryScreenshotSessionAssociation() throws {
            try manager.dbQueue.write { db in
                try db.execute(
                    sql: "UPDATE meeting_attachments SET sessionId = ? WHERE id = ?",
                    arguments: [otherWorkspaceSessionID, firstScreenshotID]
                )
            }
        }
    }

    private extension MeetingAccessStore {
        func listScreenshots(
            meetingID: UUID,
            from: Double? = nil,
            to: Double? = nil,
            limit: Int = 20,
            cursor: String? = nil
        ) throws -> ScreenshotTextQueryPage {
            try queryScreenshots(ScreenshotTextQuery(
                meetingID: meetingID, fromElapsedSeconds: from, toElapsedSeconds: to, limit: limit, cursor: cursor
            ))
        }
    }
#endif
