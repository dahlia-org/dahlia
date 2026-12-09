# macOS tests

Each existing `Dahlia*Tests` target owns unit tests for its runtime module and may import that module and its dependencies. `DahliaUITests` also covers UI-to-MCP composition. `DahliaTests` owns executable composition, startup/shutdown, released-schema upgrades, and packaged-resource integration. It must contain at most 20% of regular target Swift files; shared support links do not count.

Reusable fixtures live in `Support/`. Each consumer includes an individual relative `Support-*.swift` symlink, so the fixture compiles against that consumer's dependencies without a new runtime or test target. Keep framework-specific extensions in separate support files. Do not add a higher-layer dependency just to reuse a fixture. Helpers using `@testable` import the library that owns the API.

Tests use temporary databases, settings suites, credentials, transports, and directories. Library tests resolve SwiftPM-built app resources through `ResourceLocator.testApplication` without importing executable composition; assertions about packaged app bundles remain in `DahliaTests`. `testFixtureURL` reads shared immutable fixtures from the checkout. Never substitute repository resources in a packaged-resource assertion.

Run commands from the repository root:

```sh
swift test --experimental-maximum-parallelization-width 4
swift test --filter DahliaFoundationTests
python3 apps/macos/scripts/test-architecture-policy.py
```

Use the testing conventions in [DahliaTests/AGENTS.md](DahliaTests/AGENTS.md) for all targets. Check the actual executed test count. Full-suite runs retain the same behavior coverage after relocation; moving a suite must not remove its cases or add dependencies on the user's live environment.
