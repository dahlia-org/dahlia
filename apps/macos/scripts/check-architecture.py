#!/usr/bin/env python3
"""Prevent new layer violations while the existing architecture is migrated."""

import json
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[3]
BASELINE = Path(__file__).with_name("architecture-allowlist.json")
CLUSTER_LIMITS = Path(__file__).with_name("architecture-cluster-limits.json")
DEFAULT_CLUSTER_LIMIT = 1200
RULES = {
    "domain-notifications": (re.compile(r"\bNotificationCenter\b|\bNotification\s*\.\s*Name\b|\bMainActorNotificationObservation\b"),
                             "publish domain changes through the injected owner's event source"),
    "raw-preferences": (re.compile(r"\.(?:string|bool|integer|double|float|object|data|array|stringArray|dictionary|url)\s*\(\s*forKey\s*:|"
                                    r"\.removeObject\s*\(\s*forKey\s*:|\.dictionaryRepresentation\s*\(|"
                                    r"\.set\s*\([^\n]*\bforKey\s*:|\bwithDefaults\b"),
                        "use typed PreferencesAccess keys; raw defaults belong to the platform adapter"),
    "meeting-repository": (re.compile(r"\bMeetingRepository\b"),
                           "call feature stores instead of recreating the compatibility facade"),
    "app-data-store": (re.compile(r"\bAppDataStore\b"),
                       "use ReadDatabase / WriteDatabase directly in feature stores"),
    "app-resource-discovery": (re.compile(r"\bBundle\s*\.\s*appModule\b|Dahlia_Dahlia\.bundle"),
                               "receive app resources from the executable through ResourceLocator"),
    "navigation-view": (re.compile(r"\bAnyView\b"),
                        "retain typed destinations in window navigation; construct views at the host"),
    "app-storage": (re.compile(r"@AppStorage\b"),
                    "route preference bindings through PreferencesStore"),
    "default-preferences": (re.compile(r"\bUserDefaults\s*\.\s*standard\b|\bUserDefaults\s*\(|"
                                       r"\bUserDefaults\??\s*=\s*\.standard\b"),
                            "inject preferences; resolve UserDefaults only at the preference boundary"),
    "viewmodel-defaults": (re.compile(r"\b(?:let|var)\s+\w+\s*:\s*UserDefaults\b"),
                           "retain typed preferences instead of raw UserDefaults in view models"),
    "view-grdb": (re.compile(r"^\s*(?:(?:@\w+|public|package|internal|fileprivate|private)\s+)*import\s+(?:(?:class|enum|func|let|protocol|struct|typealias|var)\s+)?GRDB\b", re.MULTILINE),
                  "route UI persistence through a domain store"),
    "shared": (re.compile(r"\bstatic\s+(?:let|var)\s+shared\b"),
               "inject an owned instance instead of a singleton"),
    "observation": (re.compile(r"\bObservableObject\b|@Published\b"),
                    "use @Observable and observe only the state a view needs"),
}


MODULE_DEPENDENCIES = {
    "Dahlia": {"DahliaUI", "DahliaFoundation", "DahliaDomain", "DahliaCapture", "DahliaRecordingWorkflow",
               "DahliaAI", "DahliaCalendar", "DahliaProviderAccounts", "DahliaMCPServerLib"},
    "DahliaUI": {"DahliaFoundation", "DahliaDomain", "DahliaCapture", "DahliaRecordingWorkflow",
                 "DahliaAI", "DahliaCalendar", "DahliaProviderAccounts", "DahliaWebSupport"},
    "DahliaFoundation": set(),
    "DahliaStorage": {"DahliaFoundation", "DahliaLindera"},
    "DahliaCapture": {"DahliaFoundation", "DahliaAEC3"},
    "DahliaRecordingWorkflow": {"DahliaCapture", "DahliaDomain", "DahliaFoundation", "DahliaStorage"},
    "DahliaDomain": {"DahliaFoundation", "DahliaStorage"},
    "DahliaProviderAccounts": {"DahliaDomain", "DahliaFoundation", "DahliaStorage"},
    "DahliaCalendar": {"DahliaDomain", "DahliaFoundation", "DahliaProviderAccounts", "DahliaStorage"},
    "DahliaAI": {"DahliaDomain", "DahliaFoundation", "DahliaProviderAccounts", "DahliaStorage"},
    "DahliaMCPServerLib": {"DahliaFoundation", "DahliaDomain", "DahliaWebSupport"},
    "DahliaWebSupport": set(),
    "DahliaSearchRankingBenchmark": {"DahliaDomain", "DahliaStorage"},
}
FORBIDDEN_IMPORTS = {
    "Dahlia": {"GRDB", "GRDBSQLite", "DahliaStorage", "DahliaAEC3"},
    "DahliaUI": {"GRDB", "GRDBSQLite", "DahliaStorage", "Sentry", "TelemetryDeck", "Sparkle"},
    "DahliaFoundation": {"GRDB", "GRDBSQLite", "SwiftUI", "AppKit", "Network", "AVFoundation", "Speech", "WhisperKit"},
    "DahliaCapture": {"GRDB", "GRDBSQLite", "SwiftUI", "AppKit", "Sentry", "TelemetryDeck", "Sparkle"},
    "DahliaRecordingWorkflow": {"GRDBSQLite", "SwiftUI", "AppKit", "Sentry", "TelemetryDeck", "Sparkle"},
    "DahliaStorage": {"SwiftUI", "AppKit", "Network", "WhisperKit", "Sentry", "TelemetryDeck", "Sparkle"},
    "DahliaDomain": {"SwiftUI", "AppKit", "Network", "WhisperKit", "Sentry", "TelemetryDeck", "Sparkle"},
    "DahliaProviderAccounts": {"AppKit", "SwiftUI", "GRDBSQLite", "WhisperKit", "Sentry", "TelemetryDeck", "Sparkle"},
    "DahliaAI": {"GRDBSQLite", "SwiftUI", "AppKit", "DahliaCapture", "Sentry", "TelemetryDeck", "Sparkle"},
    "DahliaCalendar": {"AppKit", "Combine", "GRDBSQLite", "SwiftUI", "WhisperKit", "Sentry", "TelemetryDeck", "Sparkle"},
    "DahliaWebSupport": {"GRDB", "GRDBSQLite", "DahliaStorage", "SwiftUI", "Sentry", "TelemetryDeck", "Sparkle"},
    "DahliaMCPServerLib": {"GRDB", "GRDBSQLite", "DahliaStorage", "SwiftUI", "Sentry", "TelemetryDeck", "Sparkle"},
    "DahliaSearchRankingBenchmark": {"AppKit", "SwiftUI", "Sentry", "TelemetryDeck", "Sparkle"},
}
# Combine is reserved for Sparkle's KVO boundary.
for forbidden in FORBIDDEN_IMPORTS.values():
    forbidden.add("Combine")

PRODUCT_DEPENDENCIES = {
    "Dahlia": {"Sentry", "TelemetryDeck", "Sparkle"},
    "DahliaFoundation": {"libwebp"},
    "DahliaStorage": {"GRDB", "GRDBSQLite"},
    "DahliaDomain": {"GRDB", "GRDBSQLite"},
    "DahliaRecordingWorkflow": {"GRDB"},
    "DahliaProviderAccounts": {"GRDB"},
    "DahliaAI": {"GRDB"},
    "DahliaCalendar": {"GRDB"},
    "DahliaCapture": {"WhisperKit"},
    "DahliaSearchRankingBenchmark": {"GRDB"},
}
SOURCE_DIRECTORIES = {"DahliaSearchRankingBenchmark": "Tools/SearchRankingBenchmark"}
# Framework exceptions are limited to native adapters that cannot use the Observation framework.
IMPORT_EXCEPTIONS = {
    "Combine": {
        "apps/macos/Sources/Dahlia/ViewModels/CheckForUpdatesViewModel.swift",
    },
    "AppKit": set(),
}
IMPORT = re.compile(r"^\s*(?:(?:@\w+|public|package|internal|fileprivate|private)\s+)*import\s+"
                    r"(?:(?:class|enum|func|let|protocol|struct|typealias|var)\s+)?(\w+)", re.MULTILINE)


def target_violations(root):
    manifest = root / "Package.swift"
    if not manifest.exists():
        return
    # Runtime dependency arrays contain literal target names and PackageDescription.product calls.
    # Check the manifest as well as imports: an unused dependency still weakens the compiler boundary.
    targets = re.finditer(
        r'\.(?:target|executableTarget)\(\s*name:\s*"([^"]+)"\s*,\s*dependencies:\s*\[([^\]]*)\]',
        manifest.read_text(), re.DOTALL)
    for match in targets:
        target, declaration = match.groups()
        if target not in MODULE_DEPENDENCIES:
            continue
        products = set(re.findall(r'\.product\(\s*name:\s*"([^"]+)"[^)]*\)', declaration))
        local_names = re.sub(r'\.product\([^)]*\)', '', declaration)
        dependencies = set(re.findall(r'"([^"]+)"', local_names))
        for dependency in sorted(dependencies - MODULE_DEPENDENCIES[target]):
            yield f"Package.swift: {target} must not depend on {dependency}"
        for product in sorted(products - PRODUCT_DEPENDENCIES.get(target, set())):
            yield f"Package.swift: {target} must not depend on product {product}"


def module_violations(root):
    # Swift can import transitively visible modules; keep those from bypassing the target DAG.
    for target, dependencies in MODULE_DEPENDENCIES.items():
        directory = SOURCE_DIRECTORIES.get(target, f"apps/macos/Sources/{target}")
        for path in sorted((root / directory).rglob("*.swift")):
            for imported in sorted(set(IMPORT.findall(path.read_text()))):
                if ((imported.startswith("Dahlia") and imported not in dependencies)
                        or (imported in FORBIDDEN_IMPORTS[target]
                            and path.relative_to(root).as_posix() not in IMPORT_EXCEPTIONS.get(imported, set()))):
                    yield f"{path.relative_to(root)}: {target} must not import {imported}"


def test_allowed_modules(target):
    owner = target.removesuffix("Tests")
    if owner == "DahliaMCPServer":
        owner = "DahliaMCPServerLib"
    allowed = {owner}
    if owner == "DahliaUI":
        allowed.add("DahliaMCPServerLib")  # UI-to-MCP integration fixtures.
    pending = list(allowed)
    while pending:
        for dependency in MODULE_DEPENDENCIES.get(pending.pop(), set()) - allowed:
            allowed.add(dependency)
            pending.append(dependency)
    return allowed


def test_layer_violations(root):
    """Unit suites may import their owner and its dependencies, never the executable."""
    tests = root / "apps/macos/Tests"
    for directory in sorted(tests.glob("Dahlia*Tests")):
        if directory.name == "DahliaTests":
            continue
        allowed = test_allowed_modules(directory.name)
        for path in sorted(directory.rglob("*.swift")):
            for imported in sorted(set(IMPORT.findall(path.read_text()))):
                if imported.startswith("Dahlia") and imported not in allowed:
                    yield f"{path.relative_to(root)}: {directory.name} must not import {imported}"
    manifest = root / "Package.swift"
    if manifest.exists():
        for target, declaration in re.findall(
                r'\.testTarget\(\s*name:\s*"([^"]+)"\s*,\s*dependencies:\s*\[([^\]]*)\]',
                manifest.read_text(), re.DOTALL):
            if target == "DahliaTests":
                continue
            local_names = re.sub(r'\.product\([^)]*\)', '', declaration)
            for dependency in sorted(set(re.findall(r'"([^"]+)"', local_names)) - test_allowed_modules(target)):
                yield f"Package.swift: {target} must not depend on {dependency}"
    suites = [path for directory in tests.glob("Dahlia*Tests")
              for path in directory.glob("*.swift") if not path.is_symlink()]
    integration = sum(path.parent.name == "DahliaTests" for path in suites)
    if suites and integration / len(suites) > 0.2:
        yield f"DahliaTests contains {integration}/{len(suites)} test files; keep integration concentration at 20% or below"


def inventory(root):
    result = {name: {} for name in RULES}
    for path in sorted((root / "apps/macos/Sources").rglob("*.swift")):
        relative = path.relative_to(root).as_posix()
        source = path.read_text()
        for name, (pattern, _) in RULES.items():
            if name == "domain-notifications" and not relative.startswith((
                    "apps/macos/Sources/DahliaFoundation/ProviderAccounts/",
                    "apps/macos/Sources/DahliaProviderAccounts/", "apps/macos/Sources/DahliaAI/")):
                continue
            if name == "raw-preferences" and relative.startswith((
                    "apps/macos/Sources/DahliaFoundation/Platform/",
                    "apps/macos/Sources/DahliaStorage/Migrations/Frozen/")):
                continue
            if name == "app-resource-discovery" and relative.startswith(("apps/macos/Sources/Dahlia/", "apps/macos/Sources/DahliaMCP/")):
                continue
            if name == "default-preferences" and (
                    relative in {"apps/macos/Sources/DahliaFoundation/Platform/PreferencesStore.swift",
                                 "apps/macos/Sources/DahliaFoundation/Platform/PreferencesAccess.swift"}
                    or relative.startswith("apps/macos/Sources/DahliaStorage/Migrations/Frozen/")):
                continue
            if name == "viewmodel-defaults" and "DahliaUI/" not in relative:
                continue
            if name == "view-grdb":
                parts = path.relative_to(root / "apps/macos/Sources").parts
                if parts[0] != "DahliaUI" and not {"Views", "ViewModels"}.intersection(parts):
                    continue
            if name == "navigation-view" and path.name != "MainWindowNavigation.swift":
                continue
            count = len(pattern.findall(source))
            if count:
                result[name][relative] = count
    return result


def violations(current, baseline):
    for rule, files in current.items():
        for path, count in files.items():
            allowed = baseline.get(rule, {}).get(path, 0)
            if count > allowed:
                yield f"{path}: {rule}: {count} occurrences (allowed {allowed}); {RULES[rule][1]}"


def layout_violations(root):
    for path in sorted((root / "apps/macos/Sources/DahliaDomain").glob("*.swift")):
        yield f"{path.relative_to(root)}: place domain code in its owning feature directory"

    ui = root / "apps/macos/Sources/DahliaUI"
    for path in sorted(ui.rglob("*.swift")):
        if path.relative_to(ui).parts[0] not in {"Features", "DesignSystem", "Composition"}:
            yield f"{path.relative_to(root)}: place UI code in a feature, DesignSystem, or Composition"


def cluster_inventory(root):
    """Count a primary file and every +Extension file together, across feature directories."""
    clusters = {}
    for path in sorted((root / "apps/macos/Sources").rglob("*.swift")):
        relative = path.relative_to(root / "apps/macos/Sources")
        if "Frozen" in relative.parts:
            continue
        key = relative.parts[0] + "/" + path.stem.split("+", 1)[0]
        clusters[key] = clusters.get(key, 0) + len(path.read_text().splitlines())
    return clusters


def cluster_violations(current, limits):
    for name, lines in sorted(current.items()):
        limit = limits.get(name, DEFAULT_CLUSTER_LIMIT)
        if lines > limit:
            yield f"{name}: type file cluster has {lines} lines (limit {limit}); extract a responsibility instead of another extension"


def main():
    baseline = json.loads(BASELINE.read_text())
    failures = (list(violations(inventory(ROOT), baseline)) + list(module_violations(ROOT))
                + list(target_violations(ROOT)) + list(test_layer_violations(ROOT)) + list(layout_violations(ROOT))
                + list(cluster_violations(cluster_inventory(ROOT), json.loads(CLUSTER_LIMITS.read_text()))))
    if failures:
        print("\n".join(failures), file=sys.stderr)
        return 1
    print("Architecture policy: passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
