import DahliaDomain
import DahliaFoundation
import Foundation

extension DahliaMCPServer {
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

    var toolDefinitions: [[String: MCPValue]] {
        workspaceToolDefinitions
    }

    static var projectTypeSchema: MCPValue {
        ["type": "string", "enum": ["customer", "internal", "personal", "undefined"]]
    }

    static var projectMetadataSchema: MCPValue {
        objectSchema(
            properties: [
                "project_id": idSchema(.project),
                "name": ["type": "string"],
                "path": ["type": "string"],
                "parent_project_id": idSchema(.project, nullable: true),
                "root_project_id": idSchema(.project),
                "explicit_type": ["anyOf": [projectTypeSchema, ["type": "null"]]],
                "effective_type": projectTypeSchema,
                "type_owner_project_id": idSchema(.project),
                "is_type_inherited": ["type": "boolean"],
                "direct_meeting_count": ["type": "integer"],
                "descendant_meeting_count": ["type": "integer"],
                "description": ["type": "string"],
                "revision": ["type": "integer", "minimum": 1],
            ],
            required: [
                "project_id", "name", "path", "root_project_id", "effective_type",
                "type_owner_project_id", "is_type_inherited", "direct_meeting_count",
                "descendant_meeting_count", "description", "revision",
            ]
        )
    }

    static var projectQueryOutputSchema: MCPValue {
        objectSchema(
            properties: [
                "workspace": workspaceSchema,
                "projects": ["type": "array", "items": projectMetadataSchema],
            ],
            required: ["workspace", "projects"]
        )
    }

    static var projectMutationOutputSchema: MCPValue {
        objectSchema(
            properties: [
                "project": projectMetadataSchema,
                "changed": ["type": "boolean"],
                "affected_project_ids": ["type": "array", "items": idSchema(.project)],
                "effective_type_changed_project_ids": [
                    "type": "array",
                    "items": idSchema(.project),
                ],
            ],
            required: [
                "project", "changed", "affected_project_ids", "effective_type_changed_project_ids",
            ]
        )
    }

    static var readOnlyToolDefinitions: [[String: MCPValue]] {
        allMeetingToolDefinitions + [canvasReadToolDefinition, canvasImageToolDefinition] + slidesReadToolDefinitions + [
            [
                "name": "query_projects",
                "title": "Query projects",
                "description": .string("Inspect the configured workspace's complete two-level Project workspace hierarchy. Paths are "
                    + "derived from stable project_id, parent_project_id, and names; directories are not hierarchy input. "
                    + "explicit_type is stored only by roots; effective_type and type_owner_project_id describe inheritance. "
                    + "Meeting counts distinguish direct membership from the whole subtree."),
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "query": ["type": "string"],
                        "project_id": idSchema(.project),
                        "type": projectTypeSchema,
                    ],
                    "additionalProperties": false,
                ],
                "outputSchema": projectQueryOutputSchema,
                "annotations": annotations,
            ],
            [
                "name": "get_project",
                "title": "Get project",
                "description": .string("Get one Project by stable TypeID, including its derived path, parent and root IDs, "
                    + "explicit and effective types, meeting counts, and revision."),
                "inputSchema": [
                    "type": "object",
                    "properties": ["project_id": idSchema(.project)],
                    "required": ["project_id"],
                    "additionalProperties": false,
                ],
                "outputSchema": projectQueryOutputSchema,
                "annotations": annotations,
            ],
        ]
    }

    static var writeToolDefinitions: [[String: MCPValue]] {
        meetingWriteToolDefinitions + [canvasWriteToolDefinition, slidesWriteToolDefinition] + projectWriteToolDefinitions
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

    static var projectWriteToolDefinitions: [[String: MCPValue]] { [
        [
            "name": "create_project",
            "title": "Create project",
            "description": .string("Create a database-backed Project. Supply a name and optional root parent_project_id; "
                + "never supply a path. No directory is created until a Summary needs an export destination. project_type "
                + "is allowed only for a root and defaults to undefined. A child inherits the root type."),
            "inputSchema": [
                "type": "object",
                "properties": [
                    "name": ["type": "string", "minLength": 1],
                    "parent_project_id": MCPValue(idSchema(.project)),
                    "project_type": projectTypeSchema,
                    "description": ["type": "string"],
                ],
                "required": ["name"],
                "additionalProperties": false,
            ],
            "outputSchema": projectMutationOutputSchema,
            "annotations": [
                "readOnlyHint": false,
                "destructiveHint": false,
                "idempotentHint": false,
                "openWorldHint": false,
            ],
        ],
        [
            "name": "update_project",
            "title": "Update project",
            "description": .string("Atomically rename, reparent, move to the Workspace root, edit description, or change a root type. "
                + "Omitted properties are unchanged; parent_project_id:null means Workspace root. revision is required and stale "
                + "updates fail. A child moved to root preserves its previous effective type as explicit; a root moved under "
                + "another root drops its explicit type and inherits that root. Parents must be roots, and a root with children "
                + "cannot become a child. Only tracked Summary files move; unrelated directories and files are untouched."),
            "inputSchema": [
                "type": "object",
                "properties": [
                    "project_id": MCPValue(idSchema(.project)),
                    "revision": ["type": "integer", "minimum": 1],
                    "name": ["type": "string", "minLength": 1],
                    "parent_project_id": MCPValue(idSchema(.project, nullable: true)),
                    "description": ["type": "string"],
                    "project_type": projectTypeSchema,
                ],
                "required": ["project_id", "revision"],
                "additionalProperties": false,
            ],
            "outputSchema": projectMutationOutputSchema,
            "annotations": [
                "readOnlyHint": false,
                "destructiveHint": true,
                "idempotentHint": false,
                "openWorldHint": false,
            ],
        ],
        writeTool(
            "set_meeting_project_assignment",
            "Set meeting project assignment",
            "Assign one Meeting to one Project after confirming its current assignment.",
            [
                "meeting_id": idSchema(.meeting),
                "expected_project_id": idSchema(.project, nullable: true),
                "project_id": idSchema(.project),
            ],
            required: ["meeting_id", "expected_project_id", "project_id"],
            outputSchema: meetingProjectMembershipOutputSchema,
            destructive: true,
            idempotent: true
        ),
        writeTool(
            "remove_meeting_project_assignment",
            "Remove meeting project assignment",
            "Remove one Meeting's expected Project assignment.",
            [
                "meeting_id": MCPValue(idSchema(.meeting)),
                "expected_project_id": MCPValue(idSchema(.project, nullable: true)),
            ],
            required: ["meeting_id", "expected_project_id"],
            outputSchema: meetingProjectMembershipOutputSchema,
            destructive: true,
            idempotent: true
        ),
    ] }

    static var meetingProjectMembershipOutputSchema: MCPValue {
        objectSchema(
            properties: [
                "changed": ["type": "boolean"],
                "changed_meeting_ids": ["type": "array", "items": idSchema(.meeting)],
                "project_id": idSchema(.project, nullable: true),
            ],
            required: ["changed", "changed_meeting_ids"]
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
