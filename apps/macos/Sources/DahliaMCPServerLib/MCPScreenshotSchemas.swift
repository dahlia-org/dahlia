/// Shared JSON schemas for screenshot metadata returned by MCP tools.
enum MCPScreenshotSchemas {
    static let cropRect: MCPValue = [
        "type": "object",
        "properties": [
            "x": ["type": "number", "minimum": 0, "maximum": 1],
            "y": ["type": "number", "minimum": 0, "maximum": 1],
            "width": ["type": "number", "exclusiveMinimum": 0, "maximum": 1],
            "height": ["type": "number", "exclusiveMinimum": 0, "maximum": 1],
        ],
        "required": ["x", "y", "width", "height"],
        "additionalProperties": false,
    ]

    static func screenshotMetadata(
        attachmentID: MCPValue,
        meetingID: MCPValue,
        filePath: MCPValue
    ) -> MCPValue {
        [
            "type": "object",
            "properties": [
                "id": attachmentID,
                "meeting_id": meetingID,
                "captured_at": ["type": "string", "format": "date-time"],
                "elapsed_seconds": ["type": "number", "minimum": 0],
                "timestamp": ["type": "string", "pattern": "^[0-9]{2,}:[0-9]{2}:[0-9]{2}$"],
                "mime_type": ["type": "string"],
                "is_referenced_in_summary": ["type": "boolean"],
                "detected_text": ["type": "string"],
                "caption": ["type": "string"],
                "file_path": filePath,
                "crop_rect": cropRect,
            ],
            "required": [
                "id", "meeting_id", "captured_at", "elapsed_seconds", "timestamp", "mime_type", "is_referenced_in_summary",
            ],
            "additionalProperties": false,
        ]
    }
}
