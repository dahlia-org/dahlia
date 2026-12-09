# Dahlia Repository Guide

## Goal

Dahlia is a macOS app that captures microphone and system audio simultaneously, transcribes it in real time with the Apple Speech framework, and can optionally generate LLM summaries.

Complete the requested outcome while preserving recording and transcription quality, user data, and behavior that the request does not explicitly change.

Only the Swift macOS app (`apps/macos`) is generally available. Everything else, including the Server, Private Web, the Electron alpha, and Desktop v2, is alpha ([Release stages](PRODUCT.md#リリース段階)).

## Instruction Scope

This file applies to the entire repository. Before editing a path covered by a more specific `AGENTS.md`, read that file and follow its additional instructions.

| Scope | Additional guidance |
| --- | --- |
| `apps/macos/Sources/` | Desktop module boundaries, safety invariants, concurrency, and review rules: `apps/macos/Sources/AGENTS.md` |
| `apps/macos/Sources/Dahlia/` | Executable composition root, lifecycle, SDK adapters, and PiExtension: `apps/macos/Sources/Dahlia/AGENTS.md` |
| `apps/macos/Sources/DahliaStorage/` | GRDB, records, and released-user migrations: `apps/macos/Sources/DahliaStorage/AGENTS.md` |
| `apps/macos/Sources/DahliaUI/` | Presentation, SwiftUI features, DesignSystem, and WebViews: `apps/macos/Sources/DahliaUI/AGENTS.md` |
| `apps/macos/Tests/` | Layer test placement, isolation, and verification: `apps/macos/Tests/AGENTS.md` |
| `apps/macos/scripts/` | SwiftPM build, signing, notarization, and lint implementations |
| `apps/server/` | Server tenant isolation, APIs, and runtime: `apps/server/AGENTS.md` |
| `packages/ui/` | Shared Web UI, browser data layer, and Documents core: `packages/ui/AGENTS.md` |
| `apps/desktop/` | Online-only Electron alpha: `apps/desktop/AGENTS.md` |
| `apps/desktop-v2/` | Standalone Electron v2 (recording, on-Mac transcription, summaries): `apps/desktop-v2/AGENTS.md` |
| `scripts/` | Root compatibility entrypoints for desktop tooling |

`CLAUDE.md` imports the `AGENTS.md` in the same directory with `@AGENTS.md`. Do not maintain duplicate content.

## Documentation Router

Use progressive disclosure: read the scoped `AGENTS.md` first, then open only the references required by the task.

| Task | Additional reference |
| --- | --- |
| Documentation navigation, ownership, or cleanup | [`Documentation index`](docs/README.md) |
| Whether to build something, its product scope, or how AI and the user divide the work | [`PRODUCT.md`](PRODUCT.md), then the [`Tenets`](PRODUCT.md#tenets) that the change touches |
| Desktop internal architecture, module topology, ownership rules, or CI boundary checks | [`Desktop Architecture`](docs/architecture/desktop-architecture.md) |
| Current cross-runtime ownership or workload boundaries | [`ARCHITECTURE.md`](ARCHITECTURE.md#runtime-data-flow) |
| Audio capture, recording, live subtitles, or realtime/batch transcript data flow | [`Audio and Transcription Data Flow`](docs/architecture/audio-transcription-data-flow.md) |
| Recording, transcription, concurrency, persistence, or failure handling | [`ARCHITECTURE.md`](ARCHITECTURE.md#reliability-scope), then the relevant section |
| UI interaction, rendering workload, or responsiveness | [`apps/macos/Sources/DahliaUI/AGENTS.md`](apps/macos/Sources/DahliaUI/AGENTS.md), then [`UI and Interaction Responsiveness`](ARCHITECTURE.md#ui-and-interaction-responsiveness) when workload behavior is affected |
| Telemetry, metrics, analytics, Sentry, or external diagnostics | [`Anonymous Telemetry Collection Policy`](docs/telemetry.md), then [許可した集計](docs/spec/desktop/telemetry.md#許可した集計) and [収集と実行境界](docs/spec/desktop/telemetry.md#収集と実行境界) |
| Code review | [`Code Review Guide`](docs/code-review.md), then the architecture references routed by the closest applicable `AGENTS.md` |
| Checking architecture conformance gaps | [`Conformance Status`](ARCHITECTURE.md#conformance-status) |
| The current contract of a theme, or a change to an existing decision | [`Spec index`](docs/spec/README.md), then only the relevant spec |
| Why a rule exists | The commit and pull request that introduced it (`git log -S`, `gh pr view`) |

Do not read every spec by default. `PRODUCT.md` decides what to build and what to refuse; `ARCHITECTURE.md` describes
the current system, target state, and conformance gaps; `docs/spec/` states the current contract of each theme with its
unverified items and rejected alternatives; commits and pull requests keep the history and reasons; and `AGENTS.md` contains
actionable instructions. Keep detailed architecture out of `AGENTS.md` except for short safety invariants whose
omission could cause data loss.

A change that conflicts with a product tenet is not resolved by editing `PRODUCT.md` to match the change. Report the
conflict, and update the tenet only after the user explicitly approves the change; record the approval date with the tenet.

## Glossary

Use these terms in code, docs, and reports.

- **App account**: the macOS app's one account, keyed `local` (`AppAccount.key`) in settings and rows. There is no account switching.
- **Provider account**: a sign-in the app account uses for capabilities (model, MCP, calendar, storage): Databricks connections and Google in `provider_accounts`, plus the ChatGPT and Anthropic subscriptions that Pi holds.
- **Dahlia account**: a sign-in to a Dahlia Server on the Web. The Desktop has no Dahlia account sign-in and uses no Server API; `provider_accounts` rows of kind `dahlia` from earlier versions stay in the database unused.
- **Workspace** (formerly *Vault*): the container of Projects, Meetings, and files. Desktop Workspaces belong to no account. On the Server, every Workspace belongs to an Organization; a personal Workspace is the private Workspace of one Organization member.
- **Project**: a database record in one Workspace, either a root or a subproject one level below it. Directories are derived Summary export destinations and never define Project identity or hierarchy.
- **Meeting**: the record users browse; it collects recordings, the transcript, the Summary, Notes, and screenshots.
- **Recording session**: one capture run within a Meeting. It fixes its processing location and settings when recording starts.
- **Processing location**: `local` uses Apple Speech and the installed Pi on the Mac; `remote` has the Server process saved recordings.
- **Finalized transcript**: transcript segments durably saved in SQLite. Previews and live captions are not finalized.
- **Projection**: display or derived data rebuilt from a durable source of truth, such as `TranscriptStore`, live captions, or the search index. Projections may be bounded, coalesced, or discarded under load.
- **Agent**: a persona the user names on the Desktop (the bots of Orca), with its home in `~/.dahlia/agents/<folder>`, one current Thread, event sources, an inbox, and Tasks. Its `SOUL.md` decides what it does. Pi, the runtime every agent shares, keeps its sign-ins, settings, and skills in `~/.dahlia/pi`.
- **Thread**: a persistent desktop AI conversation owned by the app account. Its append-only **Items** are stored separately from Pi's runtime session file; Databricks calls the corresponding conversation a session.
- **Document**: a collaborative Yjs document in a Workspace. A Meeting's Notes are its `notes` Document. The Summary is not a Document yet, even though the schema reserves a `summary` kind.

## Engineering Constraints

- **IMPORTANT:** Do not write overly defensive code. Always prefer simplicity over pathological complexity.
- Use Swift 6.2, SwiftUI, macOS 26+, and Swift 6 strict concurrency.
- Use Swift Package Manager only. Do not generate an Xcode project.
- The app has six direct SwiftPM runtime dependencies: GRDB.swift, sentry-cocoa, TelemetryDeck SwiftSDK, Sparkle, WhisperKit, and libwebp. Vendored native targets are DahliaAEC3 and the arm64 DahliaLindera static XCFramework (Rust 1.97.0, Lindera / lindera-analysis 6.2.0, embedded IPADIC, and a committed Cargo.lock). The separate `apps/macos/BuildTools` package pins SwiftFormat. The app runs the Pi coding agent that the user installs (`pi` discovered on PATH, or, when the account enables Dahlia-managed Pi in Settings, Pi's npm package installed on request as a Bun global package in `~/Library/Application Support/Dahlia/bun` with a pinned, SHA-256-checked Bun, which `pi update` then updates); it does not bundle Pi. Get confirmation before adding or updating dependencies unless the user has already authorized the specific dependency change.
- Documents also bundle pinned Yjs / Tiptap / ProseMirror JavaScript, the meeting Canvas page pinned Lucide icons, the AI chat page pinned markdown-it, and the slides page pinned kumu (also run in JavaScriptCore to check pages, with its fonts and the pinned Tabler icons bundled in `Resources/Documents`), generated by `packages/ui`; sources and dependency ownership remain there. Regenerate with `pnpm --filter @dahlia-ai/ui documents:build` and include `Resources/Documents/DOCUMENT-LICENSES.txt`. The approved dependency list is in the [Documents spec](docs/spec/shared/documents.md).
- Telemetry is allowlist-only and best-effort. Follow [`docs/telemetry.md`](docs/telemetry.md): never send content, identifiers, paths, or free text; never wait for delivery; and never call a telemetry SDK outside its designated adapter.
- Never destroy a released user's database. Do not modify migrations that have shipped in a release; unshipped migrations may be revised. Follow `apps/macos/Sources/DahliaStorage/AGENTS.md`.

## Code Review Rules

- Before reporting findings or approving a pull request, read [`docs/code-review.md`](docs/code-review.md) and the architecture sections routed by the closest applicable `AGENTS.md`.
- Report only actionable defects introduced or exposed by the change. Each finding must identify a reachable trigger, the concrete impact, and the violated Dahlia contract or missing validation. Do not report style, formatting, or other deterministic checks enforced by CI.
- Prioritize recording and transcription integrity, released-user data, correctness, security, and sustained responsiveness. Do not trade durable or recording-critical data for UI performance; bound, coalesce, cancel, or rebuild only projection work whose source of truth is preserved.
- Treat new telemetry fields and SDK calls as privacy and responsiveness changes. Reject values outside the telemetry policy and any path that can gate recording, persistence, or UI completion.

## Release Versioning

Update versions only during desktop release preparation. Follow [Desktop Release Versioning](docs/desktop-release-versioning.md) for the release range, compatibility increment, and build number.

## Authorization

- For requests to answer, explain, review, diagnose, or plan, inspect the relevant files and logs and report the result. Do not edit unless the request also asks for a change.
- For requests to change, implement, or fix, make the in-scope local edits and run relevant non-destructive validation without asking first. Preserve existing uncommitted work and leave unrelated changes untouched.
- Get confirmation for destructive actions, external writes, dependency changes, or material scope expansions that the user has not already authorized. An explicit request authorizes its in-scope operation; do not ask again solely because it writes externally. Preserve any action-time approval required by the execution environment.
- Ask only when a missing decision materially affects correctness, safety, or scope. Keep dependent work pending until the user answers, and continue independent authorized work. Never treat a timeout, default, or recommendation as the user's approval.
- When a requested GitHub operation requires GitHub CLI access to existing authentication credentials, agents may run the necessary `gh` commands outside the sandbox without additional confirmation. Use the environment's supported escalation mechanism, keep access scoped to the requested operation, and never reveal, export, copy, or persist credential values. Reauthentication or other changes to authentication state still require explicit user authorization.

## Commands

```bash
swift build                            # Debug build
swift run Dahlia                       # Unsigned debug run; development profile
./scripts/run-dev.sh                   # Debug + codesign; preferred for full-feature testing; one development profile per worktree
./scripts/build-app.sh                 # Release configuration, development profile; do not launch production builds locally
swift test --experimental-maximum-parallelization-width 4 # Full test suite; matches CI
swift test --filter SummaryServiceTests # Example targeted suite
CI=true ./scripts/lint.sh              # Check SwiftFormat, SwiftLint, and architecture policy without modifying files
(cd apps/macos/pi-extension-tests && node --run test) # Pi extension and bundled Pi package tests (TypeScript)
```

Use `run-dev.sh` for local app launches. Never invoke `build-app.sh --production` directly or launch its production-profile app; the production flag is reserved for the notarization workflow.

`swift run Dahlia` is unsigned and cannot use the Data Protection Keychain. Use `./scripts/run-dev.sh` to verify Keychain or Touch ID behavior.

Stop an app only by the PID you captured when launching it; `run-dev.sh` `exec`s the app, so its PID is the app's. Never use `killall`, `pkill`, or a PID found by matching a name or path. The production build and every worktree's development build share the process name `Dahlia`, so this can stop the user's production app mid-recording or another worktree's app, and agent processes can match the repository path.

## Definition of Done

- The requested outcome and all applicable repository instructions are satisfied.
- Changes under `apps/macos/Sources/Dahlia/PiExtension/` pass the Pi extension tests in `apps/macos/pi-extension-tests`; add tests there, not to the Swift suite, for TypeScript behavior.
- Swift changes pass `swift build`, behavior changes pass targeted tests, and broader changes run `swift test --experimental-maximum-parallelization-width 4` when warranted. Swift source changes also pass `CI=true ./scripts/lint.sh`.
- Confirm from the test summary—not only exit code 0—that the intended tests actually ran.
- Changes to public behavior, settings, or schemas include the corresponding tests, localization, and documentation. When a documented contract or decision changes, rewrite or remove the affected text instead of appending a new account. Put the reason for the change in the commit message or pull request, not in the docs. Keep contracts such as allowlists, schemas, and required ordering current, but do not restate implementation details the code already records or add per-PR summaries.
- A user-reachable behavior change covers every surface it applies to. Decide each item below, and in the final report name the surfaces you changed and those you deliberately left out:
  - Clients: the macOS app, Private Web, and the Electron alpha, which share `packages/ui`.
  - Accounts: the Desktop app account and its provider accounts, and Server accounts on the Web and Server.
  - Entry points: menu commands, keyboard shortcuts, Settings, context menus, and other views that expose the same operation.
  - AI access: whether Local MCP (`dahlia-mcp`) or Server MCP needs the same capability. Route every transport through the same service method.
  - Reverse paths: each new way in has a way out and a visible state, such as cancel, undo, disable, or restore.
- A change to macOS app behavior, settings, defaults, UI names, or summary inputs, screenshot selection, or prompts also updates the
  bundled skills that describe it: `apps/macos/Sources/DahliaFoundation/Skills/dahlia-guide/references/` for how Dahlia works and
  how to use it, and the other skills in `Skills/` when a Local MCP tool or workflow they describe changes. A new or
  changed setting also updates `SettingsCatalog.swift` (AI may not change it unless it meets the
  [settings contract](docs/spec/desktop/settings.md)) and regenerates `dahlia-guide/references/settings.md`.
- Review the final diff against the applicable Code Review Rules for unintended changes and regressions.
- If a check cannot run, report the exact command, reason, and next verification step. Do not describe an unverified check as passing.
