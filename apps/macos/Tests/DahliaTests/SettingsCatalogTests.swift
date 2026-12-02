#if canImport(Testing)
    import Foundation
    import Testing
    @testable import Dahlia

    struct SettingsCatalogTests {
        /// Inventory destinations against their owning controls, including hidden tabs and processing steps.
        @MainActor @Test func everySettingsDestinationShowsItsControlFromPreviousTabs() throws {
            let suite = "SettingsCatalogNavigation.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let navigation = MainWindowNavigation(openMainWindow: {}, initialSettingsCategory: .general, settingsDefaults: defaults)
            let pages: [(SettingsCategory, [String])] = [
                (.appearance, ["appearance.theme", "appearance.language", "appearance.textSize", "appearance.chatWidth", "appearance.mainWidth",
                               "appearance.sidebarStyle", "appearance.menuBar.todayEvents", "appearance.menuBar.eventTitle", "appearance.menuBar.countdown"]),
                (.general, ["appearance.languageScope", "appearance.enabledLanguages", "general.audioRetention", "meetings.meetingDetection",
                            "meetings.echoCancellation", "meetings.stallTimeout", "meetings.microphoneNotifications", "meetings.calendarNotifications",
                            "meetings.notificationPresentation", "general.artifactsBeta"]),
                (.calendar, ["calendar.sources", "calendar.selection", "calendar.allDay", "calendar.withoutOtherAttendees",
                             "calendar.withoutMeetingURL", "calendar.unconfirmed", "calendar.declined", "calendar.outOfOffice"]),
                (.meetingLinks, ["meetingLinks.default", "meetingLinks.googleMeet", "meetingLinks.zoom", "meetingLinks.teams", "meetingLinks.slack"]),
                (.meetings, ["summary.style", "summary.model", "summary.reasoningEffort", "summary.imageModel", "summary.imageAnalysis",
                             "summary.imageFallbackModel", "summary.fallbackModel", "summary.detailLevel", "summary.export",
                             "workspace.automaticProcessing", "workspace.liveTranscriptDraft", "meetings.transcriptionLanguage",
                             "meetings.automaticLanguageDetection", "meetings.automaticStop", "meetings.liveSubtitles", "meetings.liveSubtitleLanguage",
                             "meetings.subtitleTranslation", "meetings.subtitleTranslationLanguage", "meetings.subtitleSource", "meetings.subtitleSegments",
                             "meetings.screenshotInterval", "meetings.adaptiveScreenshots", "meetings.screenshotThreshold", "meetings.screenshotSharedRegion",
                             "meetings.screenshotCrop", "meetings.screenshotWindow"]),
                (.workspace, ["workspace.outputLanguage"]),
                (.backups, ["backups.destination"]),
                (.memory, ["agents.memory", "agents.memoryReview", "agents.memoryInterval", "agents.memoryModel", "agents.memoryEffort"]),
                (.agents, ["agents.webSearch", "summary.customInstructions", "agents.customInstructions", "agents.autoReviewModel", "agents.autoReviewTriage",
                           "agents.fileAccess", "agents.workingDirectory", "agents.environment", "agents.managedPi", "agents.deliveryMode",
                           "agents.continueAfterRestart", "agents.registry", "agents.packages"]),
                (.skills, ["agents.skillReview", "agents.skillInterval", "agents.skillModel", "agents.skillEffort", "agents.curator", "agents.curatorInterval",
                           "agents.curatorArchive", "agents.curatorConsolidate", "agents.curatorModel", "agents.curatorEffort"]),
                (.modelProvider, ["agents.modelVisibility"]),
                (.profile, ["agents.profilePath"]),
                (.tracing, ["tracing.content", "tracing.destination"]),
                (.search, ["search.ranking"]),
                (.providers, ["providers.accounts"]),
            ]
            let manualIDs: Set<String> = ["meetings.liveCanvas", "summary.afterTranscription", "workspace.processingLocation", "agents.chatModel", "agents.chatEffort", "agents.approvalMethod"]
            let panelIDs: Set<String> = ["agent.language", "agent.intakeModel", "agent.intakeEffort", "agent.unattendedModel", "agent.unattendedEffort",
                                         "agent.smartRouting", "agent.workerApproval", "agent.workerDeniedTools"]
            let expectedIDs = Set(pages.flatMap(\.1)).union(manualIDs).union(panelIDs)
            #expect(expectedIDs == Set(SettingsCatalog.entries.map(\.id)))
            for entry in SettingsCatalog.entries where manualIDs.contains(entry.id) { #expect(entry.manualInstructions != nil) }
            for entry in SettingsCatalog.entries where panelIDs.contains(entry.id) { #expect(entry.page == nil) }
            let entries = Dictionary(uniqueKeysWithValues: SettingsCatalog.entries.map { ($0.id, $0) })
            for (category, ids) in pages {
                for id in ids {
                    let entry = try #require(entries[id])
                    for previousTab in AppearanceSettingsView.Tab.allCases {
                        navigation.appearanceTab = previousTab
                        navigation.agentSettingsTab = .security
                        navigation.calendarTab = .eventDisplay
                        navigation.meetingProcessingSelection = .workspace
                        entry.openSettings(in: navigation)
                        #expect(navigation.isShowingSettings)
                        #expect(navigation.settingsCategory == category, "\(id)")
                        if category == .appearance {
                            #expect(navigation.appearanceTab == (id.hasPrefix("appearance.menuBar.") ? .menuBar : .general), "\(id)")
                        }
                        if category == .calendar {
                            #expect(navigation.calendarTab == (["calendar.sources", "calendar.selection"].contains(id) ? .sources : .eventDisplay), "\(id)")
                        }
                        if category == .agents {
                            let packages = ["agents.webSearch", "agents.autoReviewModel", "agents.autoReviewTriage", "agents.packages"]
                            let security = ["agents.fileAccess", "agents.workingDirectory"]
                            #expect(navigation.agentSettingsTab == (packages.contains(id) ? .packages : security.contains(id) ? .security : .general), "\(id)")
                        }
                        if category == .meetings {
                            let expected: MeetingProcessingFlow.Node
                            if ["summary.imageModel", "summary.imageAnalysis", "summary.imageFallbackModel"].contains(id) {
                                expected = .imageAnalysis
                            } else if id.hasPrefix("meetings.screenshot") || id == "meetings.adaptiveScreenshots" {
                                expected = .screenshots
                            } else if id.hasPrefix("meetings.subtitle") || id.hasPrefix("meetings.liveSubtitle") || id == "workspace.liveTranscriptDraft" {
                                expected = .liveTranscription
                            } else if ["meetings.transcriptionLanguage", "meetings.automaticLanguageDetection", "meetings.automaticStop",
                                       "summary.export", "workspace.automaticProcessing"].contains(id) {
                                expected = .transcription
                            } else {
                                expected = .summary
                            }
                            #expect(navigation.meetingProcessingSelection == expected, "\(id)")
                        }
                    }
                }
            }
        }

        /// Widening what AI may change is a review decision: each new ID must meet the catalog's conditions.
        @Test func aiChangesOnlyTheReviewedSettings() {
            let changeable = SettingsCatalog.entries.filter(\.isChangeable).map(\.id)
            #expect(changeable == [
                "appearance.theme", "appearance.language", "appearance.textSize", "appearance.chatWidth", "appearance.mainWidth",
                "appearance.menuBar.todayEvents", "appearance.menuBar.eventTitle", "appearance.menuBar.countdown",
                "general.artifactsBeta",
                "calendar.allDay", "calendar.withoutOtherAttendees", "calendar.withoutMeetingURL", "calendar.unconfirmed",
                "calendar.declined", "calendar.outOfOffice",
                "meetingLinks.default", "meetingLinks.googleMeet", "meetingLinks.zoom", "meetingLinks.teams", "meetingLinks.slack",
                "summary.style", "summary.model", "summary.reasoningEffort", "summary.fallbackModel", "summary.imageModel",
                "summary.imageFallbackModel", "workspace.outputLanguage",
                "agent.language", "agent.intakeModel", "agent.intakeEffort", "agent.unattendedModel", "agent.unattendedEffort",
            ])
        }

        @Test func connectionInspectionIsOutsideTheSettingsCatalog() {
            let ids = Set(SettingsCatalog.entries.map(\.id))
            #expect(!ids.contains("agents.connectors"))
            #expect(!ids.contains { $0.lowercased().contains("omnigent") })
        }

        @Test func everyReadOnlySettingSaysWhyAndHasNoWriter() {
            #expect(Set(SettingsCatalog.entries.map(\.id)).count == SettingsCatalog.entries.count)
            for entry in SettingsCatalog.entries {
                switch entry.access {
                case let .main(_, write): #expect((write == nil) == (entry.rule != nil), "\(entry.id)")
                case let .agent(_, write): #expect((write == nil) == (entry.rule != nil), "\(entry.id)")
                case .workspace: #expect(entry.rule == nil, "\(entry.id)")
                case .loaded: #expect(entry.rule != nil, "\(entry.id)")
                }
            }
            let rules = Dictionary(uniqueKeysWithValues: SettingsCatalog.entries.map { ($0.id, $0.rule) })
            #expect(rules["general.audioRetention"] == .irreversible)
            #expect(rules["meetings.liveSubtitles"] == .recording)
            #expect(rules["meetings.liveCanvas"] == .sideEffect)
            #expect(rules["meetings.transcriptionLanguage"] == .recording)
            #expect(rules["workspace.processingLocation"] == .dataFlow)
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
            let url = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources/Dahlia/Models/AppSettings.swift")
                .standardizedFileURL
            let source = try String(contentsOf: url, encoding: .utf8).components(separatedBy: "final class AppSettings")[1]
                .components(separatedBy: "extension UserDefaults")[0]
            let declarations = [#/static let (\w*Key)\s*=/#, #/@AppStorage\("([^"]+)"\)/#]
                .flatMap { expression in source.matches(of: expression).map { String($0.output.1) } }
            let ids = Set(SettingsCatalog.entries.map(\.id))
            for key in declarations {
                let disposition = try #require(SettingsCatalog.appSettingsInventory[key], "Missing catalog inventory: \(key)")
                #expect(disposition.hasPrefix("state:") || ids.contains(disposition), "\(key): \(disposition)")
            }
        }

        /// `dahlia-guide` ships the catalog as a file for AIs without the tools. Regenerate it with
        /// `DAHLIA_UPDATE_SETTINGS_REFERENCE=1 swift test --filter SettingsCatalogTests`.
        @Test func guideReferenceMatchesTheCatalog() throws {
            let url = URL(filePath: #filePath).deletingLastPathComponent().appending(
                path: "../../Sources/DahliaRuntimeSupport/Skills/dahlia-guide/references/settings.md"
            ).standardizedFileURL
            let generated = SettingsCatalog.referenceMarkdown()
            if ProcessInfo.processInfo.environment["DAHLIA_UPDATE_SETTINGS_REFERENCE"] == "1" {
                try generated.write(to: url, atomically: true, encoding: .utf8)
            }
            #expect(try String(contentsOf: url, encoding: .utf8) == generated)
        }
    }
#endif
