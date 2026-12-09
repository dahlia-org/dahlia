#!/usr/bin/env python3
"""Check the ratchet with disposable Swift source trees."""

import importlib.util
from pathlib import Path
import sys
import tempfile
import unittest

sys.dont_write_bytecode = True

spec = importlib.util.spec_from_file_location("architecture", Path(__file__).with_name("check-architecture.py"))
policy = importlib.util.module_from_spec(spec)
spec.loader.exec_module(policy)


class ArchitecturePolicyTests(unittest.TestCase):
    def test_unused_test_target_dependencies_cannot_weaken_layers(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            (root / "Package.swift").write_text(
                '.testTarget(name: "DahliaFoundationTests", dependencies: ["DahliaFoundation", "DahliaUI"])')
            self.assertEqual(len(list(policy.test_layer_violations(root))), 1)
            (root / "Package.swift").write_text(
                '.testTarget(name: "DahliaUITests", dependencies: ["DahliaUI", "DahliaMCPServerLib"])')
            self.assertEqual(list(policy.test_layer_violations(root)), [])

    def test_domain_events_do_not_return_to_global_notification_names(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            for target in ["DahliaProviderAccounts", "DahliaAI", "DahliaCalendar"]:
                path = root / "apps/macos/Sources" / target / "Changes.swift"
                path.parent.mkdir(parents=True)
                path.write_text('let name = Notification.Name("changed")')
            self.assertEqual(len(policy.inventory(root)["domain-notifications"]), 2)

    def test_unit_suites_cannot_import_a_higher_layer(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            directory = root / "apps/macos/Tests/DahliaFoundationTests"
            directory.mkdir(parents=True)
            source = directory / "Example.swift"
            source.write_text("@testable import DahliaFoundation\n@testable import DahliaUI")
            self.assertEqual(len(list(policy.test_layer_violations(root))), 1)
            source.write_text("@testable import DahliaFoundation")
            self.assertEqual(list(policy.test_layer_violations(root)), [])

    def test_shared_links_do_not_dilute_integration_concentration(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            tests = root / "apps/macos/Tests"
            integration = tests / "DahliaTests"
            unit = tests / "DahliaFoundationTests"
            integration.mkdir(parents=True)
            unit.mkdir()
            source = integration / "Integration.swift"
            source.write_text("")
            for index in range(4):
                (unit / f"Unit{index}.swift").write_text("")
            (unit / "Support.swift").symlink_to(source)
            self.assertEqual(list(policy.test_layer_violations(root)), [])
            (unit / "Unit0.swift").unlink()
            self.assertEqual(len(list(policy.test_layer_violations(root))), 1)

    def test_extension_moves_cannot_bypass_cluster_limit(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            for name, lines in [("Feature/Owner.swift", 700), ("Other/Owner+Work.swift", 501)]:
                path = root / "apps/macos/Sources/DahliaUI" / name
                path.parent.mkdir(parents=True)
                path.write_text("// line\n" * lines)
            current = policy.cluster_inventory(root)
            self.assertEqual(current, {"DahliaUI/Owner": 1201})
            self.assertEqual(len(list(policy.cluster_violations(current, {}))), 1)
            self.assertEqual(list(policy.cluster_violations(current, {"DahliaUI/Owner": 1201})), [])
            self.assertEqual(len(list(policy.cluster_violations({"DahliaUI/Owner": 1202}, {"DahliaUI/Owner": 1201}))), 1)

    def test_raw_preferences_are_confined_to_platform_and_frozen_migrations(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            for directory in ["DahliaUI/Features/Settings", "DahliaDomain/Settings",
                              "DahliaFoundation/Platform", "DahliaStorage/Migrations/Frozen"]:
                path = root / "apps/macos/Sources" / directory / "Settings.swift"
                path.parent.mkdir(parents=True)
                path.write_text('defaults.string(forKey: "key")\ndefaults.set(true, forKey: "key")\n'
                                'access.withDefaults { $0.bool(forKey: "key") }')
            files = policy.inventory(root)["raw-preferences"]
            self.assertEqual(len(files), 2)
            self.assertEqual(set(files.values()), {4})
            for relative in files:
                (root / relative).write_text('access.string(for: PreferenceKey("key"))')
            self.assertEqual(policy.inventory(root)["raw-preferences"], {})

    def test_domain_code_has_an_explicit_feature_owner(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            directory = root / "apps/macos/Sources/DahliaDomain"
            directory.mkdir(parents=True)
            misplaced = directory / "Store.swift"
            misplaced.write_text("struct Store {}")
            self.assertEqual(len(list(policy.layout_violations(root))), 1)
            feature = directory / "Meetings"
            feature.mkdir()
            misplaced.rename(feature / misplaced.name)
            self.assertEqual(list(policy.layout_violations(root)), [])

    def test_ui_layout_does_not_reintroduce_horizontal_directories(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            ui = root / "apps/macos/Sources/DahliaUI"
            views = ui / "Views"
            views.mkdir(parents=True)
            source = views / "Meeting.swift"
            source.write_text("struct Meeting {}")
            self.assertEqual(len(list(policy.layout_violations(root))), 1)
            feature = ui / "Features/MeetingDetail"
            feature.mkdir(parents=True)
            source.rename(feature / source.name)
            self.assertEqual(list(policy.layout_violations(root)), [])

    def test_meeting_calls_use_feature_stores(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            path = root / "apps/macos/Sources/DahliaUI/Feature.swift"
            path.parent.mkdir(parents=True)
            path.write_text("let store: MeetingRepository")
            self.assertEqual(len(policy.inventory(root)["meeting-repository"]), 1)
            path.write_text("let store: MeetingReadStore")
            self.assertEqual(policy.inventory(root)["meeting-repository"], {})

    def test_feature_stores_use_the_shared_database_capability(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            path = root / "apps/macos/Sources/DahliaDomain/Meetings/MeetingReadStore.swift"
            path.parent.mkdir(parents=True)
            path.write_text("init(database: AppDataStore) {}")
            self.assertEqual(len(policy.inventory(root)["app-data-store"]), 1)
            path.write_text("init(database: any ReadDatabase) {}")
            self.assertEqual(policy.inventory(root)["app-data-store"], {})

    def test_only_the_executable_resolves_its_own_resource_bundle(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            for target in ["Dahlia", "DahliaUI", "DahliaAI", "DahliaFoundation"]:
                path = root / "apps/macos/Sources" / target / "Resources.swift"
                path.parent.mkdir(parents=True)
                path.write_text('let bundle = Bundle.appModule; let name = "Dahlia_Dahlia.bundle"')
            files = policy.inventory(root)["app-resource-discovery"]
            self.assertEqual(len(files), 3)
            self.assertTrue(all(count == 2 for count in files.values()))
            library = root / "apps/macos/Sources/DahliaUI/Resources.swift"
            library.write_text('let url = resources.url(forResource: "chat-surface", withExtension: "html")')
            self.assertEqual(len(policy.inventory(root)["app-resource-discovery"]), 2)

    def test_mcp_server_library_cannot_import_ui(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            path = root / "apps/macos/Sources/DahliaMCPServerLib/Service.swift"
            path.parent.mkdir(parents=True)
            path.write_text("import SwiftUI\nimport DahliaUI\n")
            self.assertEqual(len(list(policy.module_violations(root))), 2)

    def test_combine_is_limited_to_two_native_adapters(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            for relative in policy.IMPORT_EXCEPTIONS["Combine"]:
                path = root / relative
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text("import Combine\n")
            self.assertEqual(list(policy.module_violations(root)), [])
            for target in policy.MODULE_DEPENDENCIES:
                directory = policy.SOURCE_DIRECTORIES.get(target, f"apps/macos/Sources/{target}")
                path = root / directory / "Feature.swift"
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text("import Combine\n")
            self.assertEqual(len(list(policy.module_violations(root))), len(policy.MODULE_DEPENDENCIES))

    def test_authentication_and_calendar_services_cannot_import_appkit(self):
        self.assertEqual(policy.IMPORT_EXCEPTIONS["AppKit"], set())
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            adapters = {
                "DahliaProviderAccounts": ["GoogleSignInAdapter", "DatabricksProxyGoogleSignInProvider", "DatabricksOAuthService"],
                "DahliaCalendar": ["GoogleCalendarStore", "EventKitMacCalendarEventStore"],
            }
            for target, names in adapters.items():
                for name in names:
                    path = root / "apps/macos/Sources" / target / (name + ".swift")
                    path.parent.mkdir(parents=True, exist_ok=True)
                    path.write_text("import AppKit\n")
            self.assertEqual(len(list(policy.module_violations(root))), 5)

    def test_benchmark_has_its_own_source_and_manifest_boundary(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            source = root / "Tools/SearchRankingBenchmark/main.swift"
            source.parent.mkdir(parents=True)
            source.write_text("import DahliaDomain\nimport DahliaStorage\nimport GRDB\n")
            manifest = root / "Package.swift"
            manifest.write_text('''
                .executableTarget(name: "DahliaSearchRankingBenchmark", dependencies: ["DahliaDomain", "DahliaStorage", .product(name: "GRDB", package: "GRDB.swift")]),
            ''')
            self.assertEqual(list(policy.module_violations(root)), [])
            self.assertEqual(list(policy.target_violations(root)), [])
            source.write_text("import DahliaUI\nimport AppKit\n")
            manifest.write_text('''
                .executableTarget(name: "DahliaSearchRankingBenchmark", dependencies: ["DahliaUI", .product(name: "Sentry", package: "sentry-cocoa")]),
            ''')
            self.assertEqual(len(list(policy.module_violations(root))), 2)
            self.assertEqual(len(list(policy.target_violations(root))), 2)

    def test_view_models_and_ui_features_cannot_hide_grdb_outside_views(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            for relative in ["Dahlia/ViewModels/Meeting.swift", "DahliaUI/Features/Chat.swift"]:
                path = root / "apps/macos/Sources" / relative
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text("import GRDB\n")
            self.assertEqual(len(list(policy.violations(policy.inventory(root), {}))), 2)

    def test_view_models_cannot_retain_raw_preference_storage(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            path = root / "apps/macos/Sources/DahliaUI/ViewModels/Settings.swift"
            path.parent.mkdir(parents=True)
            path.write_text("private let defaults: UserDefaults\n")
            self.assertEqual(len(list(policy.violations(policy.inventory(root), {}))), 1)
            path.write_text("private let preferences: PreferencesAccess\ninit(defaults: UserDefaults) {}\n")
            self.assertEqual(list(policy.violations(policy.inventory(root), {})), [])

    def test_manifest_rejects_unused_persistence_dependencies(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            manifest = root / "Package.swift"
            manifest.write_text('''
                .target(name: "DahliaUI", dependencies: ["DahliaDomain", "DahliaStorage"]),
                .target(name: "DahliaCapture", dependencies: ["DahliaFoundation", .product(name: "GRDB", package: "GRDB.swift")]),
                .target(name: "DahliaMCPServerLib", dependencies: [.product(name: "GRDB", package: "GRDB.swift")]),
            ''')
            failures = list(policy.target_violations(root))
            self.assertEqual(len(failures), 3)
            self.assertTrue(any("DahliaUI must not depend on DahliaStorage" in failure for failure in failures))
            manifest.write_text('''
                .target(name: "DahliaUI", dependencies: ["DahliaAI", "DahliaCalendar", "DahliaRecordingWorkflow", "DahliaCapture", "DahliaProviderAccounts", "DahliaDomain", "DahliaFoundation"]),
                .target(name: "DahliaRecordingWorkflow", dependencies: ["DahliaCapture", "DahliaDomain", "DahliaFoundation"]),
                .target(name: "DahliaMCPServerLib", dependencies: ["DahliaDomain", "DahliaFoundation"]),
            ''')
            self.assertEqual(list(policy.target_violations(root)), [])

    def test_mcp_remains_independent_of_feature_runtimes(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            source = root / "apps/macos/Sources/DahliaMCPServerLib/Service.swift"
            source.parent.mkdir(parents=True)
            source.write_text("import DahliaAI\nimport DahliaCapture\nimport DahliaCalendar\n")
            self.assertEqual(len(list(policy.module_violations(root))), 3)
            (root / "Package.swift").write_text('''
                .target(name: "DahliaMCPServerLib", dependencies: ["DahliaAI", "DahliaCapture", "DahliaCalendar"]),
            ''')
            self.assertEqual(len(list(policy.target_violations(root))), 3)

    def test_existing_debt_cannot_increase_or_move_to_another_file(self):
        baseline = {"shared": {"Existing.swift": 1}}
        self.assertEqual(list(policy.violations({"shared": {"Existing.swift": 1}}, baseline)), [])
        self.assertEqual(list(policy.violations({"shared": {}}, baseline)), [])
        self.assertEqual(len(list(policy.violations({"shared": {"Existing.swift": 2}}, baseline))), 1)
        self.assertEqual(len(list(policy.violations({"shared": {"New.swift": 1}}, baseline))), 1)

    def test_scans_all_targets_and_nested_views(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            sources = root / "apps/macos/Sources"
            view = sources / "DahliaUI/Views/Meetings/Detail.swift"
            view.parent.mkdir(parents=True)
            view.write_text("@preconcurrency import GRDB\ninternal import GRDB\nimport struct GRDB.Database\nclass State: ObservableObject {\n"
                            " @Published var title = \"\"\n static\n let shared = State()\n}\n")
            store = sources / "DahliaDomain/Store.swift"
            store.parent.mkdir(parents=True)
            store.write_text("import GRDB\n@Observable class State {}\n")
            current = policy.inventory(root)
            path = view.relative_to(root).as_posix()
            self.assertEqual(current, {
                "domain-notifications": {},
                "raw-preferences": {},
                "meeting-repository": {},
                "app-data-store": {},
                "app-resource-discovery": {},
                "navigation-view": {}, "app-storage": {}, "default-preferences": {}, "viewmodel-defaults": {},
                "view-grdb": {path: 3}, "shared": {path: 1}, "observation": {path: 2},
            })
            self.assertEqual(len(list(policy.violations(current, {}))), 3)

    def test_window_navigation_retains_destinations_instead_of_erased_views(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            path = root / "apps/macos/Sources/Dahlia/Utilities/MainWindowNavigation.swift"
            path.parent.mkdir(parents=True)
            path.write_text("var modal: AnyView?\n")
            self.assertEqual(len(list(policy.violations(policy.inventory(root), {}))), 1)
            path.write_text("var modal: SettingsModalPresentation?\n")
            self.assertEqual(list(policy.violations(policy.inventory(root), {})), [])

    def test_app_cannot_reintroduce_raw_database_dependencies(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            app = root / "apps/macos/Sources/Dahlia/Root.swift"
            app.parent.mkdir(parents=True)
            app.write_text("import GRDB\nimport DahliaStorage\n")
            self.assertEqual(len(list(policy.module_violations(root))), 2)
            (root / "Package.swift").write_text('''
                .executableTarget(name: "Dahlia", dependencies: ["DahliaUI", "DahliaStorage", .product(name: "GRDB", package: "GRDB.swift")]),
            ''')
            self.assertEqual(len(list(policy.target_violations(root))), 2)
            app.write_text("import DahliaDomain\nimport DahliaUI\n")
            (root / "Package.swift").write_text('''
                .executableTarget(name: "Dahlia", dependencies: ["DahliaUI", "DahliaDomain", .product(name: "Sentry", package: "sentry-cocoa")]),
            ''')
            self.assertEqual(list(policy.module_violations(root)), [])
            self.assertEqual(list(policy.target_violations(root)), [])

    def test_shared_targets_cannot_import_higher_layers_or_ui(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            sources = root / "apps/macos/Sources"
            foundation = sources / "DahliaFoundation/Model.swift"
            foundation.parent.mkdir(parents=True)
            foundation.write_text("import Foundation\nimport DahliaDomain\n")
            storage = sources / "DahliaStorage/Record.swift"
            storage.parent.mkdir(parents=True)
            storage.write_text("import DahliaFoundation\npublic import SwiftUI\n")
            domain = sources / "DahliaDomain/Query.swift"
            domain.parent.mkdir(parents=True)
            domain.write_text("import GRDB\nimport struct DahliaCapture.Configuration\n")
            failures = list(policy.module_violations(root))
            self.assertEqual(len(failures), 3)
            self.assertIn("must not import DahliaDomain", failures[0])
            self.assertTrue(any("must not import SwiftUI" in failure for failure in failures))
            self.assertTrue(any("must not import DahliaCapture" in failure for failure in failures))
            foundation.write_text("import Foundation\n")
            storage.write_text("import GRDB\nimport DahliaFoundation\n")
            domain.write_text("import DahliaStorage\nimport DahliaFoundation\n")
            self.assertEqual(list(policy.module_violations(root)), [])

    def test_new_app_storage_cannot_bypass_preferences(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            path = root / "apps/macos/Sources/Dahlia/Views/Settings.swift"
            path.parent.mkdir(parents=True)
            path.write_text('@AppStorage("key") var value = false\n')
            self.assertEqual(len(list(policy.violations(policy.inventory(root), {}))), 1)
            path.write_text('@Preference("key") var value = false\n')
            self.assertEqual(list(policy.violations(policy.inventory(root), {})), [])

    def test_default_preferences_stay_at_the_boundary_and_frozen_migrations(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            sources = root / "apps/macos/Sources"
            for relative in ["DahliaUI/Views/Settings.swift", "DahliaAI/Service.swift"]:
                path = sources / relative
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text('let defaults = UserDefaults.standard\n'
                                'init(defaults: UserDefaults = .standard) {}\n'
                                'let suite = UserDefaults(suiteName: "other")\n')
            for relative in ["DahliaFoundation/Platform/PreferencesStore.swift", "DahliaFoundation/Platform/PreferencesAccess.swift",
                             "DahliaStorage/Migrations/Frozen/ReleasedMigration.swift"]:
                path = sources / relative
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text('init(defaults: UserDefaults = .standard) {}\n')
            current = policy.inventory(root)
            self.assertEqual(len(current["default-preferences"]), 2)
            self.assertEqual(sum(current["default-preferences"].values()), 6)
            self.assertEqual(len(list(policy.violations(current, {}))), 2)

    def test_capture_cannot_import_database_or_application_layers(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            capture = root / "apps/macos/Sources/DahliaCapture/Capture.swift"
            capture.parent.mkdir(parents=True)
            capture.write_text("import GRDB\nimport DahliaStorage\nimport DahliaAI\nimport SwiftUI\n")
            self.assertEqual(len(list(policy.module_violations(root))), 4)
            capture.write_text("import Foundation\nimport AVFoundation\nimport DahliaFoundation\nimport DahliaAEC3\nimport WhisperKit\n")
            self.assertEqual(list(policy.module_violations(root)), [])

    def test_feature_persistence_can_use_storage_but_cannot_reach_app_or_ui(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            for target in ["DahliaCalendar", "DahliaProviderAccounts"]:
                path = root / "apps/macos/Sources" / target / "Service.swift"
                path.parent.mkdir(parents=True)
                path.write_text("import GRDB\nimport DahliaStorage\nimport Dahlia\nimport SwiftUI\n")
            self.assertEqual(len(list(policy.module_violations(root))), 4)
            for target in ["DahliaCalendar", "DahliaProviderAccounts"]:
                path = root / "apps/macos/Sources" / target / "Service.swift"
                path.write_text("import Foundation\nimport DahliaDomain\nimport DahliaFoundation\nimport DahliaStorage\nimport GRDB\n")
            self.assertEqual(list(policy.module_violations(root)), [])
            calendar = root / "apps/macos/Sources/DahliaCalendar/Service.swift"
            calendar.write_text("import Combine\n")
            self.assertEqual(len(list(policy.module_violations(root))), 1)


if __name__ == "__main__":
    unittest.main()
