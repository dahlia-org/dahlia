# Project workspaces

Dahlia Projects are workspaces for organizing meetings. A root can represent a customer, an internal activity, a
personal activity, or an unclassified activity. Projects are not limited to customer engagements, and a customer root
can gain subprojects as parallel engagements appear.

## Canonical hierarchy

The database is the sole canonical source for Project identity and hierarchy:

- `projects.id` is the stable Project identity.
- `projects.workspaceId` fixes a Project to one Workspace.
- `projects.parentProjectId` is `NULL` for a root and otherwise identifies a parent in the same Workspace.
- `projects.name` is one logical path component.
- `projects.nameKey` is an internal, materialized Unicode-normalized and case-folded sibling identity. Application,
  migration, and MCP writes compute it through the shared `DahliaProjectName` contract; raw SQL is not a supported
  mutation interface.
- A Project path is derived by following parent IDs and joining names.

Project nesting is limited to one subproject level:

```text
Workspace
└── Root Project
    └── Subproject
```

A subproject can only name a root in the same Workspace as its parent and cannot have children. A root with children cannot
become a subproject. A childless root can become a subproject, and a subproject can move either to another root or to the
Workspace root. Database constraints, repository/service validation, UI choices, and MCP validation enforce the same limit.
Sibling names, including root names, are unique by `nameKey`. Rename and reparent preserve Project UUIDs.

Project identity and `parentProjectId` are independent from Calendar attendee snapshots, which never act as Project
hierarchy parents.

## Project appearance

Icon and color are Workspace-scoped settings stored with the Project and editable on roots. A subproject always displays its parent's
appearance; any older setting stored for the subproject remains intact but is ignored while it has a parent. Reparenting
updates the inherited appearance immediately without clearing stored icon or color. The UI seeds a promoted root's editable
appearance from the inherited value currently shown. Local MCP hierarchy updates preserve its stored appearance and expose
no appearance fields. Explicit root appearance edits use the Project revision contract.

## Project type

`projectType` has four values: `customer`, `internal`, `personal`, and `undefined`.

Only a root stores a non-null explicit value. A subproject stores `NULL` and resolves its effective value from its root.
Read models expose the explicit value, effective value, type-owning root Project ID, and whether the value is inherited.

- Changing a root type changes every subproject's effective type.
- Moving a subproject under another root makes it inherit the new root.
- Moving a subproject to the Workspace root copies its previous effective type into its new explicit value.
- Moving a root under another Project clears its previous explicit value.
- Directly setting a subproject type is an error.

## Workspace settings

The macOS Workspace settings list shows every workspace; workspaces belong to no account. Each row shows the workspace
name and output language; clicking the name opens details, including the local export folder. The row's options menu
contains export-folder actions.

## Derived Summary output directories

The local export folder is optional and device-local. Without one, Project and Summary changes remain database-only.
When configured, the logical Project path determines a desired Summary output directory below that folder. This is a
one-way derivation:

```text
Project records in SQLite
        ↓
optional Workspace-relative Summary output directory
```

Creating a Project does not create a directory. Dahlia creates the necessary output directory lazily when a Summary
file must be written or moved there. A directory's presence, absence, name, or position never creates, renames,
reparents, deletes, or identifies a Project. Finder and external-tool changes are not reverse-synchronized into the
Project tree, and intermediate directories found on disk are not Projects.

Rename and reparent relocate only tracked Workspace Summary files whose stored paths already live below the affected
Project's old derived path. A valid legacy or explicitly retained Summary path outside that derived path remains where
it is. Missing tracked files clear their stale export records. Project operations do not rename, move, or delete whole
directories; unrelated files and now-empty directories are retained. Workspace filesystem events may keep tracked Summary
export paths current or clear them when the tracked files disappear, but they never mutate Project records.

Before moving a Summary, Dahlia rejects case-insensitive destination collisions, non-directory path components,
symlinks in the destination chain, paths that resolve outside the Workspace, and a source file still referenced by a
retained export. A missing derived directory is a normal state, not a Project health error. Regenerating a tracked
Summary may overwrite that Meeting's stored file; a new export never overwrites an existing file and uses a stable
Meeting UUID suffix when its preferred filename is already occupied.

Summary Markdown embeds screenshots by absolute `file://` URLs in Dahlia's Application Support FileStore, so paths
are specific to one Mac. Cropped images reference immutable derived files for the saved coordinates; uncropped images
reference their originals. Required crops are prepared before Markdown publication. The app saves its generated Summary
before export; failed crop preparation preserves that saved Summary and the previous Markdown. Local MCP edits prepare
crops before changing either the Summary or Markdown. Uncropped links need no new original read; a screenshot without a resolvable reference renders
only its caption. Exports do not copy images into the Workspace. For original pixels and separate crop annotations,
use Local MCP's `file_path` and `crop_rect`, not the Markdown image links. Copies that older versions wrote to
`_dahlia/screenshots/` remain until Dahlia deletes the screenshot.

## Workspace mutations

Create validates the root-or-subproject parent contract and sibling uniqueness, then inserts only the Project record.
Rename and reparent update one canonical parent/name relation and increment revisions for Projects whose
derived path or effective type changed. Project type transitions follow the rules above. Meeting membership changes
move tracked Workspace Summary files into the destination Project's derived directory and update their export records.
Summary generation resolves the Meeting's current membership and Project path again while holding the same Workspace lock,
so a concurrent rename, reparent, or membership update cannot restore an obsolete output path.

SQLite and filesystem operations cannot share one native transaction. Dahlia therefore uses a Workspace-scoped advisory
lock, prevalidates the complete Summary move, creates only required output directories, performs file moves, commits one
database transaction, and compensates file moves and newly created empty directories if the database commit fails.
Project deletion stages managed audio before its database transaction and restores it on commit failure. Deletion keeps
Project output directories and unrelated files; the UI can optionally move tracked Summary files to the Trash when it
also deletes the Meetings. A rollback failure is reported explicitly.

Meeting–Project is an exclusive assignment: a Meeting has zero or one `projectId`. MCP therefore names this relation
`set_meeting_project_assignment` / `remove_meeting_project_assignment`.

## MCP contract

For multi-workspace read access and live transcripts, see [Live MCP](live-mcp.md).

Transcript provenance uses `rec_` for recording-session IDs. Desktop storage retains UUIDs; provider metadata and domain names keep their original values.

`dahlia-mcp --workspace-id <ws_TypeID>` is read-only. Omitting it includes every added Workspace; `--account local` or `--account <Dahlia account UUID>` is still accepted for existing registrations and cannot be combined with a Workspace flag. Adding the sole capability flag, `--write`, publishes update tools within the selected scope.
Full-Workspace in-app chat starts the helper with `--write`; summary-generation threads disable MCP tools.
The in-app chat loads its preset skills from the app bundle into each Pi chat process.
Skill details show the name and description separately and omit YAML frontmatter from the rendered Markdown body.
Summary-generation threads keep skills disabled. `projects-optimizer` owns Project structure, Project descriptions, and
Meeting-to-Project assignments.
That preset also curates each Project's `description` from the Meetings assigned to it, because summary generation
includes the description in its prompt as untrusted context data. It therefore writes durable reference facts rather
than instructions to the summarizer. Dahlia keeps no earlier version of that text, so the preset does not drop or
replace an existing description without the user's confirmation, and reports the previous text of every nonblank
description it changed.

Read tools:

- `query_projects`
- `get_project`
- `query_meetings`
- `query_screenshots`
- `get_meetings`
- `get_meeting_transcript`
- `get_screenshots`

All `query_meetings` parameters are optional filters. Clients should omit unused properties instead of sending empty
strings. For compatibility with clients that populate every property, the server treats empty or whitespace-only
optional string filters as unspecified; nonblank malformed TypeIDs, dates, and cursors remain errors.
Text queries use the FTS index by default. Set `simple: true` to use literal substring matching (`LIKE`) against
Meeting metadata instead. Project names and paths are excluded from both text-search modes; use `project` or
`project_id` to filter meetings by Project. Summary body text is available only through the default FTS search.
`query_screenshots` finds and lists screenshots without returning images, as `query_meetings` does for Meetings. With
`query`, it searches detected text and generated image descriptions and ranks the results; queries must contain at least
two non-whitespace characters. Desktop searches the text retained on this Mac. Without `query`, it lists screenshots in
capture order: by elapsed time within `meeting_id`, otherwise by capture time. `from_elapsed_seconds` and
`to_elapsed_seconds` require `meeting_id`. Results stay individual screenshots with their owning Meeting IDs, elapsed
time, and `timestamp`. Each carries a `detected_text` excerpt of about 180 characters (around the first match, or the
beginning without `query`), the full `caption`, `file_path`, and optional `crop_rect`; detected text and caption are omitted before analysis.

`get_meetings` returns 1 to 5 Meetings per call, in request order. Each ID resolves to its own Workspace, so one
call may span Workspaces; `workspace_id` narrows it to one. The summary is Markdown by default; `summary_format:
"structured"` returns `structured_summary` and `summary_version` instead, for `update_meeting_summary`. An ID that cannot
be returned is listed in `errors` with its position in `meeting_ids`, the ID as sent, and `invalid_id`, `not_found`,
`unavailable`, or `unreadable`; the other IDs are still returned. Scheduled-run grants saved under the former
`get_meeting` name permit `get_meetings`.

`get_screenshots` takes 1 to 10 screenshot IDs from anywhere in the Workspace, such as `query_screenshots` results, and
returns images with the saved `crop_rect` applied when present. Each screenshot's metadata includes its Meeting ID,
the full `detected_text` (OCR), and the `caption` (AI-generated) once the screenshot has been analyzed. New captures retain
the uncropped image at capture resolution, encoded as WebP at quality 80; they have no 1568px storage cap. Pixels already
cropped or resized away by older versions cannot be recovered.
An ID that cannot be returned is listed in `errors` with its position and the ID as sent (`invalid_id`, `not_found`,
`unavailable`, or `unreadable`) without failing the other IDs. Without `workspace_id`, the Workspace of the first
requested ID that exists is used, and IDs from other Workspaces are reported as `not_found`. `include_images: false`
returns only the metadata for file processing without reading image bytes or invoking the image resolver. A missing
original only omits `file_path`. If a Meeting's summary references cannot be read, its screenshots are reported as `unavailable`.

Both tools set `file_path` to the absolute path of the stored original only while that file is on disk; older stored
images may have no file. `crop_rect`, when present, describes that original using normalized `x`, `y`, `width`, and
`height` in `0...1`, with the origin at the top left. For file processing that should match the displayed image, apply
these coordinates to `file_path`. The image returned by `get_screenshots` is already cropped: do not apply them again.
For ML training or crop evaluation, use `file_path` for the original pixels and `crop_rect` as separate annotation data.
Images or text held only on a Dahlia Server are unavailable to Desktop. The original file has no extension.
`query_screenshots` and `get_screenshots` with `include_images: false` return its format in `mime_type`.
With `include_images: true` (the default), `mime_type` describes the returned image, whose format may differ from the original.
Use query metadata or an explicit metadata-only request when choosing a decoder for `file_path`.
Path discovery checks existence only; it does not read the file or verify its integrity. Dahlia checks checksums when
reading files through its image store. Clients processing a path must handle missing or unreadable files and copy an
original before editing it. Images stay in MCP `image` content blocks for viewing and are never inlined as base64 in the JSON.

Write tools:

- `create_project`
- `update_project`
- `set_meeting_project_assignment`
- `remove_meeting_project_assignment`
- `update_meeting_summary`

`update_meeting_summary` replaces one Meeting's whole summary and is described in
[訂正と export](spec/desktop/summary.md#訂正と-export). It takes `meeting_id` and the
`structured_summary` returned by `get_meetings` for `summary_format: "structured"`; pass the returned `summary_version`
value as `expected_summary_version`. It propagates the document title and description to the Meeting, adds document tags without
removing existing ones, and rewrites an already-exported workspace Markdown file in place under its current file name. It
never creates a summary or a summary file that does not exist, never renames one, and leaves a Google Docs export
stale.

Project updates require the current `revision`. Omitted JSON properties are unchanged; `parent_project_id: null` means
move to the Workspace root. Project creation and rename use `name`; callers never submit a path. A Meeting assignment call
requires its expected current Project ID, including explicit `null`, and changes one Meeting. Every MCP process can read
only its fixed Workspace; write-enabled processes can mutate only that Workspace, use the same Workspace mutation lock as the app,
and notify the running app after commits.

Project deletion and merge are not exposed through MCP. A future design must define Meeting relocation, non-empty and
missing output directories, Summary handling, and recovery before adding those tools. Calendar attendee snapshots and
changes to Workspace identity or setup are also outside this Project change.

## Migration

The single hierarchy migration retains existing Project UUIDs, descriptions, creation dates, and same-Workspace Meeting
memberships. It converts legacy slash-delimited paths into stable parent/name records and moves every Project
below the supported subproject level directly under its original root before installing the bounded-hierarchy
constraints. If flattening creates a sibling-name collision, Dahlia adds a deterministic numeric suffix. Moved records
increment their revisions and inherit their root type.

Migration does not move existing Summary files merely to match a newly flattened logical path. Their stored
Workspace-relative locations remain valid legacy locations until a later Meeting membership operation moves them. The
legacy `googleDriveFolderId`, `missingOnDisk`, and `legacyContextMigrated` columns are omitted from the rebuilt table;
their values are intentionally discarded. Existing `CONTEXT.md` files are not read, migrated, or removed.
