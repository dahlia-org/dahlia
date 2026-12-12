import DahliaDomain
import DahliaFoundation
import Foundation

/// Discovery and dispatch share immutable schemas. Workspace scope and write access belong to the server.
enum MCPToolCatalog {
    static let maximumScreenshotCount = 10
    /// Keeps a Markdown response within Claude Code's default 25,000-token MCP output limit for typical summaries.
    static let maximumMeetingCount = 5

    static let reads: [[String: MCPValue]] = [[
        "name": "list_workspaces",
        "description": "List local workspaces added to this Mac within the configured scope.",
        "inputSchema": ["type": "object", "properties": [:], "additionalProperties": false],
        "annotations": ["readOnlyHint": true],
    ]] + (allMeetingToolDefinitions + [canvasReadToolDefinition, canvasImageToolDefinition]
        + slidesReadToolDefinitions + projectReadToolDefinitions).map(withWorkspace)

    static let writes = (meetingWriteToolDefinitions + [canvasWriteToolDefinition, slidesWriteToolDefinition]
        + projectWriteToolDefinitions).map(withWorkspace)

    private static func withWorkspace(_ tool: [String: MCPValue]) -> [String: MCPValue] {
        var definition = tool
        var schema = definition["inputSchema"]?.objectValue ?? [:]
        var properties = schema["properties"]?.objectValue ?? [:]
        var workspace = idSchema(.workspace).objectValue ?? [:]
        workspace["description"] = "Workspace scope. Required for new records unless a parent ID identifies the Workspace. Cannot widen the configured scope."
        properties["workspace_id"] = .object(workspace)
        schema["properties"] = .object(properties)
        definition["inputSchema"] = .object(schema)
        return definition
    }

    static func idSchema(_ kind: TypeID.Kind, nullable: Bool = false) -> MCPValue {
        ["type": nullable ? ["string", "null"] : ["string"], "pattern": MCPValue("^\(kind.rawValue)_[0-7][0-9a-hjkmnp-tv-z]{25}$")]
    }

    static var annotations: MCPValue {
        [
            "readOnlyHint": true,
            "destructiveHint": false,
            "idempotentHint": true,
            "openWorldHint": false,
        ]
    }

    static func objectSchema(properties: [String: MCPValue], required: [String]) -> MCPValue {
        [
            "type": "object",
            "properties": MCPValue(properties),
            "required": MCPValue(required),
            "additionalProperties": false,
        ]
    }

    static func summaryBlockSchema(
        _ type: String,
        properties: [String: MCPValue],
        required: [String]
    ) -> MCPValue {
        var blockProperties: [String: MCPValue] = [
            "id": ["type": "string", "format": "uuid"],
            "type": ["type": "string", "enum": [MCPValue(type)]],
        ]
        blockProperties.merge(properties) { _, value in value }
        return objectSchema(properties: blockProperties, required: ["id", "type"] + required)
    }

    static var textContentSchema: MCPValue {
        objectSchema(properties: [
            "state": ["type": "string", "enum": ["missing", "loading", "failed", "ready", "stale", "empty", "deleted"]],
            "revision": ["type": "integer"], "latest_revision": ["type": "integer"],
        ], required: ["state"])
    }

    static var meetingQueryOutputSchema: MCPValue {
        objectSchema(
            properties: [
                "workspace": workspaceSchema,
                "meetings": ["type": "array", "items": meetingMetadataSchema],
                "next_cursor": ["type": "string"],
                "search_scope": ["type": "string"],
            ],
            required: ["workspace", "meetings"]
        )
    }

    static var meetingsOutputSchema: MCPValue {
        let meeting = objectSchema(
            properties: [
                "workspace": workspaceSchema,
                "text_content": textContentSchema,
                "meeting": meetingMetadataSchema,
                "attendees": [
                    "type": "array",
                    "description": .string("Invited people on the linked calendar event, as saved when the event was read. Omitted "
                        + "when the meeting has no calendar event; empty when the event has no other people. The calendar "
                        + "owner is not listed."),
                    "items": objectSchema(
                        properties: [
                            "email": ["type": "string"],
                            "display_name": ["type": "string"],
                        ],
                        required: ["email"]
                    ),
                ],
                "summary": ["type": "string", "description": "Readable Markdown. Returned for summary_format markdown."],
                "structured_summary": summaryDocumentSchema,
                "summary_version": ["type": "string", "description": "Returned with structured_summary."],
            ],
            required: ["workspace", "meeting"]
        )
        let error = objectSchema(
            properties: [
                "index": ["type": "integer", "minimum": 0, "description": "Position in meeting_ids."],
                "id": ["type": "string", "description": "The ID exactly as sent."],
                "code": ["type": "string", "enum": ["invalid_id", "not_found", "unavailable", "unreadable"]],
            ],
            required: ["index", "id", "code"]
        )
        return objectSchema(
            properties: [
                "meetings": ["type": "array", "items": meeting],
                "errors": ["type": "array", "items": MCPValue(error)],
            ],
            required: ["meetings", "errors"]
        )
    }

    static var screenshotTextQueryOutputSchema: MCPValue {
        objectSchema(
            properties: [
                "workspace": workspaceSchema,
                "screenshots": [
                    "type": "array",
                    "items": objectSchema(
                        properties: [
                            "id": idSchema(.attachment),
                            "meeting_id": idSchema(.meeting),
                            "meeting_name": ["type": "string"],
                            "captured_at": ["type": "string", "format": "date-time"],
                            "elapsed_seconds": ["type": "number", "minimum": 0],
                            "timestamp": ["type": "string", "pattern": "^[0-9]{2,}:[0-9]{2}:[0-9]{2}$"],
                            "mime_type": MCPScreenshotSchemas.mimeType,
                            "detected_text": [
                                "type": "string",
                                "description": "Excerpt of the detected text around the first match, or its beginning without a query.",
                            ],
                            "caption": ["type": "string"],
                            "file_path": filePathSchema,
                            "crop_rect": MCPScreenshotSchemas.cropRect,
                        ],
                        // detected_text and caption are omitted before the screenshot is analyzed.
                        required: ["id", "meeting_id", "meeting_name", "captured_at", "elapsed_seconds", "timestamp", "mime_type"]
                    ),
                ],
                "next_cursor": ["type": "string"],
                "search_scope": ["type": "string"],
            ],
            required: ["workspace", "screenshots"]
        )
    }

    static var transcriptOutputSchema: MCPValue {
        objectSchema(
            properties: [
                "workspace": workspaceSchema,
                "text_content": textContentSchema,
                "transcript": ["type": "object", "description": "Latest version, status, and provider/model generation metadata."],
                "meeting_id": idSchema(.meeting),
                "segments": ["type": "array", "items": transcriptEntrySchema],
                "next_cursor": ["type": "string"],
                "next_after": ["type": "string"],
            ],
            required: ["workspace", "meeting_id", "segments"]
        )
    }

    static var screenshotsOutputSchema: MCPValue {
        objectSchema(
            properties: [
                "workspace": workspaceSchema,
                "screenshots": ["type": "array", "items": screenshotMetadataSchema],
                "errors": [
                    "type": "array",
                    "description": "IDs that could not be returned. The other IDs are still returned.",
                    "items": objectSchema(
                        properties: [
                            "index": ["type": "integer", "minimum": 0, "description": "Position in screenshot_ids."],
                            "screenshot_id": ["type": "string", "description": "The ID as it was requested."],
                            "error": [
                                "type": "string",
                                "enum": ["invalid_id", "not_found", "unavailable", "unreadable"],
                                "description": "not_found includes IDs outside the resolved workspace.",
                            ],
                        ],
                        required: ["index", "screenshot_id", "error"]
                    ),
                ],
            ],
            required: ["screenshots", "errors"]
        )
    }

    static var meetingWriteToolDefinitions: [[String: MCPValue]] { [
        writeTool(
            "update_meeting_summary",
            "Update meeting summary",
            "Replace the stored summary of one meeting. Call get_meetings with summary_format structured first and send "
                + "its structured_summary back with only the intended corrections applied, together with the returned "
                + "summary_version as expected_summary_version. "
                + "The whole document is replaced, so preserve every section id, block id, screenshot_id, and "
                + "transcript_ref you do not intend to change. Assign a unique UUID to each new section or block; "
                + "UUIDv4 and UUIDv7 are accepted in either letter case. The meeting name and description follow the document "
                + "title and description, and tags in the document are added without removing existing tags. A summary "
                + "already exported to the workspace is rewritten in place under its current file name; a Google Docs export "
                + "is not updated and is reported in stale_exports.",
            [
                "meeting_id": idSchema(.meeting),
                "expected_summary_version": ["type": "string"],
                "structured_summary": summaryDocumentSchema,
            ],
            required: ["meeting_id", "expected_summary_version", "structured_summary"],
            outputSchema: summaryMutationOutputSchema,
            destructive: true,
            idempotent: true
        ),
    ] }

    static var summaryMutationOutputSchema: MCPValue {
        objectSchema(
            properties: [
                "meeting_id": MCPValue(idSchema(.meeting)),
                "summary_version": ["type": "string"],
                "title": ["type": "string"],
                "description": ["type": "string"],
                "changed": ["type": "boolean"],
                "workspace_export": [
                    "type": "string",
                    "enum": ["updated", "unchanged", "not_exported", "file_missing"],
                ],
                "stale_exports": ["type": "array", "items": ["type": "string"]],
            ],
            required: ["meeting_id", "summary_version", "title", "description", "changed", "workspace_export", "stale_exports"]
        )
    }

    static func writeTool(
        _ name: String,
        _ title: String,
        _ description: String,
        _ properties: [String: MCPValue],
        required: [String],
        outputSchema: MCPValue,
        destructive: Bool,
        idempotent: Bool = false
    ) -> [String: MCPValue] {
        [
            "name": MCPValue(name),
            "title": MCPValue(title),
            "description": MCPValue(description),
            "inputSchema": MCPValue(objectSchema(properties: properties, required: required)),
            "outputSchema": outputSchema,
            "annotations": [
                "readOnlyHint": false,
                "destructiveHint": MCPValue(destructive),
                "idempotentHint": MCPValue(idempotent),
                "openWorldHint": false,
            ],
        ]
    }

}
