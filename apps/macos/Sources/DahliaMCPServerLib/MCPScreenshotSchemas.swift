/// Shared JSON schemas for screenshot metadata returned by MCP tools.
enum MCPScreenshotSchemas {
    static let imageAccessDescription = "For ordinary image processing, use get_screenshots with include_images true (the default). "
        + "Returned images already apply crop_rect; do not crop them again. "
        + "file_path is the uncropped original, available for explicit original access such as ML training. "
        + "To process the displayed region from that file, apply crop_rect once; without crop_rect, use the full image. "
        + "For file-based access, use query_screenshots or get_screenshots with include_images false to obtain the original's mime_type; "
        + "with include_images true, mime_type describes the returned image and may differ from the original file."

    static let mimeType: MCPValue = [
        "type": "string",
        "description": .string("MIME type of the returned image in get_screenshots with include_images true; "
            + "MIME type of the original file in query_screenshots or get_screenshots with include_images false."),
    ]

    static let cropRect: MCPValue = [
        "type": "object",
        "description": "Crop relative to the original image, normalized to 0...1 with a top-left origin. Applies to file_path, not returned images.",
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
                "mime_type": mimeType,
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
