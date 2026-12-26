# Dahlia Repository Guide

## Goal

Dahlia is a macOS app that captures microphone and system audio simultaneously, transcribes it in real time with the Apple Speech framework, and can optionally generate LLM summaries.

Complete the requested outcome while preserving recording and transcription quality, user data, and behavior that the request does not explicitly change.

Only the Swift macOS app (`apps/macos`) is generally available. The Electrobun app is a prototype. Server and Private Web are retired ([Release stages](PRODUCT.md#リリース段階)).

Default app changes to Electrobun (`apps/desktop`), including its native helpers when needed. The Swift app (`apps/macos`) is under code freeze. Change the Swift app or its behavior only when the user explicitly requests or approves a Swift app change.

## Instruction Scope

This file applies to the entire repository. Before editing or reviewing a file, read and follow each `AGENTS.md` from the repository root through its directory.

| Scope | Additional guidance |
| --- | --- |
| `apps/macos/Sources/` | Desktop module boundaries, safety invariants, concurrency, and review rules: `apps/macos/Sources/AGENTS.md` |
| `apps/macos/Sources/Dahlia/` | Executable composition root, lifecycle, SDK adapters, and PiExtension: `apps/macos/Sources/Dahlia/AGENTS.md` |
| `apps/macos/Sources/DahliaStorage/` | GRDB, records, and released-user migrations: `apps/macos/Sources/DahliaStorage/AGENTS.md` |
| `apps/macos/Sources/DahliaUI/` | Presentation, SwiftUI features, DesignSystem, and WebViews: `apps/macos/Sources/DahliaUI/AGENTS.md` |
| `apps/macos/Tests/` | Layer test placement, isolation, and verification: `apps/macos/Tests/AGENTS.md` |
| `apps/macos/scripts/` | SwiftPM build, signing, notarization, and lint implementations |
| `packages/ui/` | Shared Web UI, browser data layer, and Documents core: `packages/ui/AGENTS.md` |
| `scripts/` | Root compatibility entrypoints for desktop tooling |

`CLAUDE.md` imports the `AGENTS.md` in the same directory with `@AGENTS.md`. Do not maintain duplicate content.

## Documentation Router

Use progressive disclosure: read the scoped `AGENTS.md` first, then open only the references required by the task.

| Task | Additional reference |
| --- | --- |
| Maintaining AGENTS.md or CLAUDE.md | [Agent instructions](docs/agent-instructions.md) |
| Documentation navigation, ownership, or cleanup | [`Documentation index`](docs/README.md) |
| Whether to build something, its product scope, or how AI and the user divide the work | [`PRODUCT.md`](PRODUCT.md), then the [`Tenets`](PRODUCT.md#tenets) that the change touches |
| Designing Desktop analysis features or changing how Agent outputs are stored | Before adding a schema or dedicated UI, apply [T6](PRODUCT.md#t6-desktop-の業務固有の分析は-agent-テンプレートとスキルで提供する), identify the [data layer](ARCHITECTURE.md#desktop-agent-artifacts), and follow the [Agent file contract](docs/spec/desktop/agent-artifacts.md). |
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

Keep detailed architecture in the linked references. Include short safety invariants here when omitting them could cause data loss.

If a proposed change conflicts with a product tenet, report the conflict. Changing the tenet requires explicit user approval. Record the approval date with the tenet.

## Glossary

Use these terms in code, docs, and reports.

- **App account**: the macOS app's one account, keyed `local` (`AppAccount.key`) in settings and rows. There is no account switching.
- **Provider account**: a sign-in the app account uses for capabilities (model, MCP, calendar, storage): Databricks connections and Google in `provider_accounts`, plus the ChatGPT and Anthropic subscriptions that Pi holds.
- **Dahlia account**: a sign-in to a Dahlia Server on the Web. The Desktop has no Dahlia account sign-in and uses no Server API; `provider_accounts` rows of kind `dahlia` from earlier versions stay in the database unused.
- **Workspace** (formerly *Vault*): the container of Projects, Meetings, and files. Desktop Workspaces belong to no account.
- **Project**: a database record in one Workspace, either a root or a subproject one level below it. Directories are derived Summary export destinations and never define Project identity or hierarchy.
- **Meeting**: the record users browse; it collects recordings, the transcript, the Summary, Notes, and screenshots.
- **Recording session**: one capture run within a Meeting. It fixes its processing location and settings when recording starts.
- **Processing location**: `local` uses Apple Speech and the installed Pi on the Mac; `remote` is a legacy value.
- **Finalized transcript**: transcript segments durably saved in SQLite. Previews and live captions are not finalized.
- **Projection**: display or derived data rebuilt from a durable source of truth, such as `TranscriptStore`, live captions, or the search index. Projections may be bounded, coalesced, or discarded under load.
- **Agent**: a persona the user names on the Desktop (the bots of Orca), with its home in `~/Dahlia/agents/<folder>`, one current Thread, event sources, an inbox, and Tasks. Its `SOUL.md` decides what it does. Pi, the runtime every agent shares, keeps its sign-ins, settings, and skills in `~/.dahlia/pi`.
- **Thread**: a persistent desktop AI conversation owned by the app account. Its append-only **Items** are stored separately from Pi's runtime session file; Databricks calls the corresponding conversation a session.
- **Document**: a collaborative Yjs document in a Workspace. A Meeting's Notes are its `notes` Document. The Summary is not a Document yet, even though the schema reserves a `summary` kind.

## Engineering Constraints

- Never share Dahlia code between the Swift app and Electrobun, including native helpers, UI, and Pi extensions. Keep each app independently buildable. Do not link their implementations through imports, symlinks, common packages, or shared build outputs. Follow the [dependency boundaries](docs/spec/monorepo/dependencies.md).
- Build the macOS app with Swift 6.2, SwiftUI, macOS 26+, Swift 6 strict concurrency, and SwiftPM only. Do not generate an Xcode project.
- Check [Package.swift](Package.swift) for runtime dependencies and vendored targets and [BuildTools](apps/macos/BuildTools/Package.swift) for SwiftFormat.
- Keep Pi external to the app bundle. Follow the [Pi runtime contract](docs/spec/desktop/pi-runtime.md) for PATH discovery and opt-in managed installation with pinned, SHA-256-verified Bun.
- [Shared UI](packages/ui/AGENTS.md) owns the sources and dependencies for the Swift app's bundled Documents, chat, and Canvas assets. Check the [approved dependencies](docs/spec/shared/documents.md). Regenerate with `bun run --cwd packages/ui documents:build` and include `Resources/Documents/DOCUMENT-LICENSES.txt`.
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
- If an approach fails, try another within scope. Ask before substituting a different outcome or when a missing decision materially affects correctness, safety, or scope. Pause only the dependent work until the user answers. A timeout, default, or recommendation never grants approval.
- When a requested GitHub operation requires GitHub CLI access to existing authentication credentials, agents may run the necessary `gh` commands outside the sandbox without additional confirmation. Use the environment's supported escalation mechanism, keep access scoped to the requested operation, and never reveal, export, copy, or persist credential values. Reauthentication or other changes to authentication state still require explicit user authorization.

## Commands

For Electrobun and its helpers, follow [Desktop development and checks](apps/desktop/README.md).

### Swift app

```bash
swift build                            # Debug build
./scripts/run-dev.sh                   # Debug + codesign; preferred for full-feature testing; one development profile per worktree
./scripts/build-app.sh                 # Release configuration, development profile; do not launch production builds locally
swift test --experimental-maximum-parallelization-width 4 # Full test suite; matches CI
swift test --filter SummaryServiceTests # Example targeted suite
CI=true ./scripts/lint.sh              # Check SwiftFormat, SwiftLint, and architecture policy without modifying files
(cd apps/macos/pi-extension-tests && bun run check) # Pi extension and bundled Pi package tests (TypeScript)
```

Use `run-dev.sh` for local app launches. Never invoke `build-app.sh --production` directly or launch its production-profile app; the production flag is reserved for the notarization workflow.

`swift run Dahlia` is unsigned and cannot use the Data Protection Keychain. Use `./scripts/run-dev.sh` to verify Keychain or Touch ID behavior.

Stop an app only by the PID you captured when launching it; `run-dev.sh` `exec`s the app, so its PID is the app's. Never use `killall`, `pkill`, or a PID found by matching a name or path. The production build and every worktree's development build share the process name `Dahlia`, so this can stop the user's production app mid-recording or another worktree's app, and agent processes can match the repository path.

## Definition of Done

- Verify the requested outcome using the checks for each affected scope.
- Changes under `apps/macos/Sources/Dahlia/PiExtension/` pass the Pi extension tests in `apps/macos/pi-extension-tests`; add tests there, not to the Swift suite, for TypeScript behavior.
- Swift app changes pass `swift build`, behavior changes pass targeted tests, and broader changes run `swift test --experimental-maximum-parallelization-width 4` when warranted. Swift source changes also pass `CI=true ./scripts/lint.sh`.
- Confirm from the test summary—not only exit code 0—that the intended tests actually ran.
- Changes to public behavior, settings, or schemas include the corresponding tests, localization, and documentation. When a documented contract or decision changes, rewrite or remove the affected text instead of appending a new account. Put the reason for the change in the commit message or pull request, not in the docs. Keep contracts such as allowlists, schemas, and required ordering current, but do not restate implementation details the code already records or add per-PR summaries.
- A user-reachable behavior change covers every surface it applies to. Decide each item below, and in the final report name the surfaces you changed and those you deliberately left out:
  - Clients: cover the requested app and its bundled assets. Verify the other app remains independent and unaffected.
  - Accounts: the Desktop app account and its provider accounts.
  - Entry points: menu commands, keyboard shortcuts, Settings, context menus, and other views that expose the same operation.
  - AI access: whether Local MCP (`dahlia-mcp`) needs the same capability. Route every transport through the same service method.
  - Reverse paths: each new way in has a way out and a visible state, such as cancel, undo, disable, or restore.
- A change to Swift app behavior, settings, defaults, UI names, or summary inputs, screenshot selection, or prompts also updates the
  bundled skills that describe it: `apps/macos/Sources/DahliaFoundation/Skills/dahlia-guide/references/` for how Dahlia works and
  how to use it, and the other skills in `Skills/` when a Local MCP tool or workflow they describe changes. A new or
  changed setting also updates `SettingsCatalog.swift` (AI may not change it unless it meets the
  [settings contract](docs/spec/desktop/settings.md)) and regenerates `dahlia-guide/references/settings.md`.
- Review the final diff against the applicable Code Review Rules for unintended changes and regressions.
- If a check cannot run, report the exact command, reason, and next verification step. Do not describe an unverified check as passing.
