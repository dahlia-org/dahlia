# DahliaUI Guide

This file applies to UI features, presentation stores, WebViews, and AppKit adapters under `DahliaUI`.

- Do not import GRDB, DahliaStorage, or an SDK owned by the app. Use the owning feature stores for persistence and app protocols for updates and diagnostics.
- Receive the app-owned Pi Runtime and ChatSessionEngine through initializers or the environment. Do not construct a second production runtime in UI code.
- Use typed `PreferenceKey<Value>` keys with `@Preference` and the injected PreferencesStore; keep existing storage keys, formats, and defaults. View models retain typed preference access, not raw UserDefaults. Keep legacy serializers and migration rules in the settings owner; a UserDefaults initializer argument may remain as an injection adapter.

## Reference Routing

- For current ownership and data flow, read [`Runtime Data Flow`](../../../../ARCHITECTURE.md#runtime-data-flow).
- For audio capture, recording, live subtitles, realtime/batch mode combinations, persistence timing, or stop order, read
  [`Audio and Transcription Data Flow`](../../../../docs/architecture/audio-transcription-data-flow.md).
- For recording, transcription, persistence, or queue changes, also read
  [`Reliability Scope`](../../../../ARCHITECTURE.md#reliability-scope) and
  [`Failure and Overload Policy`](../../../../ARCHITECTURE.md#failure-and-overload-policy).
- For UI, view-model, rendering, loading, or interaction work, read
  [`UI and Interaction Responsiveness`](../../../../ARCHITECTURE.md#ui-and-interaction-responsiveness) when the change can affect workload behavior.
- When fixing a documented architecture deviation, follow its target and completion criteria in the
  [`Remediation Plan`](../../../../ARCHITECTURE.md#remediation-plan).
- For the current contract of a theme or a change to an existing decision, start at the [`Spec index`](../../../../docs/spec/README.md) and read only the related specs.
- For telemetry, analytics, Sentry, or external diagnostics, read the [`Anonymous Telemetry Collection Policy`](../../../../docs/telemetry.md) before editing code.

## Safety Invariants

- `RecordingSessionController` owns capture, recognition, segmented recording, and batch-scheduling runtime resources.
- The capture callback path stays short, bounded, synchronous, and independent of MainActor. Do not add per-frame `Task` or actor hops.
- Finalized transcripts and translations use the durable persistence lane. UI rendering, observers, previews, and caches must not gate it.
- Audio frames, finalized data, and recording ranges are never silently dropped. Queue overflow or persistence failure must surface as failure.
- `TranscriptStore` is a bounded, reloadable UI projection. Complete-transcript consumers read SQLite off MainActor.
- Normal stop drains capture, recognition, the event pipeline, and persistence in the documented order.
- `RecordingStore` owns recording requests and stop coordination, not AVFoundation or Speech runtime resources. `MeetingDetailStore`, `BatchTranscriptionStore`, `SummaryWorkflowStore`, `ScreenshotCaptureStore`, and `MeetingNotesStore` own their feature state; views observe the feature they render.
- Feature code emits only typed `UsageTelemetryEvent` values. Never import a telemetry SDK outside its adapter, send content/free text/identifiers, or emit from per-frame, token, or segment paths.
- Telemetry is lossy projection work: never await delivery, add an app-owned retry or durable queue, or include it in recording and persistence drain order.

## Concurrency

- Isolate UI-exposed state, view models, and feature stores to `@MainActor`. Domain read/write stores are Sendable values; keep their database work off MainActor.
- Keep small, bounded, in-memory work synchronous. Do not add `async` or an actor only because an API might become expensive later.
- Move database, disk, network, synchronous OS queries, and input-sized decode or parsing work off MainActor through an owned service or worker.
- Actors own long-lived mutable runtimes and ordering. They are not dedicated threads or priority queues; do not serialize unrelated priority classes through one actor.
- User-initiated UI work takes precedence over prefetch and off-screen work. Show acknowledgement or a bounded partial result before waiting for heavy work.
- Cancel obsolete rebuildable UI work and reject stale completion results by identity or generation.
- Avoid new `@unchecked Sendable` conformances. When an Apple framework or delegate boundary requires one, confine it to a small adapter and document the mutable-state isolation in code.
- Use `@preconcurrency import` only at import boundaries that compensate for missing Sendable conformance in Apple frameworks. Do not use it to hide application data races.

Before adding a responsibility that does not fit the documented ownership boundaries, inspect similar components and avoid creating a duplicate coordinator,
store, repository, or global worker.

## Code Review Rules

Apply the safety and concurrency invariants above and the [Code Review Guide](../../../../docs/code-review.md).
Choose update-rate controls by semantics: debounce only when a quiet period is meaningful; use throttle or coalescing
for continuous progress and latest-wins for replaceable projections. Never drop or delay durable ingress to smooth UI updates.

## Implementation Conventions

- Use time-sortable `UUID.v7()` values for new table-row and domain-entity IDs.
- Use the shared styles in `../DahliaUI/DesignSystem/DahliaTypography.swift`: `.dahliaBody` for normal text, controls, and window headers (14 pt),
  `.dahliaHeadline` for bold body text, `.dahliaSectionHeader` for section names (12 pt), and `.dahliaSecondary` for metadata,
  badges, tags, chips, and hover help (12 pt). AppKit text and measurements use the matching `NSFont` styles. Use `.dahliaTitle`, `.dahliaTitle2`,
  `.dahliaTitle3`, and `.dahliaLargeTitle` for larger content titles. Manage sizes as offsets from the default 14 pt base with
  `DahliaTypography.size(offset:relativeTo:)`, including AppKit measurements; do not introduce independent absolute font sizes. The base follows the
  Appearance text size setting (`DahliaTypography.baseSize`, default 14 pt), so measure from the styles instead of assuming 14 pt. Do not add other size
  scales or font-size settings without product approval.
- Apply `.font(.dahliaBody)` directly to picker option text as well as its container; native menu pickers can otherwise render the selected title at the system default size.
- Add UI strings as computed properties in the feature-specific `../DahliaFoundation/L10n+*.swift` extension, then add the same key to both `../DahliaFoundation/Resources/ja.lproj` and `../DahliaFoundation/Resources/en.lproj`. Japanese is the primary localization.
- Settings screens use `Form` with `.formStyle(.grouped)`, `Section`, `LabeledContent`, and standard controls. Do not add custom cards, custom rows, or fixed-width control frames. Use `.toggleStyle(.dahliaSwitch)` for toggles (the app-accent switch with a round knob) and `.toggleStyle(.dahliaCheckbox)` for multiple selection. Buttons without their own style get `.dahlia()` from `.dahliaAppearance()`; give default actions `.dahlia(.primary)`. Do not use `.bordered` or `.borderedProminent`.

### Interaction Conventions

- Buttons and button-like controls must provide visible hover feedback. Use the existing button style or control pattern before adding a new one.
- The clickable hit area must match the full area that shows hover feedback, not only the icon or text glyph. For custom SwiftUI buttons,
  put the padded `frame` and `contentShape` inside the `Button` label; see `ChatIconButton` and `ScreenshotOverlayControlButton`.
- Present app-owned popup modal cards as an in-window modal overlay rather than a standard SwiftUI `.sheet`. Use `DahliaModalBackdrop`
  and a centered card, following `ProjectEditorPresentation` and `ProjectDeletionDialog`. Declare the modal with `.dahliaModal { }`, or
  `MainWindowNavigation.presentSettingsModal` when it must outlive the view that opens it; never with `.overlay`, whose backdrop covers
  only the view it is attached to. Modals render at the window root and read its environment.
- Clicking the backdrop outside an in-window modal card must invoke the same cancellation path as its Cancel or Close action. While an
  operation cannot safely be interrupted, keep both paths consistently disabled until cancellation is safe.

## Verification

- Run tests for the changed layer first. Recording-pipeline changes must cover start, stop, reconfiguration, per-source routing, and batch-persistence boundaries as applicable.
- For UI changes, run a debug build and, when practical, inspect the affected screen in normal, empty, error, and disabled states.
- For changes to UI projections, transcription-event routing, streaming chat rendering, or interactive image loading, also run
  `apps/macos/scripts/test-responsiveness.sh`. When a new suite pins a contract in
  [`UI and Interaction Responsiveness`](../../../../ARCHITECTURE.md#ui-and-interaction-responsiveness) or
  [`Conformance Status`](../../../../ARCHITECTURE.md#conformance-status), add it to that script.
