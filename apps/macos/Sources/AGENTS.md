# apps/macos/Sources Guide

This file applies to all Swift targets under `apps/macos/Sources/`. Before editing `Dahlia/`, `DahliaStorage/`, or `DahliaUI/`, also read that target's `AGENTS.md`.

## Reference Routing

- For module boundaries, layer topology, DI, ownership rules, and CI architecture checks, read
  [`Desktop Architecture`](../../../docs/architecture/desktop-architecture.md).
- For cross-runtime ownership and data flow, read [`Runtime Data Flow`](../../../ARCHITECTURE.md#runtime-data-flow).
- For audio capture, recording, live subtitles, realtime/batch mode combinations, persistence timing, or stop order, read
  [`Audio and Transcription Data Flow`](../../../docs/architecture/audio-transcription-data-flow.md).
- For recording, transcription, persistence, or queue changes, also read
  [`Reliability Scope`](../../../ARCHITECTURE.md#reliability-scope) and
  [`Failure and Overload Policy`](../../../ARCHITECTURE.md#failure-and-overload-policy).
- For UI, view-model, rendering, loading, or interaction work, read
  [`UI and Interaction Responsiveness`](../../../ARCHITECTURE.md#ui-and-interaction-responsiveness) when the change can affect workload behavior.
- For the current contract of a theme or a change to an existing decision, start at the [`Spec index`](../../../docs/spec/README.md) and read only the related specs.
- For telemetry, analytics, Sentry, or external diagnostics, read the [`Anonymous Telemetry Collection Policy`](../../../docs/telemetry.md) before editing code.

## Architecture Boundaries

- Keep the existing 14 SwiftPM targets and 2 resource bundles (`Dahlia_Dahlia.bundle` and `Dahlia_DahliaFoundation.bundle`). Do not add intermediate targets, compatibility facades (`MeetingRepository`, `*+AppDataStore`), or service locators.
- Respect the module DAG and import bans enforced by `apps/macos/scripts/check-architecture.py`:
  - `DahliaCapture` has zero dependency on DB, UI, AI, or network.
  - Foundation, Storage, Capture, Domain, RecordingWorkflow, ProviderAccounts, Calendar, AI, and the search benchmark never import `SwiftUI` or `AppKit`. `DahliaMCPServerLib` uses `AppKit` / `WebKit` for Canvas and Slides image rendering; it never imports `SwiftUI`, `GRDB`, `DahliaStorage`, `DahliaAI`, `DahliaCapture`, or `DahliaCalendar`. `DahliaAI` never imports `DahliaCapture`.
  - Place `DahliaDomain` code in a feature subdirectory (no top-level `.swift` files). Place `DahliaUI` code only under `Features/`, `DesignSystem/`, or `Composition/`.
- Inject `ReadDatabase` / `WriteDatabase` into feature stores, `ResourceLocator` from executables into lower layers, and typed `PreferencesStore` / `PreferencesAccess` for settings. Keep raw `UserDefaults` API calls in `DahliaFoundation/Platform/` (and frozen migrations), `NotificationCenter` at OS/inter-process boundaries, and `static let shared` off feature services.
- Extract responsibilities into focused types instead of splitting one growing type across `+Part*.swift` extensions to stay under file-length limits. Prefer `internal` for new or moved declarations and expose only the boundary API.

## Safety Invariants

- `RecordingSessionController` owns capture, recognition, segmented recording, and batch-scheduling runtime resources.
- The capture callback path stays short, bounded, synchronous, and independent of MainActor. Do not add per-frame `Task` or actor hops.
- Finalized transcripts and translations use the durable persistence lane. UI rendering, observers, previews, and caches must not gate it.
- Audio frames, finalized data, and recording ranges are never silently dropped. Queue overflow or persistence failure must surface as failure.
- `TranscriptStore` is a bounded, reloadable UI projection. Complete-transcript consumers read SQLite off MainActor.
- Normal stop drains capture, recognition, the event pipeline, and persistence in the documented order.
- Parent deletion of audio-bearing Meetings, Workspaces, or Projects goes through `RecordingAudioDeletion`: persist cleanup intent while holding leases, commit DB with originals in place, then clean up only after verifying volume/file/ancestry identity.
- Feature code emits only typed `UsageTelemetryEvent` values. Never import a telemetry SDK outside its adapter, send content/free text/identifiers, or emit from per-frame, token, or segment paths.
- Telemetry is lossy projection work: never await delivery, add an app-owned retry or durable queue, or include it in recording and persistence drain order.

## Concurrency

- Isolate UI-exposed state, view models, and feature stores to `@MainActor`. Domain and feature persistence stores are Sendable values; keep their database work off MainActor.
- Keep small, bounded, in-memory work synchronous. Do not add `async` or an actor only because an API might become expensive later.
- Move database, disk, network, synchronous OS queries, and input-sized decode or parsing work off MainActor through an owned service or worker. Never add `Task.detached` in sources.
- Actors own long-lived mutable runtimes and ordering. They are not dedicated threads or priority queues; do not serialize unrelated priority classes through one actor.
- User-initiated UI work takes precedence over prefetch and off-screen work. Show acknowledgement or a bounded partial result before waiting for heavy work.
- Cancel obsolete rebuildable UI work and reject stale completion results by identity or generation.
- Avoid new `@unchecked Sendable` conformances. When an Apple framework or delegate boundary requires one, confine it to a small adapter and document the mutable-state isolation in code.
- Use `@preconcurrency import` only at import boundaries that compensate for missing Sendable conformance in Apple frameworks. Do not use it to hide application data races.

Before adding a responsibility that does not fit the documented ownership boundaries, inspect similar components and avoid creating a duplicate coordinator, store, repository, or global worker.

## Code Review Rules

Apply the architecture, safety, and concurrency invariants above and the [Code Review Guide](../../../docs/code-review.md).
Choose update-rate controls by semantics: debounce only when a quiet period is meaningful; use throttle or coalescing
for continuous progress and latest-wins for replaceable projections. Never drop or delay durable ingress to smooth UI updates.
Do not widen `architecture-allowlist.json`, `architecture-cluster-limits.json`, or `IMPORT_EXCEPTIONS` instead of fixing the underlying boundary violation.

## Shared Conventions

- Use time-sortable `UUID.v7()` values for new table-row and domain-entity IDs.
- Add UI strings as computed properties in the feature-specific `DahliaFoundation/L10n+*.swift` extension, then add the same key to both `DahliaFoundation/Resources/ja.lproj` and `DahliaFoundation/Resources/en.lproj`. Japanese is the primary localization.

## Verification

- Run tests for the changed layer first (`swift test --filter <LayerTests>`), then `CI=true ./scripts/lint.sh` (which runs SwiftFormat, SwiftLint, and `check-architecture.py`).
- Recording-pipeline changes must cover start, stop, reconfiguration, per-source routing, and batch-persistence boundaries as applicable.
- For changes to UI projections, transcription-event routing, streaming chat rendering, or interactive image loading, also run
  `apps/macos/scripts/test-responsiveness.sh`. When a new suite pins a contract in
  [`UI and Interaction Responsiveness`](../../../ARCHITECTURE.md#ui-and-interaction-responsiveness) or
  [`Conformance Status`](../../../ARCHITECTURE.md#conformance-status), add it to that script.
