import DahliaAI
import DahliaFoundation
@testable import DahliaDomain
@testable import DahliaUI
#if canImport(Testing)
    import Foundation
    import Testing

    @MainActor
    struct MainWindowSettingsNavigationTests {
        @Test
        func helpCanCloseAndReopenWithoutChangingLocation() throws {
            let suite = "MainWindowSettingsNavigationTests.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let navigation = MainWindowNavigation(openMainWindow: {}, initialSettingsCategory: .general, settingsDefaults: defaults)
            navigation.recordNavigation(to: .projects)

            navigation.presentHelp()
            #expect(navigation.isShowingHelp)
            #expect(navigation.currentLocation == .projects)
            navigation.dismissHelp()
            #expect(!navigation.isShowingHelp)
            navigation.presentHelp()
            #expect(navigation.isShowingHelp)
            #expect(navigation.currentLocation == .projects)
        }

        @Test
        func settingsLinkClosesHelpAndPreservesLocation() throws {
            let suite = "MainWindowSettingsNavigationTests.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let navigation = MainWindowNavigation(openMainWindow: {}, initialSettingsCategory: .general, settingsDefaults: defaults)
            navigation.recordNavigation(to: .projects)
            navigation.presentHelp()

            navigation.openSettings(category: .dahliaMCP)

            #expect(!navigation.isShowingHelp)
            #expect(navigation.isShowingSettings)
            #expect(navigation.settingsCategory == .dahliaMCP)
            #expect(navigation.currentLocation == .projects)
        }

        @Test(arguments: [PiRuntimeError.piCommandNotFound(nil), .piCommandNotFound("/missing/pi")])
        func missingPiRecoveryOpensInstallationControls(error: PiRuntimeError) throws {
            let suite = "MainWindowSettingsNavigationTests.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let message = try #require(error.errorDescription)
            let view = ChatErrorView(message: message, onRetry: {})
            #expect(view.recoverySettingsCategories == [.agents])
            let navigation = MainWindowNavigation(openMainWindow: {}, initialSettingsCategory: .general, settingsDefaults: defaults)
            for previousTab in AgentSettingsView.Tab.allCases {
                navigation.agentSettingsTab = previousTab
                try navigation.openSettings(category: #require(view.recoverySettingsCategories.first))
                #expect(navigation.settingsCategory == .agents)
                #expect(navigation.agentSettingsTab == .general)
            }
        }

        @Test
        func chatRecoveryKeepsProviderAndModelDestinations() {
            #expect(ChatErrorView(message: L10n.piNotLoggedIn, onRetry: {}).recoverySettingsCategories == [.providers, .modelProvider])
            #expect(ChatErrorView(message: L10n.piTurnFailed, onRetry: {}).recoverySettingsCategories == [.providers, .modelProvider])
        }

        @Test(arguments: ["en", "ja"])
        func genericReadinessGuidanceMatchesModelRecovery(language: String) throws {
            let path = try #require(Bundle.dahliaFoundation.path(forResource: language, ofType: "lproj"))
            let localized = try #require(Bundle(path: path))
            let message = localized.localizedString(
                forKey: "The selected AI account is not ready. Open Accounts and Workspaces in Settings and finish its configuration.",
                value: nil, table: nil
            )
            let models = localized.localizedString(forKey: "settings.agents.models", value: nil, table: nil)
            #expect(message.contains(models))
            #expect(ChatErrorView(message: message, onRetry: {}).recoverySettingsCategories == [.providers, .modelProvider])
            #expect(ChatErrorView(message: L10n.piNotLoggedIn, onRetry: {}).recoverySettingsCategories == [.providers, .modelProvider])
        }

        @Test
        func meetingsStartWithProcessingFlowAndKeepItWhenReturningFromWorkspaceSettings() throws {
            let suite = "MainWindowSettingsNavigationTests.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let navigation = MainWindowNavigation(openMainWindow: {}, initialSettingsCategory: .general, settingsDefaults: defaults)
            navigation.openSettings(category: .meetings)
            navigation.meetingProcessingSelection = .workspace

            navigation.openSettings(category: .workspace)
            #expect(navigation.settingsCategory == .workspace)
            navigation.openSettings(category: .meetings)
            #expect(navigation.settingsCategory == .meetings)
            #expect(navigation.meetingProcessingSelection == .workspace)
        }

        @Test
        func settingsPresentationPreservesCurrentAppLocation() {
            let navigation = MainWindowNavigation(
                openMainWindow: {},
                initialSettingsCategory: .general
            )
            navigation.recordNavigation(to: .projects)

            navigation.openSettings(category: .calendar)

            #expect(navigation.isShowingSettings)
            #expect(navigation.settingsCategory == .calendar)
            #expect(navigation.section == .projects)
            #expect(navigation.currentLocation == .projects)

            navigation.dismissSettings()

            #expect(!navigation.isShowingSettings)
            #expect(navigation.section == .projects)
            #expect(navigation.currentLocation == .projects)
        }

        @Test
        func appIntegrationsOpensMCPSettingsAndPreservesChat() throws {
            let suite = "MainWindowSettingsNavigationTests.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            var observedCategory: SettingsCategory?
            var navigation: MainWindowNavigation?
            let subject = MainWindowNavigation(
                openMainWindow: {
                    observedCategory = navigation?.settingsCategory
                },
                initialSettingsCategory: .general,
                settingsDefaults: defaults
            )
            navigation = subject
            subject.recordNavigation(to: .chat)

            subject.openSettings(category: .mcp)

            #expect(subject.isShowingSettings)
            #expect(observedCategory == .mcp)
            #expect(subject.currentLocation == .chat)

            subject.dismissSettings()

            #expect(!subject.isShowingSettings)
            #expect(subject.currentLocation == .chat)
        }

        @Test
        func eventDisplayLinkOpensCalendarOnItsTab() {
            let navigation = MainWindowNavigation(openMainWindow: {}, initialSettingsCategory: .general)
            #expect(navigation.calendarTab == .sources)

            navigation.openSettings(category: .eventDisplay)

            #expect(navigation.settingsCategory == .calendar)
            #expect(navigation.calendarTab == .eventDisplay)
            #expect(navigation.appearanceTab == .general)

            navigation.openSettings()
            #expect(navigation.calendarTab == .eventDisplay)

            navigation.openSettings(category: .calendar)
            #expect(navigation.settingsCategory == .calendar)
            #expect(navigation.calendarTab == .sources)
        }

        @Test(arguments: [SettingsCategory.accountPreferences, .aiSummary])
        func summaryLinksOpenTheSummaryStep(category: SettingsCategory) {
            let navigation = MainWindowNavigation(openMainWindow: {}, initialSettingsCategory: .general)
            navigation.openSettings(category: category)
            #expect(navigation.settingsCategory == .meetings)
            #expect(navigation.meetingProcessingSelection == .summary)
        }

        @Test(arguments: [
            (SettingsCategory.accountPreferences, MeetingProcessingFlow.Node.summary),
            (.aiSummary, .summary),
            (.transcription, .transcription),
            (.recordingStopDetection, .transcription),
            (.liveSubtitles, .liveTranscription),
            (.screenshots, .screenshots),
        ], [false, true])
        func initialProcessingAliasesRestoreTheirStep(
            destination: (category: SettingsCategory, step: MeetingProcessingFlow.Node),
            useInitialCategory: Bool
        ) throws {
            let suite = "MainWindowSettingsNavigationTests.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set(destination.category.rawValue, forKey: SettingsNavigation.selectedCategoryDefaultsKey)

            let navigation = MainWindowNavigation(
                openMainWindow: {},
                initialSettingsCategory: useInitialCategory ? destination.category : nil,
                settingsDefaults: defaults
            )

            #expect(navigation.settingsCategory == .meetings)
            #expect(navigation.meetingProcessingSelection == destination.step)
            navigation.openSettings()
            #expect(navigation.meetingProcessingSelection == destination.step)
        }

        @Test
        func inferenceAndMCPLinksOpenTheirAgentPages() {
            let navigation = MainWindowNavigation(openMainWindow: {}, initialSettingsCategory: .general)
            navigation.openSettings(category: .accountsAndWorkspaces)
            #expect(navigation.settingsCategory == .modelProvider)

            navigation.openSettings(category: .mcp)
            #expect(navigation.settingsCategory == .mcp)

            navigation.agentSettingsTab = .security
            navigation.openSettings()
            #expect(navigation.agentSettingsTab == .security)
        }

        @Test
        func formerRecordingPagesSelectTheirProcessingStep() {
            let navigation = MainWindowNavigation(openMainWindow: {}, initialSettingsCategory: .general)
            navigation.openSettings(category: .screenshots)
            #expect(navigation.settingsCategory == .meetings)
            #expect(navigation.meetingProcessingSelection == .screenshots)

            navigation.openSettings(category: .liveSubtitles)
            #expect(navigation.meetingProcessingSelection == .liveTranscription)

            navigation.openSettings(category: .recordingStopDetection)
            #expect(navigation.meetingProcessingSelection == .transcription)

            navigation.openSettings(category: .meetingLinks)
            navigation.openSettings(category: .transcription)
            #expect(navigation.meetingProcessingSelection == .transcription)

            navigation.openSettings(category: .meetingLinks)
            #expect(navigation.settingsCategory == .meetingLinks)
        }

        @Test(arguments: [SettingsCategory.agents, .macInference, .dahliaAccounts])
        func setupLinksOpenGeneralFromEveryAITab(category: SettingsCategory) {
            let navigation = MainWindowNavigation(openMainWindow: {}, initialSettingsCategory: .general)
            for previousTab in AgentSettingsView.Tab.allCases {
                navigation.agentSettingsTab = previousTab
                navigation.openSettings(category: category)
                #expect(navigation.settingsCategory == .agents)
                #expect(navigation.agentSettingsTab == .general)
            }
        }

        @Test
        func providerSetupOpensTheModelsPage() {
            let navigation = MainWindowNavigation(openMainWindow: {}, initialSettingsCategory: .general)
            navigation.openSettings(category: .modelProvider)
            #expect(navigation.settingsCategory == .modelProvider)
            #expect(AgentSettingsView.Tab.allCases == [.general, .packages, .security])
        }

        @Test
        func openingSettingsPublishesPresentationBeforeOpeningMainWindow() {
            var observedPresentation = false
            var navigation: MainWindowNavigation?
            let subject = MainWindowNavigation(
                openMainWindow: { observedPresentation = navigation?.isShowingSettings == true },
                initialSettingsCategory: .general
            )
            navigation = subject

            subject.openSettings()

            #expect(observedPresentation)
        }

        @Test
        func openingWorkspaceSettingsPreservesCurrentAppLocation() {
            let meetingID = UUID.v7()
            let navigation = MainWindowNavigation(
                openMainWindow: {},
                initialSettingsCategory: .general
            )
            navigation.recordNavigation(to: .meeting(meetingID))

            navigation.openSettings(category: .workspace)

            #expect(navigation.isShowingSettings)
            #expect(navigation.settingsCategory == .workspace)
            #expect(navigation.currentLocation == .meeting(meetingID))
        }

        @Test
        func explicitMainDestinationDismissesSettings() {
            let navigation = MainWindowNavigation(
                openMainWindow: {},
                initialSettingsCategory: .general
            )
            navigation.openSettings()

            navigation.openProjects()

            #expect(!navigation.isShowingSettings)
            #expect(navigation.section == .projects)
        }

        @Test
        func openingUnprocessedRecordingsFromSettingsSelectsDestinationAndDismissesSettings() {
            let navigation = MainWindowNavigation(
                openMainWindow: {},
                initialSettingsCategory: .backups
            )
            navigation.recordNavigation(to: .projects)
            navigation.openSettings()

            navigation.openUnprocessedRecordings()

            #expect(!navigation.isShowingSettings)
            #expect(navigation.section == .meetings)
            #expect(navigation.currentLocation == .unprocessedRecordings)
        }

        @Test
        func changingWorkspaceWhileSettingsAreVisibleResetsThePreservedLocation() {
            let navigation = MainWindowNavigation(
                openMainWindow: {},
                initialSettingsCategory: .general
            )
            navigation.recordNavigation(to: .meeting(UUID.v7()))
            navigation.openSettings()

            navigation.changeWorkspace(to: UUID.v7())
            navigation.dismissSettings()

            #expect(navigation.currentLocation == .upcomingSchedule)
            #expect(navigation.section == .meetings)
            #expect(!navigation.canGoBack)
            #expect(!navigation.canGoForward)
        }
    }
#endif
