# Architecture upgrade fixtures

Anonymous, fixed user-data snapshots for the macOS architecture migration. They were generated from the v2.0.5 source schema (through `v74_artifacts`); they are not copies of a user's profile or captures from historical release binaries.

| Generation | Data present |
| --- | --- |
| v47 | Workspace, root/child Projects, realtime/batch Meetings, transcripts and translation, Summary, screenshot bytes, CAF and local M4A metadata/files |
| v54 | v47 assets plus Yjs checkpoint, pending update, recovery, private copy, and local archive |
| v67 | v54 assets plus provider account metadata, Chat Thread/Item/Run, and memory |
| v74 | v67 assets plus Agent, Task, inboxes, timer, Canvas, Slides, Format v5 backup, preferences plist, and dummy `.dahlia` home |

The screenshot is a generated one-pixel PNG and the audio is a generated tone. Provider URLs use `.invalid`, and the dummy Pi `auth.json` is empty. No Keychain entry or real credential is included.

`ArchitectureGoldenUpgradeTests` copies each snapshot into a unique temporary directory before opening it. It checks frozen SQLite schema definitions, upgraded rows, appending a recording, full-text search, App/MCP Summary export and Project writes, backup/restore, and SHA-256 of the existing external files. `expected.json` preserves SQL-quoted values including BLOBs and nulls; only rebuildable search/job/sync state and access timestamps are omitted. The separate schema comparison still includes search/job/sync definitions. `files.json` protects every supplied external asset, including the dummy home. The FileStore index is compared logically without its mutable access timestamp.

Normal tests never regenerate these files. To reproduce the generation process, choose a **new, nonexistent output directory** and run from the repository root:

```bash
DAHLIA_GENERATE_ARCHITECTURE_FIXTURES=/tmp/dahlia-golden-candidate \
  DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  swift test --filter ArchitectureGoldenFixtureGenerator
```

Review candidate rows and files against these originals before replacing anything. Never regenerate an oracle merely to make a regression pass. Encoder/container timestamps and backup generation identifiers may change during generation, so it is not a byte-identical build.

These tests do not use a microphone, live provider, real Keychain, or the user's preferences/home. Real recording, signed-app resource loading, and credential migration still need their own verification in the corresponding architecture phases.
