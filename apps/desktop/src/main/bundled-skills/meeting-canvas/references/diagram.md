# Diagram source and checks

```json
{"apiVersion":"canvas/v1","kind":"canvas","name":"Plan","nodes":[{"id":"topic","type":"card","title":"Topic"},{"id":"action","type":"card","title":"Action"}],"edges":[{"id":"next","from":"topic","to":"action"}]}
```

Use short, descriptive titles. Keep all node and group IDs unique and stable. Preserve existing groups and check that each edge points to existing endpoints. Keep the complete document within 1 MiB, 200 nodes and groups combined, and 400 edges. The `body` argument is a string, not the parsed object.

If available, check the full result with `get_meeting_canvas_image`. For detail use `crop` with a returned node or group ID and optionally `format` of `png`, `jpeg` or `webp`. If rendering fails, distinguish a successful source save from an unverified layout. When following a recording, collect related finalized changes together and check the current revision before each authorized update. Stop when asked; a replay is not permission for another write.
