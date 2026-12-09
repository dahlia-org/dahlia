# DahliaUI Guide

This file applies to UI features, presentation stores, DesignSystem components, WebViews, and AppKit adapters under `apps/macos/Sources/DahliaUI/`. The parent `apps/macos/Sources/AGENTS.md` and [`Desktop Architecture`](../../../../docs/architecture/desktop-architecture.md) also apply.

## Boundaries and Structure

- Do not import `GRDB`, `GRDBSQLite`, `DahliaStorage`, or executable-owned SDKs (`Sentry`, `TelemetryDeck`, `Sparkle`). Use the owning feature stores for persistence and app protocols for updates and diagnostics.
- Organize every file under `Features/`, `DesignSystem/`, or `Composition/`. Do not create horizontal top-level `Views/`, `ViewModels/`, `Models/`, or `Services/` folders or keep pure non-UI logic here.
- Receive the app-owned Pi Runtime, `ChatSessionEngine`, feature stores, `ResourceLocator`, and typed presentation scopes through initializers or the environment. Do not construct a second production runtime in UI code.
- Use `@Observable` and keep state narrow so SwiftUI re-evaluation stays local (`RecordingStore` stays separate from `MeetingDetailStore`, `BatchTranscriptionStore`, `SummaryWorkflowStore`, `ScreenshotCaptureStore`, and `MeetingNotesStore`; chat separates `ChatComposerState`, `ChatTimelineState`, `ChatTurnControlState`, `ChatApprovalState`, and `ChatSessionController`).
- Use typed `PreferenceKey<Value>` keys with `@Preference` and the injected `PreferencesStore`; keep existing storage keys, formats, and defaults. View models retain typed `PreferencesAccess`, never raw `UserDefaults`.
- Build all WebView surfaces through `DesignSystem/DahliaWebSurfaceHost` and validate inbound messages with `WebSurfaceMessage`. Keep `MainWindowNavigation` free of `AnyView`.

## Implementation Conventions

- Use the shared styles in `DesignSystem/DahliaTypography.swift`: `.dahliaBody` for normal text, controls, and window headers (14 pt),
  `.dahliaHeadline` for bold body text, `.dahliaSectionHeader` for section names (12 pt), and `.dahliaSecondary` for metadata,
  badges, tags, chips, and hover help (12 pt). AppKit text and measurements use the matching `NSFont` styles. Use `.dahliaTitle`, `.dahliaTitle2`,
  `.dahliaTitle3`, and `.dahliaLargeTitle` for larger content titles. Manage sizes as offsets from the default 14 pt base with
  `DahliaTypography.size(offset:relativeTo:)`, including AppKit measurements; do not introduce independent absolute font sizes. The base follows the
  Appearance text size setting (`DahliaTypography.baseSize`, default 14 pt), so measure from the styles instead of assuming 14 pt. Do not add other size
  scales or font-size settings without product approval.
- Apply `.font(.dahliaBody)` directly to picker option text as well as its container; native menu pickers can otherwise render the selected title at the system default size.
- Settings screens use `Form` with `.formStyle(.grouped)`, `Section`, `LabeledContent`, and standard controls. Do not add custom cards, custom rows, or fixed-width control frames. Use `.toggleStyle(.dahliaSwitch)` for toggles (the app-accent switch with a round knob) and `.toggleStyle(.dahliaCheckbox)` for multiple selection. Buttons without their own style get `.dahlia()` from `.dahliaAppearance()`; give default actions `.dahlia(.primary)`. Do not use `.bordered` or `.borderedProminent`.

## Interaction Conventions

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

- Run `swift test --filter DahliaUITests` for UI changes, plus `apps/macos/scripts/test-responsiveness.sh` when changing projections, streaming chat rendering, or interactive image loading.
- Run a debug build and, when practical, inspect the affected screen in normal, empty, error, and disabled states.
