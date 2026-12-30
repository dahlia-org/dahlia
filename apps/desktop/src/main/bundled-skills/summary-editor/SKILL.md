---
name: summary-editor
description: Correct or review a saved summary against finalized speech and visible screenshots.
---

# Edit one summary

1. Confirm the target and distinguish a review from an instruction to save. Call `get_meetings` with `meeting_ids:[meeting_id]` and `summary_format:"structured"`. Check `errors` and match `meetings[].meeting.id`. An unreadable summary is not an absent summary.
2. For a factual check or a disputed statement read [evidence](references/evidence.md). Preserve unrelated formatting, references, uncertainty and the user's language. Do not add invented dates, owners or decisions.
3. Only when asked to save, send `update_meeting_summary` the `meeting_id`, the entire corrected `structured_summary` and `expected_summary_version` copied from `summary_version`. Preserve section and block IDs, evidence references, action items and unrelated metadata. Changing the title or description changes the meeting too; new tags are added to the meeting. Do not change these fields without permission.
4. Only if the meeting was read successfully and has no summary yet, create the first one with `meeting_id`, `base:null` and the complete Markdown `body` instead. Never mix the two forms or use a recording revision.
   For a requested screenshot, use a visible `screenshot_id` from this meeting. Add an `image` block with that ID and a caption in structured edits. Preserve existing embeds. In Markdown, use this syntax:

   ```markdown
   ![description](dahlia://images/<screenshot_id>)
   ```

   Use a fenced `mermaid` code block for a requested diagram. For structured edits use a `code` block with `language` set to `mermaid` and the source in `content.text`. Keep diagrams self-contained without external assets.
5. Verify the saved result with `get_meetings`. On conflict or an uncertain result, reread before proceeding. Never retry a stale edit or fall back to Markdown to bypass a conflict. Ask if the new version conflicts with the request. Report what changed and any unresolved evidence.
