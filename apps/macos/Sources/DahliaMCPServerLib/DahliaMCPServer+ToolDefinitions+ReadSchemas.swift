import DahliaDomain
import DahliaFoundation
import Foundation

extension DahliaMCPServer {
    static var workspaceSchema: [String: Any] {
        objectSchema(
            properties: [
                "id": idSchema(.workspace),
                "name": ["type": "string"],
            ],
            required: ["id", "name"]
        )
    }

    static var meetingMetadataSchema: [String: Any] {
        objectSchema(
            properties: [
                "id": idSchema(.meeting),
                "name": ["type": "string"],
                "description": ["type": "string"],
                "project": ["type": "string"],
                "project_id": idSchema(.project),
                "ical_uid": ["type": "string"],
                "recurrence_id": ["type": "string"],
                "calendar_title": ["type": "string"],
                "status": ["type": "string"],
                "is_recording": ["type": "boolean"],
                "duration_seconds": ["type": "number"],
                "created_at": ["type": "string", "format": "date-time"],
                "has_summary": ["type": "boolean"],
                "transcript_segment_count": ["type": "integer"],
                "tags": ["type": "array", "items": ["type": "string"]],
            ],
            required: [
                "id", "name", "description", "status", "created_at", "has_summary",
                "transcript_segment_count", "tags",
            ]
        )
    }

    static var transcriptEntrySchema: [String: Any] {
        objectSchema(
            properties: [
                "id": idSchema(.segment),
                "text": ["type": "string"],
                "speaker": ["type": "string"],
                "started_at": ["type": "string", "format": "date-time"],
                "ended_at": ["type": "string", "format": "date-time"],
                "elapsed_seconds": ["type": "number", "minimum": 0],
                "ended_elapsed_seconds": ["type": "number", "minimum": 0],
                "timestamp": ["type": "string", "pattern": "^[0-9]{2,}:[0-9]{2}:[0-9]{2}$"],
            ],
            required: ["id", "text", "started_at", "elapsed_seconds", "timestamp"]
        )
    }

    static var filePathSchema: [String: Any] {
        [
            "type": "string",
            "description": "Absolute path of the stored original image, present only while it is on disk. "
                + "Path discovery checks existence without reading or verifying the file; handle missing or unreadable files. "
                + "The file has no extension; use mime_type for its format. It is read-only: copy it before editing.",
        ]
    }

    static var screenshotMetadataSchema: [String: Any] {
        objectSchema(
            properties: [
                "id": idSchema(.attachment),
                "meeting_id": idSchema(.meeting),
                "captured_at": ["type": "string", "format": "date-time"],
                "elapsed_seconds": ["type": "number", "minimum": 0],
                "timestamp": ["type": "string", "pattern": "^[0-9]{2,}:[0-9]{2}:[0-9]{2}$"],
                "mime_type": ["type": "string"],
                "is_referenced_in_summary": ["type": "boolean"],
                "detected_text": ["type": "string"],
                "caption": ["type": "string"],
                "file_path": filePathSchema,
            ],
            required: [
                "id", "meeting_id", "captured_at", "elapsed_seconds", "timestamp", "mime_type", "is_referenced_in_summary",
            ]
        )
    }

    static var summaryMetadataSchema: [String: Any] {
        let reasoning = objectSchema(
            properties: ["effort": ["type": "string"], "summary": ["type": "string"]],
            required: []
        )
        let tokens: [String: Any] = ["type": "integer", "minimum": 0]
        let usage = objectSchema(
            properties: [
                "input_tokens": tokens,
                "output_tokens": tokens,
                "total_tokens": tokens,
                "input_tokens_details": objectSchema(properties: ["cached_tokens": tokens], required: []),
                "output_tokens_details": objectSchema(properties: ["reasoning_tokens": tokens], required: []),
            ],
            required: []
        )
        return objectSchema(
            properties: [
                "generatedBy": ["type": "string", "enum": ["server", "local_codex"]],
                "inputTypes": ["type": "array", "items": ["type": "string"]],
                "detailLevel": ["type": "string"],
                "outputLanguage": ["type": "string"],
                "request": objectSchema(
                    properties: ["model": ["type": "string"], "reasoning": reasoning],
                    required: []
                ),
                "response": objectSchema(
                    properties: [
                        "id": ["type": "string"],
                        "model": ["type": "string"],
                        "created_at": ["type": "number"],
                        "reasoning": reasoning,
                        "usage": usage,
                    ],
                    required: []
                ),
            ],
            required: ["generatedBy", "inputTypes", "request"]
        )
    }

    static var summaryDocumentSchema: [String: Any] {
        let summaryText = objectSchema(
            properties: [
                "text": ["type": "string"],
                "transcript_ref": ["type": "string", "pattern": "^[0-9]{2,}:[0-9]{2}:[0-9]{2}$"],
            ],
            required: ["text"]
        )
        let checklistItem = objectSchema(
            properties: [
                "text": ["type": "string"],
                "transcript_ref": ["type": "string", "pattern": "^[0-9]{2,}:[0-9]{2}:[0-9]{2}$"],
                "checked": ["type": "boolean"],
            ],
            required: ["text", "checked"]
        )
        let summaryTextItems: [String: Any] = ["type": "array", "items": summaryText]
        let block: [String: Any] = ["oneOf": [
            summaryBlockSchema("paragraph", properties: ["content": summaryText], required: ["content"]),
            summaryBlockSchema("bulleted_list", properties: ["items": summaryTextItems], required: ["items"]),
            summaryBlockSchema("numbered_list", properties: ["items": summaryTextItems], required: ["items"]),
            summaryBlockSchema(
                "checklist",
                properties: ["items": ["type": "array", "items": checklistItem]],
                required: ["items"]
            ),
            summaryBlockSchema("quote", properties: ["content": summaryText], required: ["content"]),
            summaryBlockSchema(
                "code",
                properties: ["language": ["type": "string"], "content": summaryText],
                required: ["language", "content"]
            ),
            summaryBlockSchema(
                "image",
                properties: [
                    "screenshot_id": idSchema(.attachment),
                    "content": summaryText,
                ],
                required: ["screenshot_id", "content"]
            ),
            summaryBlockSchema(
                "heading",
                properties: ["level": ["type": "integer"], "content": summaryText],
                required: ["level", "content"]
            ),
            summaryBlockSchema(
                "table",
                properties: [
                    "headers": summaryTextItems,
                    "rows": [
                        "type": "array",
                        "items": ["type": "array", "items": summaryText],
                    ],
                ],
                required: ["headers", "rows"]
            ),
        ]]
        let section = objectSchema(
            properties: [
                "id": ["type": "string", "format": "uuid"],
                "heading": ["type": "string"],
                "blocks": ["type": "array", "items": block],
            ],
            required: ["id", "heading", "blocks"]
        )
        let actionItem = objectSchema(
            properties: ["title": ["type": "string"], "assignee": ["type": "string"]],
            required: ["title", "assignee"]
        )
        return objectSchema(
            properties: [
                "schema_version": ["type": "integer"],
                "title": ["type": "string"],
                "description": ["type": "string"],
                "sections": ["type": "array", "items": section],
                "tags": ["type": "array", "items": ["type": "string"]],
                "action_items": ["type": "array", "items": actionItem],
                "metadata": summaryMetadataSchema,
            ],
            required: ["schema_version", "title", "sections"]
        )
    }

}
