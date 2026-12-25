import DahliaAI
import DahliaFoundation
import DahliaStorage
@testable import DahliaDomain
@testable import DahliaUI
#if canImport(Testing)
    import Foundation
    import Testing

    @MainActor
    struct SettingsCatalogTests {
        private let fixture: SettingsCatalogFixture
        private var catalog: SettingsCatalog { fixture.catalog }

        init() throws { fixture = try SettingsCatalogFixture() }

        private func read(_ id: String) throws -> JSONValue {
            let entry = try #require(catalog.entries.first { $0.id == id })
            guard case let .main(read, _) = entry.access else {
                throw SettingsToolError("Expected an in-memory setting")
            }
            return read()
        }

        @Test func catalogReadsInjectedSettingsAndLegacyLearningFallbacks() throws {
            fixture.defaults.set(false, forKey: AgentLearningSettings.legacyReviewKey(AppAccount.key))
            fixture.defaults.set("legacy-review", forKey: "agentReviewModel.\(AppAccount.key)")
            fixture.defaults.set(24, forKey: SkillCuratorSettings.intervalKey(AppAccount.key))
            fixture.settings.automaticScreenshotIntervalSeconds = 30
            fixture.settings.chatModelID = "private-chat"
            #expect(try read("meetings.screenshotInterval") == .number(30))
            #expect(try read("agents.memoryReview") == .bool(false))
            #expect(try read("agents.skillReview") == .bool(false))
            #expect(try read("agents.memoryModel") == .string("legacy-review"))
            #expect(try read("agents.curatorInterval") == .number(24))
            #expect(try read("agents.chatModel").objectValue?["withoutWorkspace"] == .string("private-chat"))
            fixture.defaults.set(false, forKey: AgentLearningSettings.memoryKey(AppAccount.key))
            fixture.defaults.set(true, forKey: AgentLearningSettings.memoryReviewKey(AppAccount.key))
            #expect(try read("agents.memoryReview") == .bool(false))
        }

        @Test func calendarSelectionHasOneEntryAndReadsTheInjectedSnapshot() throws {
            let settings = fixture.settings
            let catalog = SettingsCatalog(
                settings: settings, workspaceSettings: fixture.workspaceSettings, packages: fixture.catalog.packages,
                calendarSelection: { .bool(settings.includesAllDayCalendarEvents) }
            )
            let entries = catalog.entries.filter { $0.id == "calendar.selection" }
            #expect(entries.count == 1)
            let entry = try #require(entries.first)
            guard case let .main(read, write) = entry.access else { throw SettingsToolError("Expected an in-memory reader") }
            #expect(write == nil)
            #expect(read() == .bool(false))
            settings.includesAllDayCalendarEvents = true
            #expect(read() == .bool(true))
        }

        @Test func catalogWritesTheInjectedSuiteAndRetainsItsStorageTypes() throws {
            let other = try SettingsCatalogFixture()
            let entry = try #require(catalog.entries.first { $0.id == "appearance.textSize" })
            guard case let .main(_, write?) = entry.access else { throw SettingsToolError("Expected a writer") }
            let value = try #require(DahliaTypography.baseSizeOptions.first)
            try write(.number(Double(value)))
            #expect(fixture.defaults.object(forKey: DahliaTypography.baseSizeUserDefaultsKey) as? Int == value)
            #expect(other.defaults.object(forKey: DahliaTypography.baseSizeUserDefaultsKey) == nil)
            let toggle = try #require(catalog.entries.first { $0.id == "calendar.allDay" })
            guard case let .main(_, set?) = toggle.access else { throw SettingsToolError("Expected a writer") }
            try set(.bool(true))
            #expect(fixture.settings.includesAllDayCalendarEvents)
            #expect(!other.settings.includesAllDayCalendarEvents)
        }

        @Test func themeNamesFindAppearanceAndItsCatalogEntry() async throws {
            let runtime = TestPiRuntime { _ in TestPiTransport() }.service
            let service = SettingsToolService(
                runtime: runtime, chat: ChatSessionEngine(runtime: runtime), catalog: catalog.entries,
                models: { [] }, agents: { [] }, show: { _, _ in }
            )
            for term in [L10n.colorTheme] + AppColorTheme.allCases.map(\.displayName) {
                #expect(SettingsCategory.appearance.matches(term))
                let result = await service.search(.object(["query": .string(term)]))
                let entries = try #require(result.objectValue?["settings"]?.arrayValue)
                #expect(entries.contains { $0.objectValue?["id"] == .string("appearance.colorTheme") })
            }
        }

        @Test func colorThemeEntryWritesTheThemeTheAppearanceModifierReads() throws {
            let entry = try #require(catalog.entries.first { $0.id == "appearance.colorTheme" })
            guard case let .main(read, write?) = entry.access else { throw SettingsToolError("Expected a writer") }
            #expect(read() == .string(AppColorTheme.dahlia.rawValue))
            try write(.string(AppColorTheme.iris.rawValue))
            #expect(fixture.settings.appColorTheme == .iris)
            #expect(fixture.settings.preferences.value(for: UIPreferenceKeys.colorTheme, default: .dahlia) == .iris)
            #expect(read() == .string(AppColorTheme.iris.rawValue))
        }

        @Test func catalogReadsAndWritesTheInjectedSummaryOwner() throws {
            let entry = try #require(catalog.entries.first { $0.id == "summary.model" })
            guard case let .main(read, write?) = entry.access else { throw SettingsToolError("Expected a writer") }
            fixture.workspaceSettings.activate(workspace: WorkspaceRecord(
                id: .v7(), path: nil, name: "Test", createdAt: .now, lastOpenedAt: .now
            ))
            defer { fixture.workspaceSettings.clear() }
            try write(.string("test-model"))
            #expect(read() == .string("test-model"))
            #expect(fixture.workspaceSettings.summaryModelID == "test-model")
        }

        private var destinations: [(SettingsCategory, [String])] { [
            (.appearance, [
                "appearance.theme",
                "appearance.colorTheme",
                "appearance.language",
                "appearance.textSize",
                "appearance.chatWidth",
                "appearance.mainWidth",
                "appearance.sidebarStyle",
                "appearance.menuBar.todayEvents",
                "appearance.menuBar.eventTitle",
                "appearance.menuBar.countdown",
            ]),
            (.general, [
                "appearance.languageScope",
                "appearance.enabledLanguages",
                "general.audioRetention",
                "meetings.meetingDetection",
                "meetings.echoCancellation",
                "meetings.stallTimeout",
                "meetings.microphoneNotifications",
                "meetings.calendarNotifications",
                "meetings.notificationPresentation",
            ]),
            (.calendar, [
                "calendar.sources",
                "calendar.selection",
                "calendar.allDay",
                "calendar.withoutOtherAttendees",
                "calendar.withoutMeetingURL",
                "calendar.unconfirmed",
                "calendar.declined",
                "calendar.outOfOffice",
            ]),
            (.meetingLinks, ["meetingLinks.default", "meetingLinks.googleMeet", "meetingLinks.zoom", "meetingLinks.teams", "meetingLinks.slack"]),
            (.meetings, [
                "summary.style",
                "summary.model",
                "summary.reasoningEffort",
                "summary.imageModel",
                "summary.imageAnalysis",
                "summary.imageFallbackModel",
                "summary.fallbackModel",
                "summary.detailLevel",
                "summary.export",
                "workspace.automaticProcessing",
                "workspace.liveTranscriptDraft",
                "meetings.transcriptionLanguage",
                "meetings.automaticLanguageDetection",
                "meetings.automaticStop",
                "meetings.liveSubtitles",
                "meetings.liveSubtitleLanguage",
                "meetings.subtitleTranslation",
                "meetings.subtitleTranslationLanguage",
                "meetings.subtitleSource",
                "meetings.subtitleSegments",
                "meetings.screenshotInterval",
                "meetings.adaptiveScreenshots",
                "meetings.screenshotThreshold",
                "meetings.screenshotSharedRegion",
                "meetings.screenshotCrop",
                "meetings.screenshotWindow",
            ]),
            (.workspace, ["workspace.outputLanguage"]),
            (.backups, ["backups.destination"]),
            (.memory, ["agents.memory", "agents.memoryReview", "agents.memoryModel", "agents.memoryEffort"]),
            (
                .agents,
                [
                    "agents.webSearch",
                    "summary.customInstructions",
                    "agents.customInstructions",
                    "agents.autoReviewModel",
                    "agents.autoReviewTriage",
                    "agents.fileAccess",
                    "agents.workingDirectory",
                    "agents.environment",
                    "agents.managedPi",
                    "agents.deliveryMode",
                    "agents.continueAfterRestart",
                    "agents.registry",
                    "agents.packages",
                ]
            ),
            (
                .skills,
                [
                    "agents.skillReview",
                    "agents.skillInterval",
                    "agents.skillModel",
                    "agents.skillEffort",
                    "agents.curator",
                    "agents.curatorInterval",
                    "agents.curatorArchive",
                    "agents.curatorConsolidate",
                    "agents.curatorModel",
                    "agents.curatorEffort",
                ]
            ),
            (.modelProvider, ["agents.modelVisibility"]),
            (.profile, ["agents.profilePath"]),
            (.tracing, ["tracing.content", "tracing.destination"]),
            (.search, ["search.ranking"]),
            (.providers, ["providers.accounts"]),
        ] }

        /// Inventory destinations against their owning controls, including hidden tabs and processing steps.
        @MainActor @Test func everySettingsDestinationShowsItsControlFromPreviousTabs() throws {
            let suite = "SettingsCatalogNavigation.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let navigation = MainWindowNavigation(openMainWindow: {}, initialSettingsCategory: .general, settingsDefaults: defaults)
            let pages = destinations
            let manualIDs: Set = [
                "meetings.liveCanvas",
                "summary.afterTranscription",
                "workspace.processingLocation",
                "agents.chatModel",
                "agents.chatEffort",
                "agents.approvalMethod",
            ]
            let panelIDs: Set = [
                "agent.language",
                "agent.intakeModel",
                "agent.intakeEffort",
                "agent.unattendedModel",
                "agent.unattendedEffort",
                "agent.workspaceScope",
                "agent.smartRouting",
                "agent.workerApproval",
                "agent.workerDeniedTools",
                "agent.allowedTools",
                "agent.disallowedTools",
            ]
            let expectedIDs = Set(pages.flatMap(\.1)).union(manualIDs).union(panelIDs)
            #expect(expectedIDs == Set(catalog.entries.map(\.id)))
            for entry in catalog.entries where manualIDs.contains(entry.id) {
                #expect(entry.manualInstructions != nil)
            }
            for entry in catalog.entries where panelIDs.contains(entry.id) {
                #expect(entry.page == nil)
            }
            let entries = Dictionary(uniqueKeysWithValues: catalog.entries.map { ($0.id, $0) })
            for (category, ids) in pages {
                for id in ids {
                    let entry = try #require(entries[id])
                    for previousTab in AppearanceSettingsView.Tab.allCases {
                        navigation.appearanceTab = previousTab
                        navigation.agentSettingsTab = .security
                        navigation.calendarTab = .eventDisplay
                        navigation.meetingProcessingSelection = .workspace
                        SettingsUIRouter.open(entry, in: navigation)
                        #expect(navigation.isShowingSettings)
                        #expect(navigation.settingsCategory == category, "\(id)")
                        if category == .appearance {
                            #expect(navigation.appearanceTab == (id.hasPrefix("appearance.menuBar.") ? .menuBar : .general), "\(id)")
                        }
                        if category == .calendar {
                            #expect(
                                navigation.calendarTab == (["calendar.sources", "calendar.selection"].contains(id) ? .sources : .eventDisplay),
                                "\(id)"
                            )
                        }
                        if category == .agents {
                            let packages = ["agents.webSearch", "agents.autoReviewModel", "agents.autoReviewTriage", "agents.packages"]
                            let security = ["agents.fileAccess", "agents.workingDirectory"]
                            #expect(
                                navigation.agentSettingsTab == (packages.contains(id) ? .packages : security.contains(id) ? .security : .general),
                                "\(id)"
                            )
                        }
                        if category == .meetings {
                            let expected: MeetingProcessingFlow
                                .Node = if ["summary.imageModel", "summary.imageAnalysis", "summary.imageFallbackModel"].contains(id) {
                                .imageAnalysis
                            } else if id.hasPrefix("meetings.screenshot") || id == "meetings.adaptiveScreenshots" {
                                .screenshots
                            } else if id.hasPrefix("meetings.subtitle") || id
                                .hasPrefix("meetings.liveSubtitle") || id == "workspace.liveTranscriptDraft" {
                                .liveTranscription
                            } else if [
                                "meetings.transcriptionLanguage",
                                "meetings.automaticLanguageDetection",
                                "meetings.automaticStop",
                                "summary.export",
                                "workspace.automaticProcessing",
                            ].contains(id) {
                                .transcription
                            } else {
                                .summary
                            }
                            #expect(navigation.meetingProcessingSelection == expected, "\(id)")
                        }
                    }
                }
            }
        }

        /// Widening what AI may change is a review decision: each new ID must meet the catalog's conditions.
        @Test func aiChangesOnlyTheReviewedSettings() {
            let changeable = catalog.entries.filter(\.isChangeable).map(\.id)
            #expect(changeable == [
                "appearance.theme", "appearance.colorTheme", "appearance.language", "appearance.textSize", "appearance.chatWidth",
                "appearance.mainWidth", "appearance.menuBar.todayEvents", "appearance.menuBar.eventTitle", "appearance.menuBar.countdown",
                "calendar.allDay", "calendar.withoutOtherAttendees", "calendar.withoutMeetingURL", "calendar.unconfirmed",
                "calendar.declined", "calendar.outOfOffice",
                "meetingLinks.default", "meetingLinks.googleMeet", "meetingLinks.zoom", "meetingLinks.teams", "meetingLinks.slack",
                "summary.style", "summary.model", "summary.reasoningEffort", "summary.fallbackModel", "summary.imageModel",
                "summary.imageFallbackModel", "workspace.outputLanguage",
                "agent.language", "agent.intakeModel", "agent.intakeEffort", "agent.unattendedModel", "agent.unattendedEffort",
            ])
        }

        @Test func connectionInspectionIsOutsideTheSettingsCatalog() {
            let ids = Set(catalog.entries.map(\.id))
            #expect(!ids.contains("agents.connectors"))
        }

        @Test func everyReadOnlySettingSaysWhyAndHasNoWriter() {
            #expect(Set(catalog.entries.map(\.id)).count == catalog.entries.count)
            for entry in catalog.entries {
                switch entry.access {
                case let .main(_, write): #expect((write == nil) == (entry.rule != nil), "\(entry.id)")
                case let .agent(_, write): #expect((write == nil) == (entry.rule != nil), "\(entry.id)")
                case .workspace: #expect(entry.rule == nil, "\(entry.id)")
                case .loaded: #expect(entry.rule != nil, "\(entry.id)")
                }
            }
            let rules = Dictionary(uniqueKeysWithValues: catalog.entries.map { ($0.id, $0.rule) })
            #expect(rules["general.audioRetention"] == .irreversible)
            #expect(rules["meetings.liveSubtitles"] == .recording)
            #expect(rules["meetings.liveCanvas"] == .sideEffect)
            #expect(rules["meetings.transcriptionLanguage"] == .recording)
            #expect(rules["workspace.processingLocation"] == .dataFlow)
            #expect(rules["agent.workspaceScope"] == .permission)
            #expect(rules["agents.webSearch"] == .permission)
        }

        @Test func credentialBearingSourcesAreOnlyReportedAsPresenceAndCount() {
            let sources = [
                "https://user:secret@example.com/private-token/pkg?token=secret#secret",
                "git:ssh://user:secret@example.com/repo.git?token=secret",
                "git@private-token.example.com:repo/secret.git",
                "npm:@scope/package@1.0.0",
            ]
            for source in sources {
                #expect(SettingsCatalog.registrySummary(source) == .object(["customConfigured": .bool(true)]))
            }
            #expect(SettingsCatalog.registrySummary(nil) == .object(["customConfigured": .bool(false)]))
            #expect(SettingsCatalog.packageSummary(sources) == .object(["count": .number(4)]))
            #expect(SettingsCatalog.packageSummary([]) == .object(["count": .number(0)]))
        }

        @Test func appSettingsStorageHasAnExplicitCatalogOrStateDisposition() throws {
            let directory = URL(filePath: #filePath).deletingLastPathComponent()
                .appending(path: "../../Sources/DahliaDomain/Settings").standardizedFileURL
            let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                .filter {
                    ($0.lastPathComponent.hasPrefix("AppPreferences") || $0.lastPathComponent == "PreferenceKeys.swift") && $0
                        .pathExtension == "swift"
                }
            #expect(files.count > 1)
            let source = try files.map { try String(contentsOf: $0, encoding: .utf8) }.joined(separator: "\n")
            let declarations = Set(source.matches(of: #/static let (\w*Key)\s*=/#).map { String($0.output.1) })
                .union(source.matches(of: #/PreferenceKey<\w+>\("([^"]+)"/#).map { String($0.output.1) })
            #expect(declarations.count >= 50)
            let ids = Set(catalog.entries.map(\.id))
            for key in declarations {
                let disposition = try #require(SettingsCatalog.appSettingsInventory[key], "Missing catalog inventory: \(key)")
                #expect(disposition.hasPrefix("state:") || ids.contains(disposition), "\(key): \(disposition)")
            }
        }

        /// `dahlia-guide` ships the catalog as a file for AIs without the tools. Regenerate it with
        /// `DAHLIA_UPDATE_SETTINGS_REFERENCE=1 swift test --filter SettingsCatalogTests`.
        @Test func guideReferenceMatchesTheCatalog() throws {
            let url = URL(filePath: #filePath).deletingLastPathComponent().appending(
                path: "../../Sources/DahliaFoundation/Skills/dahlia-guide/references/settings.md"
            ).standardizedFileURL
            let generated = catalog.referenceMarkdown()
            if ProcessInfo.processInfo.environment["DAHLIA_UPDATE_SETTINGS_REFERENCE"] == "1" {
                try generated.write(to: url, atomically: true, encoding: .utf8)
            }
            #expect(try String(contentsOf: url, encoding: .utf8) == generated)
        }
    }
#endif
