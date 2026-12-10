import DahliaDomain
import DahliaFoundation
import Foundation

extension DahliaMCPServer {
    static var allMeetingToolDefinitions: [[String: MCPValue]] { [
        [
            "name": "query_meetings",
            "title": "Query meetings",
            "description": .string("Find recent meetings in the configured workspace by meeting name, AI description, summary body, "
                + "calendar title, or tag. Project names and paths are not searched by query; use project or project_id "
                + "to filter by Project. Use ical_uid to find past meetings for the same calendar event. Use attendee to find "
                + "meetings with a person. Transcript bodies are not searched. All parameters are optional filters. Omit unused properties entirely; do not "
                + "send empty strings. Full-text search is used by default; set simple to true for literal substring matching."),
            "inputSchema": [
                "type": "object",
                "properties": [
                    "query": [
                        "type": "string",
                        "maxLength": 1024,
                        "description": .string("Search meeting name, AI description, summary body, calendar title, and tags. "
                            + "Project names and paths are excluded; use project or project_id instead."),
                    ],
                    "simple": [
                        "type": "boolean",
                        "default": false,
                        "description": "Use literal substring matching instead of full-text search.",
                    ],
                    "project": ["type": "string"],
                    "project_id": [
                        "type": "string",
                        "pattern": "^proj_[0-7][0-9a-hjkmnp-tv-z]{25}$",
                        "description": "Exact project TypeID for related meetings, including meetings with different calendar events.",
                    ],
                    "ical_uid": [
                        "type": "string",
                        "minLength": 1,
                        "description": "iCalendar UID for past meetings associated with the same calendar event; surrounding whitespace is ignored.",
                    ],
                    "attendee": [
                        "type": "string",
                        "description": .string("Part of an invited attendee's name or email address on the linked calendar event, "
                            + "matched case-insensitively. Meetings without a calendar event never match, and the "
                            + "calendar owner is not listed as an attendee."),
                    ],
                    "created_from": ["type": "string", "format": "date-time"],
                    "created_before": ["type": "string", "format": "date-time"],
                    "limit": ["type": "integer", "minimum": 1, "maximum": 100, "default": 25],
                    "cursor": ["type": "string"],
                ],
                "additionalProperties": false,
            ],
            "outputSchema": meetingQueryOutputSchema,
            "annotations": annotations,
        ],
        [
            "name": "query_screenshots",
            "title": "Query screenshots",
            "description": .string("Search or list screenshots without returning images. With query, results are ranked by detected text and "
                + "generated descriptions; without it, screenshots are listed in capture order (elapsed time within meeting_id). "
                + "Each result includes its meeting ID, elapsed time, a detected-text excerpt, the caption, and the original's "
                + "file_path when it is on disk, plus optional crop_rect. Pass the IDs to get_screenshots to read the full detected text. "
                + MCPScreenshotSchemas.imageAccessDescription),
            "inputSchema": [
                "type": "object",
                "properties": [
                    "query": ["type": "string", "minLength": 2, "maxLength": 1024],
                    "project_id": idSchema(.project),
                    "meeting_id": idSchema(.meeting),
                    "from_elapsed_seconds": [
                        "type": "number", "minimum": 0, "description": "Inclusive elapsed time in meeting_id. Requires meeting_id.",
                    ],
                    "to_elapsed_seconds": [
                        "type": "number", "exclusiveMinimum": 0, "description": "Exclusive elapsed time in meeting_id. Requires meeting_id.",
                    ],
                    "created_from": ["type": "string", "format": "date-time"],
                    "created_before": ["type": "string", "format": "date-time"],
                    "limit": ["type": "integer", "minimum": 1, "maximum": 100, "default": 20],
                    "cursor": ["type": "string"],
                ],
                "additionalProperties": false,
            ],
            "outputSchema": screenshotTextQueryOutputSchema,
            "annotations": annotations,
        ],
        [
            "name": "get_meetings",
            "title": "Get meetings",
            "description": .string("Get metadata, calendar attendees, and the summary of 1 to \(maximumMeetingCount) meetings, in "
                + "request order, across workspaces. The summary is readable Markdown that keeps transcript and screenshot references. Use "
                + "summary_format structured only for a meeting you will correct with update_meeting_summary; it returns "
                + "structured_summary and summary_version instead of Markdown. IDs that cannot be returned are listed in "
                + "errors and do not stop the others. If a response is too large, request fewer meetings."),
            "inputSchema": [
                "type": "object",
                "properties": [
                    "meeting_ids": [
                        "type": "array",
                        "items": idSchema(.meeting),
                        "minItems": 1,
                        "maxItems": MCPValue(maximumMeetingCount),
                        "uniqueItems": true,
                    ],
                    "summary_format": ["type": "string", "enum": ["markdown", "structured"], "default": "markdown"],
                ],
                "required": ["meeting_ids"],
                "additionalProperties": false,
            ],
            "outputSchema": meetingsOutputSchema,
            "annotations": annotations,
        ],
        [
            "name": "get_meeting_transcript",
            "title": "Get meeting transcript",
            "description": .string("Read confirmed original transcript segments for one meeting in the configured workspace. "
                + "Use only after identifying a meeting and when original-text evidence is needed."),
            "inputSchema": [
                "type": "object",
                "properties": [
                    "meeting_id": idSchema(.meeting),
                    "from_elapsed_seconds": ["type": "number", "minimum": 0],
                    "to_elapsed_seconds": ["type": "number", "minimum": 0],
                    "limit": ["type": "integer", "minimum": 1, "maximum": 500, "default": 200],
                    "cursor": ["type": "string"],
                    "after": [
                        "type": "string",
                        "description": "Previous next_after. On transcript_changed_refetch_without_after omit after and refetch.",
                    ],
                    "wait": ["type": "boolean", "default": false, "description": "Wait up to 25 seconds when no confirmed speech is available."],
                ],
                "required": ["meeting_id"],
                "additionalProperties": false,
            ],
            "outputSchema": transcriptOutputSchema,
            "annotations": annotations,
        ],
        [
            "name": "get_screenshots",
            "title": "Get screenshots",
            "description": .string("Fetch 1 to \(maximumScreenshotCount) screenshots by ID from anywhere in the workspace, such as IDs from "
                + "query_screenshots. Returns images (cropped to crop_rect when present) plus metadata with the full detected text, "
                + "the AI-generated caption once analyzed, the optional normalized crop_rect, and the original's file_path when it is on disk. "
                + "An ID that cannot be returned is listed in errors "
                + "without failing the others. " + MCPScreenshotSchemas.imageAccessDescription),
            "inputSchema": [
                "type": "object",
                "properties": [
                    "screenshot_ids": [
                        "type": "array",
                        // No TypeID pattern: a malformed ID is reported in errors instead of rejecting the call.
                        "items": ["type": "string", "description": "Screenshot TypeID"],
                        "minItems": 1,
                        "maxItems": MCPValue(maximumScreenshotCount),
                        "uniqueItems": true,
                    ],
                    "include_images": [
                        "type": "boolean",
                        "default": true,
                        "description": "True returns cropped images and their MIME type. False returns metadata only, including the original file's MIME type.",
                    ],
                ],
                "required": ["screenshot_ids"],
                "additionalProperties": false,
            ],
            "outputSchema": screenshotsOutputSchema,
            "annotations": annotations,
        ],
    ] }
}
