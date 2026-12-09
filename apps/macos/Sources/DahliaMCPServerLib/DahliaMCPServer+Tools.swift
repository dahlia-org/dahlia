import DahliaDomain
import DahliaFoundation
import Foundation

extension DahliaMCPServer {
    // Keep tool names and their argument contracts together in this transport dispatch.
    // swiftlint:disable:next function_body_length
    func executeScopedTool(named name: String, arguments: [String: MCPValue]) throws -> [String: MCPValue] {
        switch name {
        case "query_meetings":
            try validate(arguments, allowedKeys: [
                "query", "project", "project_id", "ical_uid", "attendee", "created_from", "created_before",
                "simple", "limit", "cursor",
            ])
            return try toolResult(queryMeetings(arguments))
        case "query_screenshots":
            try validate(arguments, allowedKeys: [
                "query", "project_id", "meeting_id", "from_elapsed_seconds", "to_elapsed_seconds",
                "created_from", "created_before", "limit", "cursor",
            ])
            return try toolResult(queryScreenshots(arguments))
        case "get_meeting_transcript":
            try validate(arguments, allowedKeys: [
                "meeting_id", "from_elapsed_seconds", "to_elapsed_seconds", "limit", "cursor", "after", "wait",
            ])
            return try toolResult(getMeetingTranscript(arguments))
        case "get_screenshots":
            try validate(arguments, allowedKeys: ["screenshot_ids", "include_images"])
            let result = try store.screenshots(
                ids: screenshotIDs(arguments),
                includeImages: boolean(arguments, key: "include_images") ?? true
            )
            return try screenshotsToolResult(list: result.list, images: result.images)
        case "query_projects":
            try validate(arguments, allowedKeys: ["query", "project_id", "type"])
            let rawType = try string(arguments, key: "type")
            let type = try rawType.map { value in
                guard let type = ProjectWorkspaceType(rawValue: value) else {
                    throw ParameterError("type must be customer, internal, personal, or undefined")
                }
                return type
            }
            return try toolResult(store.queryProjects(ProjectQuery(
                query: string(arguments, key: "query"),
                projectID: optionalUUID(arguments, key: "project_id"),
                type: type
            )))
        case "get_project":
            try validate(arguments, allowedKeys: ["project_id"])
            let projectID = try requiredUUID(arguments, key: "project_id")
            let result = try store.queryProjects(ProjectQuery(projectID: projectID))
            guard !result.projects.isEmpty else { throw MeetingAccessError.projectNotFound }
            return try toolResult(result)
        case "create_project":
            try validate(arguments, allowedKeys: ["name", "parent_project_id", "project_type", "description"])
            let name = try requiredString(arguments, key: "name")
            let parentID = try optionalUUID(arguments, key: "parent_project_id")
            let projectType = try optionalProjectType(arguments, key: "project_type")
            let description = try string(arguments, key: "description") ?? ""
            return try toolResult(store.createProject(
                name: name,
                parentProjectID: parentID,
                projectType: projectType,
                description: description
            ))
        case "update_project":
            try validate(arguments, allowedKeys: [
                "project_id", "revision", "name", "parent_project_id", "description", "project_type",
            ])
            let projectID = try requiredUUID(arguments, key: "project_id")
            guard let revision = try integer(arguments, key: "revision"), revision >= 1 else {
                throw ParameterError("revision must be a positive integer")
            }
            let parent: ProjectParentUpdate = if !arguments.keys.contains("parent_project_id") {
                .unchanged
            } else if arguments["parent_project_id"] == .null {
                .workspaceRoot
            } else {
                try .project(requiredUUID(arguments, key: "parent_project_id"))
            }
            let mutableKeys: Set = ["name", "parent_project_id", "description", "project_type"]
            guard !mutableKeys.isDisjoint(with: arguments.keys) else {
                throw ParameterError("At least one update property is required")
            }
            return try toolResult(store.updateProject(
                id: projectID,
                update: ProjectUpdate(
                    name: optionalNonNullString(arguments, key: "name"),
                    parent: parent,
                    description: optionalNonNullString(arguments, key: "description"),
                    projectType: optionalProjectType(arguments, key: "project_type"),
                    expectedRevision: revision
                )
            ))
        case "set_meeting_project_assignment":
            try validate(arguments, allowedKeys: ["meeting_id", "expected_project_id", "project_id"])
            return try toolResult(store.setMeetingProjectMemberships(
                [.init(
                    meetingID: requiredUUID(arguments, key: "meeting_id"),
                    expectedProjectID: nullableUUID(arguments, key: "expected_project_id")
                )],
                projectID: requiredUUID(arguments, key: "project_id")
            ))
        case "remove_meeting_project_assignment":
            try validate(arguments, allowedKeys: ["meeting_id", "expected_project_id"])
            return try toolResult(store.setMeetingProjectMemberships(
                [.init(
                    meetingID: requiredUUID(arguments, key: "meeting_id"),
                    expectedProjectID: nullableUUID(arguments, key: "expected_project_id")
                )],
                projectID: nil
            ))
        case "update_meeting_summary":
            try validate(arguments, allowedKeys: ["meeting_id", "expected_summary_version", "structured_summary"])
            return try toolResult(store.updateMeetingSummary(
                meetingID: requiredUUID(arguments, key: "meeting_id"),
                expectedDocumentVersion: requiredString(arguments, key: "expected_summary_version"),
                document: requiredSummaryDocument(arguments, key: "structured_summary")
            ))
        case "get_meeting_canvas":
            try validate(arguments, allowedKeys: ["meeting_id"])
            return try canvasResult(store.meetingCanvas(meetingID: requiredUUID(arguments, key: "meeting_id")), includesCanvas: true)
        case "get_meeting_canvas_image":
            try validate(arguments, allowedKeys: ["meeting_id", "block_id", "format"])
            let formatName = try string(arguments, key: "format") ?? CanvasImageRenderer.Format.webp.rawValue
            guard let format = CanvasImageRenderer.Format(rawValue: formatName) else {
                throw ParameterError("format must be one of \(CanvasImageRenderer.Format.allCases.map(\.rawValue))")
            }
            let state = try store.meetingCanvas(meetingID: requiredUUID(arguments, key: "meeting_id"))
            guard state.revision > 0 else { return toolError(code: "not_found", message: "This meeting has no Canvas yet.") }
            let blockID = try string(arguments, key: "block_id")
            let image = try CanvasImageRenderer.renderBlocking(state.canvas, blockID: blockID, format: format, pageURL: canvasPageURL)
            var object: [String: MCPValue] = [
                "meeting_id": MCPValue(state.meetingID.uuidString.lowercased()), "revision": MCPValue(state.revision),
                "width": MCPValue(image.width), "height": MCPValue(image.height), "scale": MCPValue(image.scale),
                "mime_type": MCPValue(image.mimeType),
            ]
            if let blockID { object["block_id"] = MCPValue(blockID) }
            let data = try MCPValue.object(object).data()
            return [
                "content": [
                    ["type": "text", "text": MCPValue(String(decoding: data, as: UTF8.self))],
                    ["type": "image", "data": MCPValue(image.data.base64EncodedString()), "mimeType": MCPValue(image.mimeType)],
                ],
                "structuredContent": MCPValue(object),
                "isError": false,
            ]
        case "update_meeting_canvas":
            try validate(arguments, allowedKeys: ["meeting_id", "operations"])
            let meetingID = try requiredUUID(arguments, key: "meeting_id")
            guard let operations = arguments["operations"]?.arrayValue,
                  (1 ... MeetingCanvas.maximumOperations).contains(operations.count) else {
                throw ParameterError("operations must be an array of 1 to \(MeetingCanvas.maximumOperations) operations")
            }
            // Bounded before the write transaction, so a large update never holds the database the recording also writes.
            let data = try MCPValue.array(operations).data()
            guard data.count <= MeetingCanvas.maximumBytes else {
                throw ParameterError("operations must be at most \(MeetingCanvas.maximumBytes) bytes; split the update")
            }
            return try canvasResult(
                store.updateMeetingCanvas(meetingID: meetingID, operations: JSONDecoder().decode([DahliaFoundation.JSONValue].self, from: data)),
                includesCanvas: false
            )
        case "list_slides", "get_slides", "get_slides_image", "update_slides":
            return try executeSlidesTool(named: name, arguments: arguments)
        default:
            throw ParameterError("Unknown tool: \(name)")
        }
    }

    /// Built by hand: the snake_case encoder would rename the Canvas's own keys.
    func canvasResult(_ state: MeetingCanvasState, includesCanvas: Bool) throws -> [String: MCPValue] {
        var object: [String: MCPValue] = [
            "meeting_id": MCPValue(state.meetingID.uuidString.lowercased()),
            "revision": MCPValue(state.revision),
            "block_ids": MCPValue(state.canvas.blockIDs),
            "canvas_url": MCPValue(MeetingCanvasLink.url(meetingID: state.meetingID).absoluteString),
        ]
        if includesCanvas { object["canvas"] = try JSONDecoder().decode(MCPValue.self, from: state.canvas.data()) }
        let data = try MCPValue.object(object).data()
        return [
            "content": [["type": "text", "text": MCPValue(String(decoding: data, as: UTF8.self))]],
            "structuredContent": MCPValue(object),
            "isError": false,
        ]
    }

    func queryMeetings(_ arguments: [String: MCPValue]) throws -> MeetingQueryPage {
        let limit = try integer(arguments, key: "limit") ?? 25
        return try store.queryMeetings(MeetingQuery(
            query: string(arguments, key: "query"),
            simple: boolean(arguments, key: "simple") ?? false,
            project: string(arguments, key: "project"),
            projectID: optionalUUID(arguments, key: "project_id"),
            icalUID: nonblankString(arguments, key: "ical_uid"),
            attendee: string(arguments, key: "attendee"),
            createdFrom: date(arguments, key: "created_from"),
            createdBefore: date(arguments, key: "created_before"),
            limit: limit,
            cursor: string(arguments, key: "cursor")
        ))
    }

    func queryScreenshots(_ arguments: [String: MCPValue]) throws -> ScreenshotTextQueryPage {
        let meetingID = try optionalUUID(arguments, key: "meeting_id")
        let from = try nonnegativeDouble(arguments, key: "from_elapsed_seconds")
        let to = try nonnegativeDouble(arguments, key: "to_elapsed_seconds")
        guard meetingID != nil || (from == nil && to == nil) else {
            throw ParameterError("from_elapsed_seconds and to_elapsed_seconds require meeting_id")
        }
        return try store.queryScreenshots(ScreenshotTextQuery(
            query: string(arguments, key: "query"),
            projectID: optionalUUID(arguments, key: "project_id"),
            meetingID: meetingID,
            fromElapsedSeconds: from,
            toElapsedSeconds: to,
            createdFrom: date(arguments, key: "created_from"),
            createdBefore: date(arguments, key: "created_before"),
            limit: integer(arguments, key: "limit") ?? 20,
            cursor: string(arguments, key: "cursor")
        ))
    }

    func getMeetingTranscript(_ arguments: [String: MCPValue]) throws -> TranscriptPage {
        let meetingID = try requiredUUID(arguments, key: "meeting_id")
        let from = try nonnegativeDouble(arguments, key: "from_elapsed_seconds")
        let to = try nonnegativeDouble(arguments, key: "to_elapsed_seconds")
        try validateTimeRange(from: from, to: to)
        let after = try string(arguments, key: "after")
        let cursor = try string(arguments, key: "cursor")
        guard after == nil || cursor == nil else { throw ParameterError("after and cursor cannot be combined") }
        let limit = try integer(arguments, key: "limit") ?? 200
        let wait = try boolean(arguments, key: "wait") ?? false
        let deadline = ContinuousClock.now.advanced(by: wait ? transcriptWaitTimeout : .zero)
        var recordAccess = true
        while true {
            let page = try store.transcript(
                meetingID: meetingID,
                fromElapsedSeconds: from,
                toElapsedSeconds: to,
                limit: limit,
                cursor: cursor,
                after: after,
                recordAccess: recordAccess
            )
            // Polls in this request must not repeat the broker's access-time write.
            recordAccess = false
            if !page.segments.isEmpty || ContinuousClock.now >= deadline { return page }
            // The stdio worker owns this bounded wait; no database transaction or UI executor is held.
            Thread.sleep(forTimeInterval: 0.25)
        }
    }

}
