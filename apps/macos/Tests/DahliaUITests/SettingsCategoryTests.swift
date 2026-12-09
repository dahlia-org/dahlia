import DahliaFoundation
import Foundation
@testable import Dahlia
@testable import DahliaDomain
@testable import DahliaUI

#if canImport(Testing)
    import AppKit
    import SwiftUI
    import Testing

    struct SettingsCategoryTests {
        @Test
        func storageHasItsOwnSearchableAndPersistentPage() throws {
            #expect(SettingsGroup.accounts.categories.contains(.storage))
            #expect(!SettingsGroup.app.categories.contains(.storage))
            #expect(SettingsCategory.storage.label == L10n.cloudStorage)
            #expect(SettingsNavigation.visibleSelection(.storage) == .storage)
            #expect(SettingsCategory.storage.matches("Unity Catalog"))
            #expect(SettingsCategory.storage.matches("UC Volume"))
            #expect(SettingsCategory.storage.matches("Google Drive"))
            #expect(SettingsCategory.storage.matches(L10n.storageLocations))
            let suite = "StorageSettingsNavigation.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            SettingsNavigation.saveSelection(.storage, in: PreferencesAccess(defaults: defaults))
            #expect(SettingsNavigation.savedSelection(in: PreferencesAccess(defaults: defaults)) == .storage)
        }

        @Test
        func englishConnectorLabelMatchesTheDocumentedSearch() throws {
            let path = try #require(Bundle.dahliaFoundation.path(forResource: "en", ofType: "lproj"))
            let english = try #require(Bundle(path: path))
            let label = english.localizedString(forKey: "settings.agents.mcps", value: nil, table: nil)
            #expect(label == "Connectors")
            #expect(SettingsCategory.mcp.matches(L10n.agentMCPs))
        }

        @Test(arguments: ["Advanced Settings", "詳細設定"])
        func runtimePageRetainsFormerSearchNames(query: String) {
            #expect(SettingsCategory.agents.matches(query))
        }

        @Test(arguments: ["Calendar Sources", "カレンダーソース"])
        func calendarPageRetainsFormerSearchNames(query: String) {
            #expect(SettingsCategory.calendar.matches(query))
        }

        @Test
        func runtimePageIndexesItsVisibleTabTitle() {
            #expect(SettingsCategory.agents.matches(L10n.agentPiAndChatTab))
        }

        @Test
        func accountAndWorkspacePreferencesHaveSeparateDestinations() {
            // Every group below uses provider accounts, so they come first and belong to none of them.
            #expect(SettingsGroup.allCases.first?.categories == [.profile, .providers, .storage])
            #expect(SettingsGroup.meetings.categories == [.meetings, .calendar, .meetingLinks])
            #expect(SettingsGroup.data.categories == [.workspace, .backups, .search, .tracing])
            #expect(SettingsGroup.agent.categories == [.modelProvider, .mcp, .skills, .memory, .agents])
            #expect(SettingsGroup.developer.categories == [.dahliaMCP, .audioDiagnostics])
            // The page is named for what it sets, and is still found by the group's word.
            #expect(SettingsCategory.meetings.label != SettingsGroup.meetings.label)
            #expect(SettingsCategory.meetings.matches(L10n.meetings))
            #expect(SettingsCategory.mcp.matches("Gmail"))
            #expect(!SettingsCategory.agents.matches(L10n.unityGatewayMCPs))
            // Provider accounts have their own page, found by the services they sign in to.
            #expect(SettingsNavigation.visibleSelection(.providers) == .providers)
            #expect(SettingsCategory.providers.matches("Google"))
            #expect(SettingsCategory.providers.matches("Databricks"))
            // Memory has its own page; its review switch moved there from Runtime Environment.
            #expect(SettingsCategory.memory.matches(L10n.agentMemoryReviewEnabled))
            // Skill optimization and the unattended-run history are a tab of Skills.
            #expect(SettingsCategory.skills.matches(L10n.agentSkillOptimizer))
            #expect(!SettingsCategory.agents.matches(L10n.agentSkillOptimizer))
            // Calendar groups account sources and Mac-wide filters; menu bar presentation stays in Appearance.
            #expect(SettingsGroup.app.categories.contains(.appearance))
            #expect(SettingsNavigation.visibleSelection(.meetingLinks) == .meetingLinks)
            #expect(SettingsCategory.calendar.matches(L10n.calendarSources))
            #expect(!SettingsCategory.calendar.matches(L10n.menuBarCalendar))
            #expect(SettingsCategory.appearance.matches(L10n.menuBarCalendar))
            #expect(SettingsCategory.calendar.matches(L10n.calendarEventsToInclude))
            #expect(SettingsCategory.calendar.matches(L10n.appearanceEventDisplay))
            #expect(!SettingsCategory.appearance.matches(L10n.calendarEventsToInclude))
            #expect(!SettingsCategory.appearance.matches(L10n.appearanceEventDisplay))
            #expect(SettingsCategory.appearance.matches(L10n.appearanceMenuBar))
            #expect(SettingsCategory.meetingLinks.matches(L10n.meetingLinkApplications))
            #expect(!SettingsCategory.appearance.matches(L10n.meetingLinkApplications))
            #expect(SettingsCategory.agents.matches(L10n.agentPackages))
            #expect(SettingsCategory.agents.matches("npm"))
            #expect(SettingsNavigation.visibleSelection(.accountPreferences) == .meetings)
            #expect(SettingsNavigation.visibleSelection(.macInference) == .agents)
            #expect(!SettingsGroup.app.categories.contains(.macInference))
            #expect(SettingsCategory.accountPreferences.label == L10n.accountPreferences)
            #expect(SettingsNavigation.visibleSelection(.workspacePreferences) == .workspace)
            #expect(SettingsCategory.workspace.matches(L10n.summaryOutputLanguage))
            #expect(!SettingsCategory.accountPreferences.matches(L10n.summaryOutputLanguage))
            #expect(!SettingsCategory.workspace.matches(L10n.automaticRecordingProcessing))
            #expect(SettingsCategory.meetings.matches(L10n.automaticRecordingProcessing))
            #expect(!SettingsCategory.agents.matches(L10n.automaticRecordingProcessing))
            #expect(SettingsCategory.meetings.matches(L10n.screenshotInterval))
        }

        @Test
        func groupsContainEveryCategoryOnce() {
            let groupedCategories = SettingsGroup.allCases.flatMap(\.categories)
            let hiddenCategories: Set<SettingsCategory> = [
                .accountsAndWorkspaces,
                .accountPreferences,
                .workspacePreferences,
                .macInference,
                .dahliaAccounts,
                .aiSummary,
                .instructions,
                .language,
                .recordingStopDetection,
                .eventDisplay,
                .transcription,
                .liveSubtitles,
                .screenshots,
            ]
            let expectedCategories = SettingsCategory.allCases.filter { !hiddenCategories.contains($0) }

            #expect(groupedCategories.count == expectedCategories.count)
            #expect(Set(groupedCategories) == Set(expectedCategories))
        }

        @Test
        @MainActor
        func sidebarGroupsAreNotCollapsible() throws {
            var selection = SettingsCategory.general
            let host = NSHostingView(rootView: SettingsSidebarView(
                selection: Binding(get: { selection }, set: { selection = $0 }),
                onReturnToApp: {}
            ))
            host.frame = NSRect(x: 0, y: 0, width: 280, height: 700)
            host.layoutSubtreeIfNeeded()
            let outline = try #require(outlineView(in: host))
            #expect(
                outline.numberOfRows == SettingsGroup.allCases.count
                    + SettingsGroup.allCases.flatMap(\.categories).count
                    + 2
            )

            for row in 0 ..< outline.numberOfRows {
                let item = try #require(outline.item(atRow: row))
                #expect(!outline.isExpandable(item))
            }
        }

        @Test
        func everySelectionResolvesToAnAccessibleDestination() {
            #expect(SettingsNavigation.visibleSelection(.language) == .general)
            #expect(SettingsNavigation.visibleSelection(.appearance) == .appearance)
            #expect(SettingsNavigation.visibleSelection(.eventDisplay) == .calendar)
            #expect(SettingsNavigation.visibleSelection(.recordingStopDetection) == .meetings)
            #expect(SettingsNavigation.visibleSelection(.instructions) == .agents)
            #expect(SettingsNavigation.visibleSelection(.mcp) == .mcp)
            #expect(SettingsNavigation.visibleSelection(.aiSummary) == .meetings)
            #expect(SettingsNavigation.visibleSelection(.dahliaAccounts) == .agents)
            #expect(SettingsNavigation.visibleSelection(.workspace) == .workspace)
            #expect(SettingsNavigation.visibleSelection(.modelProvider) == .modelProvider)
            #expect(SettingsNavigation.visibleSelection(.calendar) == .calendar)
            #expect(SettingsNavigation.visibleSelection(.screenshots) == .meetings)

            let visible = Set(SettingsGroup.allCases.flatMap(\.categories))
            for category in SettingsCategory.allCases {
                #expect(visible.contains(SettingsNavigation.visibleSelection(category)))
            }
        }

        @Test
        func searchFindsControlsAndDoesNotDependOnTechnicalCategoryNames() {
            #expect(SettingsCategory.appearance.matches(L10n.appLanguage))
            #expect(SettingsCategory.appearance.matches(L10n.sidebarDisplayStyle))
            #expect(SettingsCategory.general.matches(L10n.appLanguages))
            #expect(!SettingsCategory.meetings.matches(L10n.batchAudioRetentionPeriod))
            #expect(SettingsCategory.general.matches(L10n.batchAudioRetentionPeriod))
            #expect(SettingsCategory.general.matches(L10n.batchTranscriptionStallTimeout))
            #expect(!SettingsCategory.backups.matches(L10n.batchAudioRetentionPeriod))
            #expect(SettingsCategory.backups.matches(L10n.backups))
            #expect(SettingsCategory.meetings.matches(L10n.liveTranscriptDraft))
            #expect(SettingsCategory.meetings.matches(L10n.transcriptionModel))
            #expect(!SettingsCategory.agents.matches(L10n.liveTranscriptDraft))
            #expect(!SettingsCategory.general.matches(L10n.automaticRecordingStop))
            #expect(SettingsCategory.meetings.matches(L10n.automaticMeetingEndRecordingStop))
            #expect(SettingsCategory.general.matches(L10n.externalMicrophoneEchoCancellation))
            #expect(SettingsCategory.meetings.matches(L10n.translationTargetLanguage))
            #expect(SettingsCategory.modelProvider.matches("  chatGPT \n "))
            #expect(SettingsCategory.calendar.matches("google"))
            #expect(SettingsCategory.meetings.matches(L10n.summaryStyle))
            #expect(!SettingsCategory.modelProvider.matches(L10n.summaryStyle))
            #expect(SettingsCategory.accountPreferences.matches(L10n.imageAnalysis))
            #expect(SettingsCategory.accountPreferences.matches(L10n.imageAnalysisEnabled))
            #expect(SettingsCategory.meetings.matches(L10n.imageAnalysisEnabled))
            #expect(!SettingsCategory.modelProvider.matches(L10n.imageAnalysisEnabled))
            #expect(SettingsCategory.modelProvider.matches(L10n.modelProvider))
            #expect(SettingsCategory.general.matches(" \n "))
            #expect(!SettingsCategory.general.matches("not-a-setting"))
            #expect(!SettingsCategory.modelProvider.matches("ChatGPT not-a-setting"))
        }

        @Test
        func savedSelectionDefaultsToGeneralAndNormalizesHiddenCategories() throws {
            let suiteName = "SettingsCategoryTests.\(UUID.v7())"
            let defaults = try #require(UserDefaults(suiteName: suiteName))
            defer { defaults.removePersistentDomain(forName: suiteName) }

            #expect(SettingsNavigation.savedSelection(in: PreferencesAccess(defaults: defaults)) == .general)

            defaults.set(SettingsCategory.instructions.rawValue, forKey: SettingsNavigation.selectedCategoryDefaultsKey)

            #expect(SettingsNavigation.savedSelection(in: PreferencesAccess(defaults: defaults)) == .agents)

            defaults.set(SettingsCategory.dahliaAccounts.rawValue, forKey: SettingsNavigation.selectedCategoryDefaultsKey)
            #expect(SettingsNavigation.savedSelection(in: PreferencesAccess(defaults: defaults)) == .agents)

            defaults.set(SettingsCategory.macInference.rawValue, forKey: SettingsNavigation.selectedCategoryDefaultsKey)
            #expect(SettingsNavigation.savedSelection(in: PreferencesAccess(defaults: defaults)) == .agents)

            defaults.set(SettingsCategory.accountsAndWorkspaces.rawValue, forKey: SettingsNavigation.selectedCategoryDefaultsKey)
            #expect(SettingsNavigation.savedSelection(in: PreferencesAccess(defaults: defaults)) == .modelProvider)

            for category in [SettingsCategory.accountPreferences, .aiSummary] {
                defaults.set(category.rawValue, forKey: SettingsNavigation.selectedCategoryDefaultsKey)
                #expect(SettingsNavigation.savedSelection(in: PreferencesAccess(defaults: defaults)) == .meetings)
            }

            defaults.set(SettingsCategory.recordingStopDetection.rawValue, forKey: SettingsNavigation.selectedCategoryDefaultsKey)
            #expect(SettingsNavigation.savedSelection(in: PreferencesAccess(defaults: defaults)) == .meetings)

            defaults.set(SettingsCategory.workspacePreferences.rawValue, forKey: SettingsNavigation.selectedCategoryDefaultsKey)
            #expect(SettingsNavigation.savedSelection(in: PreferencesAccess(defaults: defaults)) == .workspace)
        }

        @Test
        func retiredGoogleSettingsAreRemoved() throws {
            let suiteName = "SettingsCategoryTests.\(UUID.v7())"
            let defaults = try #require(UserDefaults(suiteName: suiteName))
            defer { defaults.removePersistentDomain(forName: suiteName) }
            for key in AppPreferences.retiredSettingKeys {
                defaults.set("value", forKey: key)
            }
            defaults.set(true, forKey: AppPreferences.exportBatchSummaryToWorkspaceUserDefaultsKey)

            AppPreferences.removeRetiredSettings(in: PreferencesAccess(defaults: defaults))

            #expect(AppPreferences.retiredSettingKeys.allSatisfy { defaults.object(forKey: $0) == nil })
            #expect(defaults.bool(forKey: AppPreferences.exportBatchSummaryToWorkspaceUserDefaultsKey))
        }

        @Test
        func saveSelectionPersistsVisibleCategory() throws {
            let suiteName = "SettingsCategoryTests.\(UUID.v7())"
            let defaults = try #require(UserDefaults(suiteName: suiteName))
            defer { defaults.removePersistentDomain(forName: suiteName) }

            SettingsNavigation.saveSelection(.screenshots, in: PreferencesAccess(defaults: defaults))
            #expect(defaults.string(forKey: SettingsNavigation.selectedCategoryDefaultsKey) == SettingsCategory.meetings.rawValue)

            SettingsNavigation.saveSelection(.meetingLinks, in: PreferencesAccess(defaults: defaults))
            #expect(defaults.string(forKey: SettingsNavigation.selectedCategoryDefaultsKey) == SettingsCategory.meetingLinks.rawValue)
            #expect(SettingsNavigation.savedSelection(in: PreferencesAccess(defaults: defaults)) == .meetingLinks)
        }

        @Test
        func storedCategoryIdentifiersStayStable() {
            #expect(SettingsCategory.modelProvider.rawValue == "accounts")
            #expect(SettingsCategory.accountsAndWorkspaces.rawValue == "accountsAndWorkspaces")
            #expect(SettingsCategory.dahliaAccounts.rawValue == "dahliaAccounts")
            #expect(SettingsCategory.workspace.rawValue == "workspace")
            #expect(SettingsCategory.workspacePreferences.rawValue == "workspacePreferences")
            #expect(SettingsCategory.liveSubtitles.rawValue == "liveSubtitles")
            #expect(SettingsCategory.recordingStopDetection.rawValue == "recordingStopDetection")
            #expect(SettingsCategory.mcp.rawValue == "mcp")
            #expect(SettingsCategory.audioDiagnostics.rawValue == "audioDiagnostics")
        }

        @Test
        func transcriptionModesKeepStoredIdentifiers() {
            #expect(TranscriptionMode.realtime.rawValue == "realtime")
            #expect(TranscriptionMode.batch.rawValue == "batch")
        }

        @Test
        func settingsCopyNamesTheInstruction() {
            let instructionName = "Weekly review"

            #expect(L10n.deleteInstructionConfirmation(instructionName).contains(instructionName))
        }

        @MainActor
        private func outlineView(in view: NSView) -> NSOutlineView? {
            if let outline = view as? NSOutlineView { return outline }
            return view.subviews.lazy.compactMap { outlineView(in: $0) }.first
        }
    }
#endif
