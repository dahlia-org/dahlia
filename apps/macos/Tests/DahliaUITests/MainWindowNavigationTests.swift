import DahliaFoundation
@testable import DahliaUI
#if canImport(Testing)
    import Foundation
    import Testing

    @MainActor
    struct MainWindowNavigationTests {
        @Test
        func pendingNavigationSurvivesChatDraftBinding() async {
            let navigation = MainWindowNavigation(openMainWindow: {})
            let sessionID = ChatSessionID()
            navigation.resetNavigationHistory(to: .chatDraft(accountID: "local", sessionID: sessionID))
            let generation = navigation.navigationGeneration
            let gate = NavigationValidationGate()
            let lookup = Task {
                await gate.wait()
                return navigation.navigationGeneration == generation
            }

            navigation.bindChatThread(accountID: "local", threadID: "saved", sessionID: sessionID)
            navigation.bindCurrentChatThread(accountID: "local", threadID: "saved", sessionID: sessionID)
            await gate.release()

            #expect(await lookup.value)
            #expect(navigation.currentLocation == .chatThread(accountID: "local", threadID: "saved"))
            #expect(!navigation.canGoBack)
        }

        @Test
        func chatBindingDoesNotCancelAnAcceptedHistoryNavigation() async {
            let navigation = MainWindowNavigation(openMainWindow: {})
            let sessionID = ChatSessionID()
            navigation.resetNavigationHistory(to: .inbox)
            navigation.recordNavigation(to: .chatDraft(accountID: "local", sessionID: sessionID))

            await navigation.goBack(validatingWith: { _ in
                navigation.bindCurrentChatThread(accountID: "local", threadID: "saved", sessionID: sessionID)
                #expect(navigation.isNavigatingHistory)
                return true
            }, restoringWith: { _ in })

            #expect(navigation.currentLocation == .inbox)
            #expect(!navigation.isNavigatingHistory)
        }

        @Test
        func draftEditsAndMaterializationPreserveNavigationIntent() {
            let navigation = MainWindowNavigation(openMainWindow: {})
            var draft = DraftMeeting(id: .v7(), title: "Planning")
            navigation.resetNavigationHistory(to: .meetingDraft(draft, noteText: ""))
            let generation = navigation.navigationGeneration

            draft.title = "Updated planning"
            navigation.updateDraftNavigation(draft, noteText: "Notes")
            navigation.replaceDraftNavigation(draftID: draft.id, with: .v7())

            #expect(navigation.navigationGeneration == generation)
            navigation.resetNavigationHistory(to: .chat)
            let chatGeneration = navigation.navigationGeneration
            navigation.bindCurrentChatThread(accountID: "local", threadID: "saved")
            navigation.bindCurrentChatThread(accountID: "local", threadID: "saved")
            #expect(navigation.navigationGeneration == chatGeneration)
        }

        @Test(arguments: [MainWindowLocation.inbox, .projects, .meeting(.v7()), .chatThread(accountID: "local", threadID: "other")])
        func returningToOriginDoesNotRevivePendingNavigation(_ destination: MainWindowLocation) async {
            let navigation = MainWindowNavigation(openMainWindow: {})
            let origin = MainWindowLocation.chatThread(accountID: "local", threadID: "origin")
            navigation.resetNavigationHistory(to: origin)
            let generation = navigation.navigationGeneration
            let gate = NavigationValidationGate()
            let lookup = Task {
                await gate.wait()
                return navigation.navigationGeneration == generation
            }

            navigation.recordNavigation(to: destination)
            navigation.recordNavigation(to: origin)
            await gate.release()

            #expect(!(await lookup.value))
            #expect(navigation.currentLocation == origin)
        }

        @Test
        func sectionChangesInvalidatePendingNavigationBeforeHistoryCatchesUp() {
            let navigation = MainWindowNavigation(openMainWindow: {})
            navigation.resetNavigationHistory(to: .chat)
            let generation = navigation.navigationGeneration
            navigation.showMeetings()
            #expect(navigation.navigationGeneration != generation)
            let meetingsGeneration = navigation.navigationGeneration
            navigation.showProjects()
            #expect(navigation.navigationGeneration != meetingsGeneration)
            let projectsGeneration = navigation.navigationGeneration
            navigation.showProjects()
            #expect(navigation.navigationGeneration == projectsGeneration)
            navigation.recordNavigation(to: .chat)
            #expect(navigation.navigationGeneration != projectsGeneration)
        }

        @Test
        func historyTraversalInvalidatesPendingNavigationButSameLocationObservationDoesNot() async {
            let navigation = MainWindowNavigation(openMainWindow: {})
            navigation.recordNavigation(to: .inbox)
            let generation = navigation.navigationGeneration
            navigation.recordNavigation(to: .inbox)
            #expect(navigation.navigationGeneration == generation)
            await navigateBack(navigation)
            #expect(navigation.navigationGeneration != generation)
            let backGeneration = navigation.navigationGeneration
            await navigateForward(navigation)
            #expect(navigation.navigationGeneration != backGeneration)
            let forwardGeneration = navigation.navigationGeneration
            navigation.changeWorkspace(to: .v7())
            #expect(navigation.navigationGeneration != forwardGeneration)
        }

        @Test
        func developmentLaunchOpensTheSavedSettingsCategoryOnlyWhenRequested() throws {
            let suiteName = "MainWindowNavigationTests-\(UUID.v7())"
            let defaults = try #require(UserDefaults(suiteName: suiteName))
            defer { defaults.removePersistentDomain(forName: suiteName) }
            SettingsNavigation.saveSelection(.calendar, in: PreferencesAccess(defaults: defaults))

            for (environment, shouldOpen) in [
                (["DAHLIA_RUNTIME_PROFILE": "development", "DAHLIA_DEV_OPEN_SETTINGS": "1"], true),
                (["DAHLIA_RUNTIME_PROFILE": "development"], false),
                (["DAHLIA_DEV_OPEN_SETTINGS": "1"], false),
                (["DAHLIA_RUNTIME_PROFILE": "production", "DAHLIA_DEV_OPEN_SETTINGS": "1"], false),
            ] {
                let navigation = MainWindowNavigation(
                    openMainWindow: {},
                    settingsDefaults: defaults,
                    launchEnvironment: environment
                )
                #if DEBUG
                    #expect(navigation.isShowingSettings == shouldOpen)
                #else
                    #expect(!navigation.isShowingSettings)
                #endif
                #expect(navigation.settingsCategory == .calendar)
            }
        }

        @Test func bindingDraftRewritesBackAndForwardEntriesAndSurvivesWorkspaceSwitch() async {
            let navigation = MainWindowNavigation(openMainWindow: {})
            let id = ChatSessionID()
            let draft = MainWindowLocation.chatDraft(accountID: "local", sessionID: id)
            let thread = MainWindowLocation.chatThread(accountID: "local", threadID: "started")
            navigation.recordNavigation(to: draft)
            navigation.recordNavigation(to: .projects)
            navigation.recordNavigation(to: draft)
            navigation.bindCurrentChatThread(accountID: "local", threadID: "started", sessionID: id)
            #expect(navigation.currentLocation == thread)
            #expect(!navigation.backHistory.contains(draft))
            await navigation.goBack(validatingWith: { _ in true }, restoringWith: { _ in })
            #expect(navigation.forwardHistory == [thread])
            navigation.changeWorkspace(to: .v7())
            #expect(navigation.backHistory == [thread])
            #expect(navigation.forwardHistory == [thread])
        }

        @Test
        func switchesBetweenMeetingAndProjectSections() {
            let navigation = MainWindowNavigation(openMainWindow: {})

            #expect(navigation.section == .meetings)

            navigation.showProjects()
            #expect(navigation.section == .projects)

            navigation.showMeetings()
            #expect(navigation.section == .meetings)

            navigation.recordNavigation(to: .chat)
            #expect(navigation.section == .chat)
        }

        @Test
        func sidebarTabChangesOnlyTheSidebarAndNavigationNeverChangesIt() async {
            let navigation = MainWindowNavigation(openMainWindow: {})
            #expect(navigation.sidebarTab == .meetings)
            #expect(MainSidebarTab.allCases == [.meetings, .projects, .chat])
            #expect(MainSidebarTab.allCases.map(\.shortcutKey) == ["1", "2", "3"])
            #expect(navigation.meetingSidebarDisplayMode == .chronological)

            navigation.sidebarTab = .projects
            #expect(navigation.meetingSidebarDisplayMode == .byProject)
            #expect(navigation.section == .meetings)
            #expect(navigation.currentLocation == .upcomingSchedule)

            navigation.sidebarTab = .chat
            #expect(navigation.section == .meetings)
            #expect(navigation.meetingSidebarDisplayMode == .chronological)

            navigation.recordNavigation(to: .projects)
            navigation.recordNavigation(to: .meeting(.v7()))
            await navigateBack(navigation)
            navigation.changeWorkspace(to: .v7())
            #expect(navigation.sidebarTab == .chat)
        }

        @Test
        func navigatesBackwardAndForwardThroughChat() async {
            let navigation = MainWindowNavigation(openMainWindow: {})
            navigation.recordNavigation(to: .chat)
            navigation.recordNavigation(to: .projects)

            await navigateBack(navigation)
            #expect(navigation.currentLocation == .chat)
            #expect(navigation.section == .chat)

            await navigateForward(navigation)
            #expect(navigation.currentLocation == .projects)
            #expect(navigation.section == .projects)
        }

        @Test
        func inboxSurvivesWorkspaceChangesAndRestoresThroughHistory() async {
            let navigation = MainWindowNavigation(openMainWindow: {})
            navigation.recordNavigation(to: .inbox)
            #expect(navigation.section == .inbox)
            #expect(navigation.currentLocation.isWorkspaceIndependent)
            navigation.changeWorkspace(to: .v7())
            #expect(navigation.currentLocation == .inbox)
            let thread = MainWindowLocation.chatThread(accountID: "local", threadID: "agent-thread")
            navigation.recordNavigation(to: thread)
            await navigateBack(navigation)
            #expect(navigation.currentLocation == .inbox && navigation.section == .inbox)
            await navigateForward(navigation)
            #expect(navigation.currentLocation == thread)
            navigation.showMeetings()
            navigation.changeWorkspace(to: .v7())
            #expect(navigation.currentLocation == .upcomingSchedule)
        }

        @Test
        func meetingActivationFromChatRecordsTheMeetingAndPreservesChatInHistory() async {
            let navigation = MainWindowNavigation(openMainWindow: {})
            let meetingID = UUID.v7()
            navigation.recordNavigation(to: .chat)

            navigation.recordMeetingActivationFromChat(meetingID, isShowingChat: false)
            #expect(navigation.currentLocation == .chat)

            navigation.showMeetings()
            navigation.recordMeetingActivationFromChat(meetingID, isShowingChat: true)
            #expect(navigation.currentLocation == .meeting(meetingID))

            await navigateBack(navigation)
            #expect(navigation.currentLocation == .chat)
        }

        @Test
        func changingWorkspaceKeepsTheShownConversationAndChatHistory() async {
            let navigation = MainWindowNavigation(openMainWindow: {})
            let first = MainWindowLocation.chatThread(accountID: "local", threadID: "first")
            let second = MainWindowLocation.chatThread(accountID: "local", threadID: "second")
            let meeting = MainWindowLocation.meeting(.v7())
            navigation.resetNavigationHistory(to: first)
            navigation.recordNavigation(to: meeting)
            navigation.recordNavigation(to: first)
            navigation.recordNavigation(to: .projects)
            navigation.recordNavigation(to: second)

            navigation.changeWorkspace(to: .v7())

            // The meeting and projects of the previous Workspace leave; the repeats they separated collapse into one.
            #expect(navigation.currentLocation == second)
            #expect(navigation.section == .chat)
            await navigateBack(navigation)
            #expect(navigation.currentLocation == first)
            #expect(!navigation.canGoBack)
            #expect(navigation.canGoForward)
        }

        @Test
        func changingWorkspaceFromAnotherSectionKeepsOnlyChatHistory() async {
            let navigation = MainWindowNavigation(openMainWindow: {})
            let thread = MainWindowLocation.chatThread(accountID: "local", threadID: "thread")
            navigation.resetNavigationHistory(to: .projects)
            navigation.recordNavigation(to: thread)
            navigation.recordNavigation(to: .meeting(.v7()))

            navigation.changeWorkspace(to: .v7())

            #expect(navigation.currentLocation == .upcomingSchedule)
            await navigateBack(navigation)
            #expect(navigation.currentLocation == thread)
            #expect(!navigation.canGoBack)
        }

        @Test
        func persistsWorkspaceScopedPinOrder() throws {
            let suiteName = "MainWindowNavigationTests-\(UUID.v7())"
            let defaults = try #require(UserDefaults(suiteName: suiteName))
            defer { defaults.removePersistentDomain(forName: suiteName) }
            let firstWorkspace = UUID.v7()
            let secondWorkspace = UUID.v7()
            let firstProject = UUID.v7()
            let secondProject = UUID.v7()
            let navigation = MainWindowNavigation(openMainWindow: {}, settingsDefaults: defaults)

            navigation.toggleProjectPin(firstProject, workspaceId: firstWorkspace)
            navigation.toggleProjectPin(secondProject, workspaceId: firstWorkspace)
            navigation.toggleProjectPin(firstProject, workspaceId: secondWorkspace)

            let restored = MainWindowNavigation(openMainWindow: {}, settingsDefaults: defaults)
            #expect(restored.pinnedProjectIDs(workspaceId: firstWorkspace) == [secondProject, firstProject])
            #expect(restored.pinnedProjectIDs(workspaceId: secondWorkspace) == [firstProject])
        }

        @Test
        func readsLegacyWorkspaceScopedProjectAppearancesAndDefaultsInvalidValues() throws {
            let suiteName = "MainWindowNavigationTests-\(UUID.v7())"
            let defaults = try #require(UserDefaults(suiteName: suiteName))
            defer { defaults.removePersistentDomain(forName: suiteName) }
            let firstWorkspace = UUID.v7()
            let secondWorkspace = UUID.v7()
            let project = UUID.v7()
            let validProject = UUID.v7()
            let appearance = ProjectAppearance(icon: .music, color: .purple)
            let navigation = MainWindowNavigation(openMainWindow: {}, settingsDefaults: defaults)

            #expect(navigation.projectAppearance(projectId: project, workspaceId: firstWorkspace) == .default)
            try defaults.set(JSONEncoder().encode([firstWorkspace.uuidString: [project.uuidString: appearance]]), forKey: "projectAppearances")

            let restored = MainWindowNavigation(openMainWindow: {}, settingsDefaults: defaults)
            #expect(restored.projectAppearance(projectId: project, workspaceId: firstWorkspace) == appearance)
            #expect(restored.projectAppearance(projectId: project, workspaceId: secondWorkspace) == .default)

            defaults.set(
                Data(
                    #"{"\#(firstWorkspace.uuidString)":{"\#(project.uuidString)":{"icon":"unknown","color":"blue"},"\#(validProject.uuidString)":{"icon":"music.note","color":"purple"}}}"#
                        .utf8
                ),
                forKey: "projectAppearances"
            )
            let invalidRestored = MainWindowNavigation(openMainWindow: {}, settingsDefaults: defaults)
            #expect(invalidRestored.projectAppearance(projectId: project, workspaceId: firstWorkspace) == .default)
            #expect(invalidRestored.projectAppearance(projectId: validProject, workspaceId: firstWorkspace) == appearance)
        }

        @Test
        func persistsWorkspaceScopedProjectDetailDisplayMode() throws {
            let suiteName = "MainWindowNavigationTests-\(UUID.v7())"
            let defaults = try #require(UserDefaults(suiteName: suiteName))
            defer { defaults.removePersistentDomain(forName: suiteName) }
            let firstWorkspace = UUID.v7()
            let secondWorkspace = UUID.v7()
            let navigation = MainWindowNavigation(openMainWindow: {}, settingsDefaults: defaults)

            #expect(navigation.projectDetailDisplayMode(workspaceId: firstWorkspace) == .list)
            navigation.setProjectDetailDisplayMode(.calendar, workspaceId: firstWorkspace)

            let restored = MainWindowNavigation(openMainWindow: {}, settingsDefaults: defaults)
            #expect(restored.projectDetailDisplayMode(workspaceId: firstWorkspace) == .calendar)
            #expect(restored.projectDetailDisplayMode(workspaceId: secondWorkspace) == .list)
        }

    }

    extension MainWindowNavigationTests {
        @Test
        func navigatesBackwardAndForwardThroughMainLocations() async {
            let navigation = MainWindowNavigation(openMainWindow: {})
            let meetingId = UUID.v7()
            navigation.recordNavigation(to: .meeting(meetingId))
            navigation.recordNavigation(to: .projects)
            navigation.recordNavigation(to: .unprocessedRecordings)

            await navigateBack(navigation)
            #expect(navigation.currentLocation == .projects)
            #expect(navigation.section == .projects)

            await navigateBack(navigation)
            #expect(navigation.currentLocation == .meeting(meetingId))

            await navigateBack(navigation)
            #expect(navigation.currentLocation == .upcomingSchedule)
            #expect(!navigation.canGoBack)

            await navigateForward(navigation)
            await navigateForward(navigation)
            await navigateForward(navigation)
            #expect(navigation.currentLocation == .unprocessedRecordings)
            #expect(!navigation.canGoForward)
        }

        @Test
        func navigatesBetweenProjectCatalogAndProjectDetail() async {
            let navigation = MainWindowNavigation(openMainWindow: {})
            let projectID = UUID.v7()
            navigation.recordNavigation(to: .projects)
            navigation.recordNavigation(to: .project(projectID))

            await navigateBack(navigation)
            #expect(navigation.currentLocation == .projects)

            await navigateForward(navigation)
            #expect(navigation.currentLocation == .project(projectID))
            #expect(navigation.section == .projects)
        }

        @Test
        func duplicateNavigationDoesNotAddHistory() async {
            let navigation = MainWindowNavigation(openMainWindow: {})
            let meetingId = UUID.v7()

            navigation.recordNavigation(to: .meeting(meetingId))
            navigation.recordNavigation(to: .meeting(meetingId))
            await navigateBack(navigation)

            #expect(navigation.currentLocation == .upcomingSchedule)
            #expect(!navigation.canGoBack)
        }

        @Test
        func repeatedInitializationKeepsExistingBackAndForwardHistory() async {
            let navigation = MainWindowNavigation(openMainWindow: {})
            let meetingId = UUID.v7()
            navigation.initializeNavigationHistoryIfNeeded(to: .upcomingSchedule)
            navigation.recordNavigation(to: .meeting(meetingId))
            navigation.recordNavigation(to: .projects)
            await navigateBack(navigation)

            navigation.initializeNavigationHistoryIfNeeded(to: .unprocessedRecordings)

            #expect(navigation.currentLocation == .meeting(meetingId))
            #expect(navigation.canGoBack)
            #expect(navigation.canGoForward)
        }

        @Test
        func newNavigationAfterGoingBackClearsForwardHistory() async {
            let navigation = MainWindowNavigation(openMainWindow: {})
            navigation.recordNavigation(to: .meeting(.v7()))
            navigation.recordNavigation(to: .projects)

            await navigateBack(navigation)
            #expect(navigation.canGoForward)

            navigation.recordNavigation(to: .unprocessedRecordings)

            #expect(!navigation.canGoForward)
        }

        @Test
        func draftNavigationRestoresUpdatedDraftAfterReturningToProjects() async {
            let navigation = MainWindowNavigation(openMainWindow: {})
            let projectID = UUID.v7()
            var draft = DraftMeeting(
                id: .v7(),
                title: "Planning",
                projectId: projectID,
                projectName: "Customer"
            )
            navigation.resetNavigationHistory(to: .projects)
            navigation.recordNavigation(to: .meetingDraft(draft, noteText: ""))
            draft.title = "Updated planning"
            navigation.updateDraftNavigation(draft, noteText: "Keep this note")

            await navigateBack(navigation)
            #expect(navigation.currentLocation == .projects)

            await navigateForward(navigation)
            guard case let .meetingDraft(restoredDraft, noteText) = navigation.currentLocation else {
                Issue.record("Expected meeting draft")
                return
            }
            #expect(restoredDraft == draft)
            #expect(restoredDraft.projectId == projectID)
            #expect(noteText == "Keep this note")
        }

        @Test
        func materializedDraftIsReplacedThroughoutHistory() async {
            let navigation = MainWindowNavigation(openMainWindow: {})
            let draft = DraftMeeting(id: .v7(), title: "Planning")
            let meetingID = UUID.v7()
            navigation.recordNavigation(to: .meetingDraft(draft, noteText: "Note"))
            navigation.recordNavigation(to: .projects)

            navigation.replaceDraftNavigation(draftID: draft.id, with: meetingID)
            await navigateBack(navigation)

            #expect(navigation.currentLocation == .meeting(meetingID))
        }

        @Test
        func materializedDraftDoesNotLeaveTheCurrentMeetingAsTheNextBackEntry() async {
            let navigation = MainWindowNavigation(openMainWindow: {})
            let draft = DraftMeeting(id: .v7(), title: "Planning")
            let meetingID = UUID.v7()
            navigation.recordNavigation(to: .meetingDraft(draft, noteText: "Note"))
            navigation.recordNavigation(to: .meeting(meetingID))

            navigation.replaceDraftNavigation(draftID: draft.id, with: meetingID)
            await navigateBack(navigation)

            #expect(navigation.currentLocation == .upcomingSchedule)
        }

        @Test
        func resettingHistoryForWorkspaceChangeClearsBothDirections() async {
            let navigation = MainWindowNavigation(openMainWindow: {})
            let workspaceId = UUID.v7()
            navigation.recordNavigation(to: .meeting(.v7()))
            navigation.recordNavigation(to: .projects)
            navigation.recordNavigation(to: .unprocessedRecordings)
            await navigateBack(navigation)

            navigation.changeWorkspace(to: workspaceId)

            #expect(navigation.currentLocation == .projects)
            #expect(!navigation.canGoBack)
            #expect(!navigation.canGoForward)
        }

        @Test
        func changingWorkspaceKeepsUnprocessedRecordingsAsCurrentLocation() {
            let navigation = MainWindowNavigation(openMainWindow: {})
            navigation.recordNavigation(to: .unprocessedRecordings)

            navigation.changeWorkspace(to: .v7())

            #expect(navigation.currentLocation == .unprocessedRecordings)
            #expect(!navigation.canGoBack)
            #expect(!navigation.canGoForward)
        }

        @Test
        func chatHistoryRestoresDistinctThreadsAndKeepsForwardHistory() async {
            let navigation = MainWindowNavigation(openMainWindow: {})
            let parent = MainWindowLocation.chatThread(accountID: "local", threadID: "parent")
            let child = MainWindowLocation.chatThread(accountID: "local", threadID: "child")
            navigation.resetNavigationHistory(to: parent)
            navigation.recordNavigation(to: child)
            var restored: [MainWindowLocation] = []
            await navigation.goBack(validatingWith: { _ in true }, restoringWith: { location in
                restored.append(location)
                navigation.recordNavigation(to: location)
            })
            #expect(navigation.currentLocation == parent)
            #expect(navigation.canGoForward)
            await navigation.goForward(validatingWith: { _ in true }, restoringWith: { restored.append($0) })
            #expect(restored == [parent, child])
            #expect(navigation.currentLocation == child)
            #expect(navigation.section == .chat)
        }

        @Test
        func firstChatThreadBindingDoesNotCreateAnEmptyHistoryStep() async {
            let navigation = MainWindowNavigation(openMainWindow: {})
            navigation.resetNavigationHistory(to: .projects)
            navigation.recordNavigation(to: .chat)
            navigation.bindCurrentChatThread(accountID: "local", threadID: "new")
            #expect(navigation.currentLocation == .chatThread(accountID: "local", threadID: "new"))
            await navigation.goBack(validatingWith: { _ in true }, restoringWith: { _ in })
            #expect(navigation.currentLocation == .projects)
            #expect(navigation.canGoForward)
            // A side panel gaining a thread ID must not change the main area's location.
            navigation.bindCurrentChatThread(accountID: "local", threadID: "side-panel")
            #expect(navigation.currentLocation == .projects)
            #expect(navigation.canGoForward)
        }

        @Test
        func unavailableHistoryEntriesAreDiscarded() async {
            let navigation = MainWindowNavigation(openMainWindow: {})
            let availableMeetingId = UUID.v7()
            let unavailableMeetingId = UUID.v7()
            navigation.recordNavigation(to: .meeting(availableMeetingId))
            navigation.recordNavigation(to: .meeting(unavailableMeetingId))
            navigation.recordNavigation(to: .projects)

            await navigation.goBack(
                validatingWith: { location in
                    location != .meeting(unavailableMeetingId)
                },
                restoringWith: { _ in }
            )

            #expect(navigation.currentLocation == .meeting(availableMeetingId))
        }

        @Test
        func unavailableEntryDoesNotPublishItsSectionOrChangeCurrentLocation() async {
            let navigation = MainWindowNavigation(openMainWindow: {})
            let meetingId = UUID.v7()
            navigation.resetNavigationHistory(to: .projects)
            navigation.recordNavigation(to: .meeting(meetingId))
            var restoredLocation: MainWindowLocation?

            await navigation.goBack(
                validatingWith: { _ in
                    #expect(navigation.section == .meetings)
                    return false
                },
                restoringWith: { restoredLocation = $0 }
            )

            #expect(restoredLocation == nil)
            #expect(navigation.currentLocation == .meeting(meetingId))
            #expect(navigation.section == .meetings)
        }

        @Test
        func normalNavigationCancelsSuspendedHistoryWithoutDiscardingIt() async {
            let navigation = MainWindowNavigation(openMainWindow: {})
            let meetingId = UUID.v7()
            let gate = NavigationValidationGate()
            navigation.recordNavigation(to: .meeting(meetingId))
            navigation.recordNavigation(to: .projects)

            let traversal = Task {
                await navigation.goBack(
                    validatingWith: { _ in
                        await gate.wait()
                        return true
                    },
                    restoringWith: { _ in }
                )
            }
            while !navigation.isNavigatingHistory {
                await Task.yield()
            }

            navigation.recordNavigation(to: .unprocessedRecordings)
            await gate.release()
            await traversal.value

            #expect(navigation.currentLocation == .unprocessedRecordings)
            await navigateBack(navigation)
            #expect(navigation.currentLocation == .projects)
        }

        @Test
        func resettingHistoryCancelsSuspendedNavigation() async {
            let navigation = MainWindowNavigation(openMainWindow: {})
            let gate = NavigationValidationGate()
            navigation.recordNavigation(to: .meeting(.v7()))

            let traversal = Task {
                await navigation.goBack(
                    validatingWith: { _ in
                        await gate.wait()
                        return true
                    },
                    restoringWith: { _ in }
                )
            }
            while !navigation.isNavigatingHistory {
                await Task.yield()
            }

            navigation.resetNavigationHistory(to: .unprocessedRecordings)
            await gate.release()
            await traversal.value

            #expect(!navigation.isNavigatingHistory)
            #expect(navigation.currentLocation == .unprocessedRecordings)
            #expect(!navigation.canGoBack)
            #expect(!navigation.canGoForward)
        }

        @Test
        func historyRetainsOnlyTheMostRecentFiftyLocations() async {
            let navigation = MainWindowNavigation(openMainWindow: {})
            for _ in 0 ..< 51 {
                navigation.recordNavigation(to: .meeting(.v7()))
            }

            var restoredCount = 0
            while navigation.canGoBack {
                await navigation.goBack(
                    validatingWith: { _ in true },
                    restoringWith: { _ in restoredCount += 1 }
                )
            }

            #expect(restoredCount == 50)
        }

        @Test
        func openingProjectsSetsSectionBeforeOpeningMainWindow() {
            var observedSection: MainWindowSection?
            var navigation: MainWindowNavigation?
            let subject = MainWindowNavigation {
                observedSection = navigation?.section
            }
            navigation = subject
            subject.resetNavigationHistory(to: .projects)
            subject.showMeetings()

            subject.openProjects()

            #expect(observedSection == .projects)
        }

        @Test
        func openingMeetingsSetsSectionBeforeOpeningMainWindow() {
            var observedSection: MainWindowSection?
            var navigation: MainWindowNavigation?
            let subject = MainWindowNavigation {
                observedSection = navigation?.section
            }
            navigation = subject
            subject.showProjects()

            subject.openMeetings()

            #expect(observedSection == .meetings)
        }

        @Test
        func openingMeetingsWithoutActivationUsesTheNonactivatingPresenter() {
            var didOpenActivating = false
            var observedSection: MainWindowSection?
            var navigation: MainWindowNavigation?
            let subject = MainWindowNavigation(
                openMainWindow: { didOpenActivating = true },
                openMainWindowWithoutActivation: { observedSection = navigation?.section }
            )
            navigation = subject
            subject.showProjects()

            subject.openMeetingsWithoutActivation()

            #expect(!didOpenActivating)
            #expect(observedSection == .meetings)
        }

        private func navigateBack(_ navigation: MainWindowNavigation) async {
            await navigation.goBack(
                validatingWith: { _ in true },
                restoringWith: { _ in }
            )
        }

        private func navigateForward(_ navigation: MainWindowNavigation) async {
            await navigation.goForward(
                validatingWith: { _ in true },
                restoringWith: { _ in }
            )
        }

    }

    extension MainWindowNavigationTests {
        @Test
        func clearingMeetingSelectionRecordsVisibleUpcomingSchedule() async {
            let navigation = MainWindowNavigation(openMainWindow: {})
            let meetingId = UUID.v7()
            navigation.recordNavigation(to: .meeting(meetingId))

            navigation.recordUpcomingScheduleIfVisible(true)

            #expect(navigation.currentLocation == .upcomingSchedule)
            await navigateBack(navigation)
            #expect(navigation.currentLocation == .meeting(meetingId))
        }

        @Test
        func programmaticSelectionClearKeepsRecordedDestination() {
            let navigation = MainWindowNavigation(openMainWindow: {})
            navigation.recordNavigation(to: .meeting(.v7()))
            navigation.recordNavigation(to: .unprocessedRecordings)

            navigation.recordUpcomingScheduleIfVisible(true)

            #expect(navigation.currentLocation == .unprocessedRecordings)
        }

    }

    private actor NavigationValidationGate {
        private var continuation: CheckedContinuation<Void, Never>?
        private var isReleased = false

        func wait() async {
            if isReleased { return }
            await withCheckedContinuation { continuation = $0 }
        }

        func release() {
            isReleased = true
            continuation?.resume()
            continuation = nil
        }
    }
#endif
