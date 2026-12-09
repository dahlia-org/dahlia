import DahliaCapture
import DahliaFoundation
import Foundation
import WhisperKit
@testable import Dahlia
@testable import DahliaDomain
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    struct BatchLanguageDetectionCandidateResolverTests {
        @Test
        func persistedLanguageVocabularyMatchesThePinnedRecognitionRuntime() {
            #expect(WhisperLanguageIdentifier.supportedIdentifiers == Constants.languageCodes)
        }

        @Test
        func allScopeUsesAppleSupportedLanguages() {
            let candidates = BatchLanguageDetectionCandidateResolver.candidates(
                scope: .all,
                enabledLocaleIdentifiers: ["en_US", "ja_JP"],
                supportedLocales: locales("en_US", "fr_FR", "ja_JP")
            )

            #expect(candidates.snapshot.identifierSet == ["en", "fr", "ja"])
            #expect(candidates.snapshot.scope == .all)
        }

        @Test
        func selectedScopePreservesEnabledRegions() {
            let candidates = BatchLanguageDetectionCandidateResolver.candidates(
                scope: .selected,
                enabledLocaleIdentifiers: ["en_GB", "ja_JP"],
                supportedLocales: locales("en_US", "en_GB", "fr_CA", "ja_JP")
            )

            #expect(candidates.snapshot.identifierSet == ["en", "ja"])
            #expect(candidates.snapshot.localeIdentifiers == ["en_GB", "ja_JP"])
            #expect(candidates.locales.map(\.identifier) == ["en_GB", "ja_JP"])
        }

        @Test
        func selectedScopeCanBeEmpty() {
            let candidates = BatchLanguageDetectionCandidateResolver.candidates(
                scope: .selected,
                enabledLocaleIdentifiers: [],
                supportedLocales: locales("en_US", "ja_JP")
            )

            #expect(candidates.snapshot.languageIdentifiers.isEmpty)
            #expect(candidates.locales.isEmpty)
        }

        @Test
        func selectedScopeMapsAppleLanguageCodesToWhisperTokens() {
            let candidates = BatchLanguageDetectionCandidateResolver.candidates(
                scope: .selected,
                enabledLocaleIdentifiers: ["nb_NO", "fil_PH", "jv_ID"],
                supportedLocales: locales("en_US", "fil_PH", "jv_ID", "nb_NO")
            )

            #expect(candidates.snapshot.identifierSet == ["jw", "no", "tl"])
        }

        @Test
        func filtersWhisperUnsupportedLanguagesAndDeduplicatesRegions() {
            let candidates = BatchLanguageDetectionCandidateResolver.candidates(
                scope: .all,
                enabledLocaleIdentifiers: [],
                supportedLocales: locales("en_US", "en_GB", "zz_ZZ", "ja_JP")
            )

            #expect(candidates.snapshot.identifierSet == ["en", "ja"])
            #expect(candidates.locales.map(\.identifier) == ["en_US", "ja_JP"])
        }

        @Test
        func candidateSnapshotRoundTripsScopeAndSortedIdentifiers() throws {
            let snapshot = BatchLanguageDetectionCandidateSnapshot(
                scope: .all,
                languageIdentifiers: ["ja", "en"],
                localeIdentifiers: ["ja_JP", "en_GB"]
            )

            let decoded = try BatchLanguageDetectionCandidateSnapshot.decode(snapshot.encoded())

            #expect(decoded == snapshot)
            #expect(decoded.languageIdentifiers == ["en", "ja"])
            #expect(decoded.localeIdentifiers == ["ja_JP", "en_GB"])
        }

        @Test
        func persistedSnapshotPrefersExactRegionalLocales() {
            let snapshot = BatchLanguageDetectionCandidateSnapshot(
                scope: .selected,
                languageIdentifiers: ["en"],
                localeIdentifiers: ["en_GB"]
            )

            let candidates = BatchLanguageDetectionCandidateResolver.candidates(
                snapshot: snapshot,
                supportedLocales: locales("en_US", "en_GB")
            )

            #expect(candidates.locales.map(\.identifier) == ["en_GB"])
        }

        @Test
        func decodesLegacySnapshotWithoutRegionalLocales() throws {
            let snapshot = try BatchLanguageDetectionCandidateSnapshot.decode(
                #"{"scope":"selected","languageIdentifiers":["en","ja"]}"#
            )

            #expect(snapshot.identifierSet == ["en", "ja"])
            #expect(snapshot.localeIdentifiers.isEmpty)
        }

        private func locales(_ identifiers: String...) -> [Locale] {
            identifiers.map { Locale(identifier: $0) }
        }
    }

    struct TranscriptionLanguageScopeTests {
        @Test
        func languageSelectionKeepsTheLastEnabledLanguage() {
            #expect(AppLanguageSelection.updating(["ja"], identifier: "ja", isEnabled: false) == ["ja"])
            #expect(AppLanguageSelection.updating(["en", "ja"], identifier: "ja", isEnabled: false) == ["en"])
        }

        @Test(arguments: [
            ("all", Set(["en_US"]), TranscriptionLanguageScope.all),
            ("selected", Set<String>(), TranscriptionLanguageScope.selected),
            ("", Set<String>(), TranscriptionLanguageScope.all),
            ("", Set(["en_US", "ja_JP"]), TranscriptionLanguageScope.selected),
            ("unknown", Set<String>(), TranscriptionLanguageScope.all),
        ])
        func resolvesExplicitAndLegacySettings(
            storedRawValue: String,
            enabledLocaleIdentifiers: Set<String>,
            expected: TranscriptionLanguageScope
        ) {
            #expect(AppPreferences.resolvedTranscriptionLanguageScope(
                storedRawValue: storedRawValue,
                enabledLocaleIdentifiers: enabledLocaleIdentifiers
            ) == expected)
        }

        @Test
        func migratesLegacyLocalesToSharedLanguageAndScriptIdentifiers() throws {
            let suite = "AppLanguageSettingsTests-\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set("selected", forKey: AppPreferences.transcriptionLanguageScopeUserDefaultsKey)
            defaults.set(
                #"["en_US","zh_Hant_TW","ja_JP"]"#,
                forKey: "enabledLocaleIdentifiers"
            )

            AppPreferences.migrateAppLanguageSettings(in: PreferencesAccess(defaults: defaults))

            #expect(defaults.string(forKey: AppPreferences.appLanguageScopeUserDefaultsKey) == "selected")
            #expect(AppPreferences.enabledLanguageIdentifiers(in: PreferencesAccess(defaults: defaults)) == ["en", "ja", "zh-Hant"])
        }

        @Test
        func migrationPreservesExplicitLegacyAllLanguageSelection() throws {
            let suite = "AppLanguageSettingsTests-\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set("", forKey: "enabledLocaleIdentifiers")

            AppPreferences.migrateAppLanguageSettings(in: PreferencesAccess(defaults: defaults))

            #expect(defaults.string(forKey: AppPreferences.appLanguageScopeUserDefaultsKey) == "all")
        }

        @Test
        func migrationKeepsTheLegacyDefaultLanguageSelection() throws {
            let suite = "AppLanguageSettingsTests-\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }

            AppPreferences.migrateAppLanguageSettings(in: PreferencesAccess(defaults: defaults))

            #expect(defaults.string(forKey: AppPreferences.appLanguageScopeUserDefaultsKey) == "selected")
            #expect(AppPreferences.enabledLanguageIdentifiers(in: PreferencesAccess(defaults: defaults)) == ["en", "ja"])
        }
    }
#endif
