# apps/macos/Sources/Dahlia Executable Guide

This file applies to the `Dahlia` executable target (`apps/macos/Sources/Dahlia/`). The parent `apps/macos/Sources/AGENTS.md` and [`Desktop Architecture`](../../../../docs/architecture/desktop-architecture.md) also apply.

## Composition Root Responsibilities

- `Dahlia` owns process startup (`AppBootstrap`, `PreparedAppDatabase`), the single dependency graph (`AppContainer`, `AppRuntimeComposition`, `AppProviderComposition`), lifecycle and quit coordination (`AppLifecycleCoordinator`, `ShutdownCoordinator`), `ResourceLocator` resolution (`ApplicationResources`), `DahliaImageBrokerServer`, and external SDK adapters (Sentry, TelemetryDeck, Sparkle, OTel).
- Keep feature UI in `DahliaUI`, persistence and migrations in `DahliaStorage` / Layer 2 feature stores, and pure domain or engine logic in Layer 2 targets. Do not import `GRDB`, `GRDBSQLite`, `DahliaStorage`, or `DahliaAEC3` here.
- Construct long-lived runtimes (Databricks OAuth, Pi Runtime / Chat, `ProviderAccountDirectory`, `ScreenshotContentProvider`, feature stores) once in `AppContainer` and inject typed presentation scopes (`RuntimePresentationScope`, `CalendarPresentationScope`, `RecordingPresentationScope`, `NavigationPresentationScope`) into scenes and detached windows. Do not expose a service locator or recreate `static let shared` on feature services.
- Keep durable database preparation (`PreparedAppDatabase`) independent of `DahliaUI`. Complete restore, DB preparation, and single-account migration off MainActor before publishing `AppContainer`; queue incoming OS links and notification actions until ready.
- In `ShutdownCoordinator`, drain Document saves, in-flight startup sync, recording/persistence, image broker requests, housekeeping timers, and background image conversion before stopping services and Pi.
- `CheckForUpdatesViewModel.swift` is the only approved `Combine` exception (Sparkle KVO). Do not introduce `Combine` elsewhere.

## Bundled Pi Extension & Agent Skills

- Changes under `PiExtension/` must pass `(cd apps/macos/pi-extension-tests && node --run test)`. Keep Swift and TypeScript bridge method contracts synchronized.
- Keep the executable bundle resources (`Resources/`, `AgentSkills/`, `PiExtension/`) resolved through `ApplicationResources` / `ResourceLocator` and passed down to lower layers. Verify bundle and helper changes with `python3 apps/macos/scripts/test-packaged-mcp.py Dahlia.app` and `python3 apps/macos/scripts/test-run-dev.py`.
