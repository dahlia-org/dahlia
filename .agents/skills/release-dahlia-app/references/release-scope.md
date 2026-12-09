# Release Scope

1. Find the latest published GitHub Release tag and inspect every change from that tag through `HEAD`. Ignore later local or remote tags that are not published releases. If no release exists, inspect all reachable release-relevant history.
2. Include only changes that affect the `Dahlia` executable or its installed bundle:
   - Include `apps/macos/Sources/Dahlia`, app resources, and packaging behavior visible to app users.
   - Include shared-target changes only when the `Dahlia` target actually uses the changed behavior.
   - Exclude helper-only changes in `DahliaMCP` / `DahliaMCPServerLib`, tests, CI, developer tooling, and docs unless the same change materially affects the app. Evaluate `DahliaFoundation`, `DahliaStorage`, and `DahliaDomain` as app changes when their shared behavior affects the app.
3. Determine one version increment from the complete release range. Apply [Desktop Release Versioning](../../../../docs/desktop-release-versioning.md); never infer a major version.
4. Stop if a GitHub Release already exists for the target version. An existing target tag at `HEAD` is not the comparison base when that release is still unpublished.
5. Update both version keys in `Resources/Info.plist` only during release preparation.
6. If the release range registers new database migrations, append their identifiers in registration order to `shippedMigrationIdentifiers` in `apps/macos/Tests/DahliaTests/ReleaseSchemaMigrationTests.swift` and update the release version in its comment.
