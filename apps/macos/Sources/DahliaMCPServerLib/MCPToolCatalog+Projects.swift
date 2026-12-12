import DahliaFoundation

extension MCPToolCatalog {
    private static var projectTypeSchema: MCPValue {
        ["type": "string", "enum": ["customer", "internal", "personal", "undefined"]]
    }

    private static var projectMetadataSchema: MCPValue {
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

    private static var projectQueryOutputSchema: MCPValue {
        objectSchema(
            properties: [
                "workspace": workspaceSchema,
                "projects": ["type": "array", "items": projectMetadataSchema],
            ],
            required: ["workspace", "projects"]
        )
    }

    private static var projectMutationOutputSchema: MCPValue {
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

    static var projectReadToolDefinitions: [[String: MCPValue]] {
        [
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

    private static var meetingProjectMembershipOutputSchema: MCPValue {
        objectSchema(
            properties: [
                "changed": ["type": "boolean"],
                "changed_meeting_ids": ["type": "array", "items": idSchema(.meeting)],
                "project_id": idSchema(.project, nullable: true),
            ],
            required: ["changed", "changed_meeting_ids"]
        )
    }
}
