import DahliaDomain
import DahliaFoundation
import Foundation

extension DahliaMCPServer {
    struct MeetingBatch: Encodable {
        struct Failure: Encodable {
            let index: Int
            let id: String
            let code: String
        }

        let meetings: [MeetingDetail]
        let errors: [Failure]
    }

    private func workspaces() throws -> [AccessibleWorkspace] {
        try store.accessibleWorkspaces(scope: workspaceScope)
    }

    /// The meeting's Workspace when the configured scope can read it; nil when the meeting is unknown or out of scope.
    func accessibleWorkspace(ofMeeting meetingID: UUID) throws -> UUID? {
        let id = try store.workspaceID(of: .meeting, id: meetingID)
        guard let id, try workspaces().contains(where: { $0.id == id }) else { return nil }
        return id
    }

    func executeTool(named name: String, arguments: [String: MCPValue]) throws -> [String: MCPValue] {
        guard isAppInternal || !Self.slidesToolNames.contains(name) else { throw ParameterError("Unknown tool: \(name)") }
        if name == "list_workspaces" {
            try validate(arguments, allowedKeys: [])
            return try toolResult(["workspaces": workspaces()])
        }
        if name == "get_meetings" { return try toolResult(getMeetings(arguments)) }
        let definitions = Self.readOnlyToolDefinitions
        guard let definition = definitions.first(where: { $0["name"]?.stringValue == name }) else {
            return try workspaceWrite(name: name, arguments: arguments)
        }
        let schema = definition["inputSchema"]?.objectValue
        let keys = (schema?["properties"]?.objectValue)?.keys.map(\.self) ?? []
        try validate(arguments, allowedKeys: Set(keys + ["workspace_id"]))
        if name == "get_screenshots" { _ = try boolean(arguments, key: "include_images") }
        var scopedArguments = arguments
        let requestedWorkspace = try optionalUUID(arguments, key: "workspace_id")
        scopedArguments.removeValue(forKey: "workspace_id")
        if let workspaceScope, let requestedWorkspace, workspaceScope != requestedWorkspace { throw MeetingAccessError.workspaceNotFound }
        if let id = requestedWorkspace ?? workspaceScope {
            guard try workspaces().contains(where: { $0.id == id }) else { throw MeetingAccessError.workspaceNotFound }
            return try scopedRead(name: name, arguments: scopedArguments, workspaceID: id)
        }
        if name == "get_screenshots" {
            return try readScreenshotsWithoutScope(arguments, scopedArguments: scopedArguments)
        }
        if let id = try entityWorkspace(name: name, arguments: arguments) {
            return try scopedRead(name: name, arguments: scopedArguments, workspaceID: id)
        }
        if name.hasPrefix("get_") { throw ParameterError("workspace_id is required for this tool") }
        guard arguments["cursor"] == nil else {
            throw ParameterError("Continue each workspace's page with workspace_id and its cursor")
        }
        return try readAcrossWorkspaces(name: name, scopedArguments: scopedArguments)
    }

    /// The workspace of the first requested ID that exists in an accessible workspace; IDs elsewhere become not_found.
    private func screenshotWorkspaceID(_ ids: [UUID?]) throws -> UUID? {
        let requested = ids.compactMap(\.self)
        guard !requested.isEmpty else { return nil }
        let owners = try store.screenshotWorkspaceOwners(requested)
        let accessible = try Set(workspaces().map(\.id))
        return requested.lazy.compactMap { owners[$0] }.first(where: accessible.contains)
    }

    /// Each ID resolves to its own Workspace, so one call may span Workspaces. `workspace_id` or the configured scope
    /// narrows the call; IDs outside it are reported as not_found.
    private func getMeetings(_ arguments: [String: MCPValue]) throws -> MeetingBatch {
        try validate(arguments, allowedKeys: ["meeting_ids", "summary_format", "workspace_id"])
        let requestedWorkspace = try optionalUUID(arguments, key: "workspace_id")
        if let workspaceScope, let requestedWorkspace, workspaceScope != requestedWorkspace { throw MeetingAccessError.workspaceNotFound }
        let structured = switch try string(arguments, key: "summary_format") ?? "markdown" {
        case "markdown": false
        case "structured": true
        default: throw ParameterError("summary_format must be markdown or structured")
        }
        let rawIDs = try validatedMeetingIDs(arguments)
        var visible = try Set(workspaces().map(\.id))
        if let requestedWorkspace {
            guard visible.contains(requestedWorkspace) else { throw MeetingAccessError.workspaceNotFound }
            visible = [requestedWorkspace]
        }

        var meetings: [MeetingDetail] = []
        var errors: [MeetingBatch.Failure] = []
        for (index, rawID) in rawIDs.enumerated() {
            let code: String
            // meeting_ids stay as sent through PublicMCPIDs so one invalid ID is reported here instead of failing the call.
            if let meetingID = try? TypeID.decode(rawID, as: .meeting) {
                do {
                    let workspaceID = try store.workspaceID(of: .meeting, id: meetingID)
                    guard let workspaceID, visible.contains(workspaceID) else { throw MeetingAccessError.meetingNotFound }
                    var detail = try store.scoped(to: workspaceID).meeting(id: meetingID)
                    if structured {
                        detail.summary = nil
                    } else {
                        detail.structuredSummary = nil
                        detail.summaryVersion = nil
                    }
                    meetings.append(detail)
                    continue
                } catch MeetingAccessError.invalidSummaryDocument {
                    code = "unreadable"
                } catch let error as MeetingAccessError where error.reasonCode == "not_found" {
                    code = "not_found"
                } catch where PersistenceFailure.classify(error) != nil {
                    throw error
                } catch {
                    code = "unavailable"
                }
            } else {
                code = "invalid_id"
            }
            errors.append(.init(index: index, id: rawID, code: code))
        }
        return MeetingBatch(meetings: meetings, errors: errors)
    }

    private func workspaceWrite(name: String, arguments: [String: MCPValue]) throws -> [String: MCPValue] {
        guard let definition = Self.writeToolDefinitions.first(where: { $0["name"]?.stringValue == name }) else {
            throw ParameterError("Unknown or disabled write tool")
        }
        guard store.allowsWrites else { throw MeetingAccessError.writeAccessRequired }
        let schema = definition["inputSchema"]?.objectValue
        let keys = (schema?["properties"]?.objectValue)?.keys.map(\.self) ?? []
        try validate(arguments, allowedKeys: Set(keys + ["workspace_id"]))
        var target = try optionalUUID(arguments, key: "workspace_id") ?? workspaceScope
        if let workspaceScope, target != workspaceScope { throw MeetingAccessError.workspaceNotFound }
        let references: [String: WorkspaceEntity] = [
            "meeting_id": .meeting, "project_id": .project, "parent_project_id": .project, "artifact_id": .artifact,
        ]
        for (key, table) in references where arguments[key] != nil && !(arguments[key] == .null) {
            let id = try requiredUUID(arguments, key: key)
            guard let workspaceID = try store.workspaceID(of: table, id: id) else { throw MeetingAccessError.workspaceNotFound }
            if let target, target != workspaceID { throw MeetingAccessError.workspaceNotFound }
            target = workspaceID
        }
        guard let target, try workspaces().contains(where: { $0.id == target }) else {
            throw ParameterError("workspace_id or an unambiguous parent ID is required")
        }
        var scopedArguments = arguments
        scopedArguments.removeValue(forKey: "workspace_id")
        return try scopedRead(name: name, arguments: scopedArguments, workspaceID: target)
    }

    private func scopedRead(name: String, arguments: [String: MCPValue], workspaceID: UUID) throws -> [String: MCPValue] {
        let server = DahliaMCPServer(store: store.scoped(to: workspaceID), isAppInternal: isAppInternal)
        server.transcriptWaitTimeout = transcriptWaitTimeout
        server.canvasPageURL = canvasPageURL
        server.slidesPageURL = slidesPageURL
        return try server.executeScopedTool(named: name, arguments: arguments)
    }

    var workspaceToolDefinitions: [[String: MCPValue]] {
        let reads = (Self.readOnlyToolDefinitions + (store.allowsWrites ? Self.writeToolDefinitions : [])).filter { definition in
            isAppInternal || !Self.slidesToolNames.contains(definition["name"]?.stringValue ?? "")
        }.map { definition in
            var definition = definition
            var schema = definition["inputSchema"]?.objectValue ?? [:]
            var properties = schema["properties"]?.objectValue ?? [:]
            var workspaceSchema = Self.idSchema(.workspace).objectValue ?? [:]
            workspaceSchema["description"] = "Workspace scope. Required for new records unless a parent ID identifies the Workspace. Cannot widen the configured scope."
            properties["workspace_id"] = .object(workspaceSchema)
            schema["properties"] = .object(properties)
            definition["inputSchema"] = .object(schema)
            if workspaceScope == nil, (definition["annotations"]?.objectValue)?["readOnlyHint"]?.boolValue == true,
               (definition["name"]?.stringValue)?.hasPrefix("get_") != true {
                // Cross-Workspace query results wrap each original result, including its own cursors and errors.
                definition.removeValue(forKey: "outputSchema")
            }
            return definition
        }
        return [[
            "name": "list_workspaces",
            "description": "List local workspaces added to this Mac within the configured scope.",
            "inputSchema": ["type": "object", "properties": [:], "additionalProperties": false],
            "annotations": ["readOnlyHint": true],
        ]] + reads
    }

    private func readAcrossWorkspaces(name: String, scopedArguments: [String: MCPValue]) throws -> [String: MCPValue] {
        var groups: [[String: MCPValue]] = []
        for workspace in try workspaces() {
            do {
                let result = try scopedRead(name: name, arguments: scopedArguments, workspaceID: workspace.id)
                groups.append([
                    "workspace_id": MCPValue(workspace.id.uuidString.lowercased()),
                    "workspace_name": MCPValue(workspace.name),
                    "result": result["structuredContent"] ?? .object(result),
                    "is_error": result["isError"] ?? false,
                ])
            } catch let error as ParameterError {
                throw error
            } catch {
                let code = (error as? MeetingAccessError)?.reasonCode ?? (error as? TextContentError)?
                    .rawValue ?? "unavailable"
                groups.append([
                    "workspace_id": MCPValue(workspace.id.uuidString.lowercased()),
                    "workspace_name": MCPValue(workspace.name),
                    "error": MCPValue(code),
                    "is_error": true,
                ])
            }
        }
        let object: [String: MCPValue] = ["workspaces": MCPValue(groups)]
        return try [
            "content": [["type": "text", "text": MCPValue(String(decoding: MCPValue.object(object).data(), as: UTF8.self))]],
            "structuredContent": MCPValue(object),
            "isError": false,
        ]
    }

    private func validatedMeetingIDs(_ arguments: [String: MCPValue]) throws -> [String] {
        guard let ids = arguments["meeting_ids"]?.arrayValue, (1 ... Self.maximumMeetingCount).contains(ids.count),
              case let rawIDs = ids.compactMap(\.stringValue), rawIDs.count == ids.count else {
            throw ParameterError("meeting_ids must be an array of 1 to \(Self.maximumMeetingCount) meeting TypeID strings")
        }
        guard Set(rawIDs).count == rawIDs.count else { throw ParameterError("meeting_ids must not contain duplicates") }
        return rawIDs
    }

    private func entityWorkspace(name: String, arguments: [String: MCPValue]) throws -> UUID? {
        let mapping: [String: (String, WorkspaceEntity)] = [
            "get_meeting_transcript": ("meeting_id", .meeting),
            "get_meeting_canvas": ("meeting_id", .meeting),
            "get_meeting_canvas_image": ("meeting_id", .meeting),
            "get_slides": ("artifact_id", .artifact),
            "get_slides_image": ("artifact_id", .artifact),
            "list_slides": ("meeting_id", .meeting),
            "get_project": ("project_id", .project),
            // A meeting filter names one workspace, so other workspaces would only report not_found.
            "query_screenshots": ("meeting_id", .meeting),
        ]
        if let (key, table) = mapping[name], name.hasPrefix("get_") || arguments[key] != nil {
            let entityID = try requiredUUID(arguments, key: key)
            let id = try store.workspaceID(of: table, id: entityID)
            guard let id, try workspaces().contains(where: { $0.id == id }) else { throw MeetingAccessError.workspaceNotFound }
            return id
        }
        return nil
    }

    private func readScreenshotsWithoutScope(_ arguments: [String: MCPValue], scopedArguments: [String: MCPValue]) throws -> [String: MCPValue] {
        let ids = try screenshotIDs(arguments)
        guard let id = try screenshotWorkspaceID(ids) else {
            return try screenshotsToolResult(
                list: ScreenshotList(workspace: nil, screenshots: [], errors: ids.enumerated().map { index, id in
                    ScreenshotIDError(index: index, screenshotID: id, error: id == nil ? .invalidID : .notFound)
                }),
                images: []
            )
        }
        return try scopedRead(name: "get_screenshots", arguments: scopedArguments, workspaceID: id)
    }

}
