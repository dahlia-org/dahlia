# Search recipes

Replace placeholders with returned IDs. Use the user's time zone when constructing bounds; the first instant is included and the last is excluded.

For `query_meetings` and `query_screenshots`, search also matches Japanese base forms in the active local dictionary. All analyzed terms must match; only the last allows a prefix. This does not search speech. Keep the same filters when following a search cursor. If an edit or rebuild invalidates it, discard that page sequence and restart without the cursor. An unavailable index is not an empty result. The user can select a working dictionary and rebuild in Settings → Search.

- A literal phrase: `query_meetings` with `{"query":"50% off","simple":true}`. Spaces, `%` and `_` are literal. This searches meeting and calendar titles, meeting descriptions and individual tags even if the dictionary is unavailable. `search_scope` is present for text queries, not a date-only list. The default page size for meetings is 25.
- A local day: `query_meetings` with `{"created_from":"2026-03-01T00:00:00+09:00","created_before":"2026-03-02T00:00:00+09:00"}`. Calculate each midnight independently across daylight saving changes.
- A recurring series: use `ical_uid` from an identified meeting, not a title substring. For invites use `attendee` with a name or email. Being invited does not prove attendance or identify a speaker. Check `get_meetings` for `attendees` separately from entered `participants`.
- A decision in a project: use `{"project_id":"<project>","query":"release"}`. If coverage matters, remove the text filter and check the candidate transcripts. Each meeting belongs to at most one project.
- A slide: `query_screenshots` with `{"meeting_id":"<meeting>","from_elapsed_seconds":60,"to_elapsed_seconds":180}`. A `query` searches captions and recognized text. Read `get_screenshots` with up to ten unique `screenshot_ids` and `include_images:false` for text only. For visual confirmation omit that flag; check `errors` before matching images. A returned image already includes the saved crop. Large images return bounded JPEG previews marked `is_preview:true`; `mime_type` describes the returned image and `original_mime_type` describes the saved image. The original is unchanged. If a batch exceeds the response budget, request fewer IDs. `get_screenshot` needs both `meeting_id` and `screenshot_id` and uses the same preview behavior.

## Transcript modes

For the whole meeting start with `meeting_id` and optional elapsed-second bounds. Fractional seconds are allowed; `from_elapsed_seconds` is inclusive and `to_elapsed_seconds` exclusive. Page through `segments` with `cursor: next_cursor` until null. For later changes use the last `next_after` as `after`, never together with `cursor`. `wait:true` can wait up to 25 seconds. Keep the same range and meeting. On `transcript_changed_refetch_without_after`, discard the accumulated snapshot and start again without either token. Do not treat an error as an empty page.

For just one recording use `meeting_id` and its current `recordings[].revision` from `get_meetings`. Follow `next.ordinal` and `next.offset` as `ordinal` and `offset`. Do not mix this mode with time filters, `wait`, `after` or `cursor`. Reread the meeting if the revision changes.
