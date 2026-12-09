import DahliaStorage
import Foundation
import GRDB
@testable import Dahlia
@testable import DahliaDomain
@testable import DahliaFoundation
@testable import DahliaMCPServerLib
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    struct MCPCommandLineOptionsTests {
        @Test
        func acceptsAccountWorkspaceAndDefaultScopes() throws {
            let id = UUID.v7()
            let defaults = try MCPCommandLineOptions(arguments: [])
            #expect(defaults.accountScope == nil)
            #expect(defaults.workspaceID == nil)
            #expect(!defaults.allowsWrites)
            #expect(!defaults.isAppInternal)
            #expect(try MCPCommandLineOptions(arguments: ["--app-internal"]).isAppInternal)
            let local = try MCPCommandLineOptions(arguments: ["--account", "local", "--write"])
            #expect(local.accountScope == .local)
            #expect(local.allowsWrites)
            #expect(throws: MCPAccountScope.Failure.invalidArgument) {
                try MCPCommandLineOptions(arguments: ["--account", id.uuidString])
            }
            for flag in ["--workspace", "--workspace-id"] {
                let workspace = try MCPCommandLineOptions(arguments: [flag, TypeID.encode(id, as: .workspace)])
                #expect(workspace.workspaceID == id)
            }
            let chat = try MCPCommandLineOptions(arguments: ["--telemetry-origin", "codexChat"])
            #expect(chat.telemetryOrigin == .codexChat)
        }

        @Test(arguments: [
            ["--account"], ["--account", ""], ["--account", "invalid"],
            ["--account", "local", "--account", "local"],
            ["--workspace"], ["--write", "--write"], ["--app-internal", "--app-internal"], ["--unknown"],
        ])
        func rejectsMalformedOrRepeatedOptions(arguments: [String]) {
            #expect(throws: (any Error).self) { try MCPCommandLineOptions(arguments: arguments) }
        }

        @Test
        func rejectsMixedScopesInEitherOrderIncludingAlias() {
            let id = TypeID.encode(.v7(), as: .workspace)
            for flag in ["--workspace", "--workspace-id"] {
                for arguments in [["--account", "local", flag, id], [flag, id, "--account", "local"]] {
                    #expect(throws: MCPAccountScope.Failure.conflictingScopes) {
                        try MCPCommandLineOptions(arguments: arguments)
                    }
                }
            }
        }
    }

    @MainActor
    struct MCPAccountScopeTests {
        @Test
        func allWorkspacesAreLocalAndHistoricalAccountColumnsDoNotRestrictAccess() throws {
            let fixture = try Fixture()
            let serverID = UUID.v7()
            let databricksID = UUID.v7()
            let localWorkspaceID = UUID.v7()
            try fixture.manager.dbQueue.write { db in
                try insertAccount(serverID, kind: "dahlia", in: db)
                try insertAccount(databricksID, kind: "databricks", in: db)
                try db.execute(
                    sql: "UPDATE workspaces SET accountConnectionId = ?, organizationId = ? WHERE id = ?",
                    arguments: [serverID, UUID.v7(), fixture.otherWorkspaceID]
                )
                try WorkspaceRecord(id: localWorkspaceID, name: "Local", createdAt: .now, lastOpenedAt: .now).insert(db)
                // A released database can still link a workspace to a Databricks connection until the app clears it.
                try db.execute(sql: "UPDATE workspaces SET databricksConnectionId = ? WHERE id = ?", arguments: [databricksID, localWorkspaceID])
            }
            let expectedIDs = [fixture.primaryWorkspaceID, fixture.otherWorkspaceID, localWorkspaceID]
            for scope in [MCPAccountScope?.none, .local] {
                let server = try DahliaMCPServer(databaseURL: fixture.databaseURL, accountScope: scope)
                let workspaces = try listedWorkspaces(server)
                #expect(Set(workspaces.compactMap { ($0["id"] as? String)?.lowercased() }) == Set(expectedIDs.map { $0.uuidString.lowercased() }))
                #expect(workspaces.allSatisfy { $0["account_type"] as? String == "local" && $0["account_id"] as? String == "local" })
                let grouped = try body(server.executeTestTool(named: "query_meetings", arguments: [:]))
                let groups = try #require(grouped["workspaces"] as? [[String: Any]])
                #expect(Set(groups.compactMap { $0["workspace_id"] as? String }) == Set(expectedIDs.map { $0.uuidString.lowercased() }))
            }
            let unscoped = try DahliaMCPServer(databaseURL: fixture.databaseURL)
            _ = unscoped.handleLine(#"{"jsonrpc":"2.0","id":1,"method":"initialize"}"#)
            _ = unscoped.handleLine(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
            let line = try #require(unscoped.handleLine(#"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"list_workspaces"}}"#))
            let response = try #require(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
            let result = try body(#require(response["result"] as? [String: Any]))
            let workspaces = try #require(result["workspaces"] as? [[String: Any]])
            #expect(Set(workspaces.compactMap { $0["account_id"] as? String }) == ["local"])
            #expect(workspaces.allSatisfy { ($0["id"] as? String)?.hasPrefix("ws_") == true })
        }

        @Test
        func rejectsReadsAndWritesOutsideWorkspaceAndPreservesReadOnlyDefault() throws {
            let fixture = try Fixture()
            let accountID = UUID.v7()
            try fixture.manager.dbQueue.write { db in
                try insertAccount(accountID, kind: "dahlia", in: db)
                try db.execute(
                    sql: "UPDATE workspaces SET accountConnectionId = ?, organizationId = ? WHERE id = ?",
                    arguments: [accountID, UUID.v7(), fixture.primaryWorkspaceID]
                )
            }
            let server = try DahliaMCPServer(databaseURL: fixture.databaseURL, workspaceID: fixture.primaryWorkspaceID, allowsWrites: true)
            let outside = TypeID.encode(fixture.otherWorkspaceMeetingID, as: .meeting)
            let detail = try server.executeTestTool(
                named: "get_meetings",
                arguments: ["meeting_ids": [TypeID.encode(fixture.firstMeetingID, as: .meeting), outside]]
            )
            let batch = try #require(detail["structuredContent"] as? [String: Any])
            #expect((batch["meetings"] as? [Any])?.count == 1)
            let errors = try #require(batch["errors"] as? [[String: Any]])
            #expect(errors.count == 1 && errors.first?["id"] as? String == outside && errors.first?["code"] as? String == "not_found")
            for tool in ["get_meeting_transcript", "query_screenshots"] {
                #expect(throws: MeetingAccessError.meetingNotFound) {
                    try server.executeTestTool(named: tool, arguments: ["meeting_id": fixture.otherWorkspaceMeetingID.uuidString])
                }
            }
            // A screenshot outside the account is reported as not found, like a missing one, without failing the call.
            let screenshots = try server.executeTestTool(
                named: "get_screenshots",
                arguments: ["screenshot_ids": [fixture.otherWorkspaceScreenshotID.uuidString, fixture.firstScreenshotID.uuidString]]
            )
            let screenshotList = try #require(screenshots["structuredContent"] as? [String: Any])
            #expect((screenshotList["screenshots"] as? [[String: Any]])?.compactMap { $0["id"] as? String } == [
                fixture.firstScreenshotID.uuidString,
            ])
            #expect((screenshotList["errors"] as? [[String: Any]])?.first?["error"] as? String == "not_found")
            #expect(throws: MeetingAccessError.projectNotFound) {
                try server.executeTestTool(named: "get_project", arguments: ["project_id": fixture.otherWorkspaceProjectID.uuidString])
            }
            for tool in ["query_meetings", "query_projects", "query_screenshots"] {
                #expect(throws: MeetingAccessError.workspaceNotFound) {
                    try server.executeTestTool(named: tool, arguments: ["workspace_id": fixture.otherWorkspaceID.uuidString])
                }
            }
            for arguments: [String: Any] in [
                ["workspace_id": fixture.otherWorkspaceID.uuidString, "name": "Forbidden"],
                ["parent_project_id": fixture.otherWorkspaceProjectID.uuidString, "name": "Forbidden"],
            ] {
                #expect(throws: (any Error).self) { try server.executeTestTool(named: "create_project", arguments: arguments) }
            }
            #expect(throws: (any Error).self) {
                try server.executeTestTool(named: "update_meeting_summary", arguments: ["meeting_id": fixture.otherWorkspaceMeetingID.uuidString])
            }
            let arguments = ["workspace_id": fixture.primaryWorkspaceID.uuidString, "name": "Allowed"]
            let readOnly = try DahliaMCPServer(databaseURL: fixture.databaseURL, workspaceID: fixture.primaryWorkspaceID)
            #expect(throws: MeetingAccessError.writeAccessRequired) { try readOnly.executeTestTool(named: "create_project", arguments: arguments) }
            let created = try server.executeTestTool(named: "create_project", arguments: arguments)
            #expect(created["isError"] as? Bool == false)
        }

        @Test
        func providerAccountsDoNotOwnWorkspacesAndDeletedWorkspacesCannotBeAccessed() throws {
            let fixture = try Fixture()
            let accountID = UUID.v7()
            #expect(throws: MCPAccountScope.Failure.conflictingScopes) {
                try DahliaMCPServer(databaseURL: fixture.databaseURL, workspaceID: fixture.primaryWorkspaceID, accountScope: .local)
            }
            try fixture.manager.dbQueue.write { db in try insertAccount(accountID, kind: "databricks", in: db) }
            let server = try DahliaMCPServer(databaseURL: fixture.databaseURL, accountScope: .local, allowsWrites: true)
            let initialIDs = try listedWorkspaces(server).compactMap { $0["id"] as? String }
            let scopedStore = server.store.scoped(to: fixture.primaryWorkspaceID)
            try fixture.manager.dbQueue.write { db in try db.execute(sql: "DELETE FROM provider_accounts WHERE id = ?", arguments: [accountID]) }
            #expect(try listedWorkspaces(server).compactMap { $0["id"] as? String } == initialIDs)
            #expect(try scopedStore.queryProjects().projects.count == 1)
            try fixture.manager.dbQueue.write { db in
                try db.execute(
                    sql: "DELETE FROM workspaces WHERE id = ?",
                    arguments: [fixture.primaryWorkspaceID]
                )
            }
            #expect(try listedWorkspaces(server).count == initialIDs.count - 1)
            #expect(throws: MeetingAccessError.workspaceNotFound) { try scopedStore.meeting(id: fixture.firstMeetingID) }
            #expect(throws: MeetingAccessError.workspaceNotFound) { try scopedStore.queryProjects() }
            #expect(throws: MeetingAccessError.workspaceNotFound) {
                try scopedStore.createProject(name: "Deleted", parentProjectID: nil, projectType: nil)
            }
        }

        private func insertAccount(_ id: UUID, kind: String, in db: Database) throws {
            try ProviderAccountRecord(
                id: id,
                origin: "https://\(id.uuidString.lowercased()).invalid",
                clientID: "test",
                createdAt: .now,
                kind: kind
            ).insert(db)
        }

        private func body(_ result: [String: Any]) throws -> [String: Any] {
            try #require(result["structuredContent"] as? [String: Any])
        }

        private func listedWorkspaces(_ server: DahliaMCPServer) throws -> [[String: Any]] {
            try #require(body(server.executeTestTool(named: "list_workspaces", arguments: [:]))["workspaces"] as? [[String: Any]])
        }
    }
#endif
