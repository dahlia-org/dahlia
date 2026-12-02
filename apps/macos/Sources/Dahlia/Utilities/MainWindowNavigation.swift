import DahliaRuntimeSupport
import Foundation
import GRDB
import Observation
import SwiftUI

enum MainWindowLocation: Equatable {
    case upcomingSchedule
    case unprocessedRecordings
    case meeting(UUID)
    case meetingDraft(DraftMeeting, noteText: String)
    case projects
    case project(UUID)
    /// The Workspace's landing page: recent meetings, artifacts, and projects, with links to their lists.
    case workspaceHome
    case artifacts
    case chat
    case chatThread(accountID: String, threadID: String)
    /// A Databricks workspace's Omnigent session, shown read-only in the chat section.
    case omnigentSession(connectionID: UUID, sessionID: String)

    /// Chat threads belong to the app account; the other locations, Omnigent sessions included, belong to the open Workspace.
    var isWorkspaceIndependent: Bool {
        switch self {
        case .chat, .chatThread: true
        default: false
        }
    }

    var section: MainWindowSection {
        switch self {
        case .upcomingSchedule, .unprocessedRecordings, .meeting, .meetingDraft:
            .meetings
        case .projects, .project, .workspaceHome, .artifacts:
            .projects
        case .chat, .chatThread, .omnigentSession:
            .chat
        }
    }

    /// The Omnigent session to show, only while its Databricks connection is the open account's.
    func omnigentSessionID(for connectionID: UUID?) -> String? {
        guard case let .omnigentSession(sessionConnectionID, sessionID) = self, sessionConnectionID == connectionID else { return nil }
        return sessionID
    }
}

@MainActor
@Observable
final class MainWindowNavigation {
    private enum HistoryDirection {
        case backward
        case forward
    }

    static let shared = MainWindowNavigation()

    private static let historyLimit = 50
    private static let pinnedProjectIDsDefaultsKey = "meetingSidebarPinnedProjectIDs"
    private static let projectAppearancesDefaultsKey = "projectAppearances"
    private static let projectDetailDisplayModesDefaultsKey = "projectDetailDisplayModes"

    private(set) var section: MainWindowSection = .meetings
    private(set) var currentLocation: MainWindowLocation = .upcomingSchedule
    /// Chosen only by the sidebar menu buttons; it changes what the sidebar lists, never the main area.
    var sidebarTab: MainSidebarTab = .meetings
    private(set) var isNavigatingHistory = false
    private(set) var hasInitializedNavigationHistory = false
    private(set) var isShowingSettings = false
    private(set) var isShowingHelp = false
    /// A settings modal card shown over the whole window.
    private(set) var settingsModal: AnyView?
    private(set) var setupTourMode: SetupTourMode?
    private(set) var sidebarWidth: CGFloat
    private(set) var chatSidebarWidth: CGFloat
    /// Settings tabs kept here so links can open the tab they name.
    var agentSettingsTab = AgentSettingsView.Tab.general
    var appearanceTab = AppearanceSettingsView.Tab.general
    var calendarTab = CalendarSettingsView.Tab.sources
    var meetingProcessingSelection = MeetingProcessingFlow.Node.transcription
    var settingsCategory: SettingsCategory {
        didSet {
            SettingsNavigation.saveSelection(settingsCategory, in: settingsDefaults)
        }
    }

    var meetingSidebarDisplayMode: MeetingSidebarDisplayMode {
        sidebarTab == .projects ? .byProject : .chronological
    }

    private var pinnedProjectIDsByWorkspace: [String: [String]]
    private var canonicalProjectAppearancesByWorkspace: [String: [String: ProjectAppearance]] = [:]
    private var projectAppearancesByWorkspace: [String: [String: ProjectAppearance]]
    private var projectDetailDisplayModesByWorkspace: [String: ProjectDetailDisplayMode]
    private var navigationGeneration = 0
    private var backHistory: [MainWindowLocation] = []
    private var forwardHistory: [MainWindowLocation] = []

    private let openMainWindow: @MainActor () -> Void
    private let openMainWindowWithoutActivation: @MainActor () -> Void
    private let settingsDefaults: UserDefaults

    init(
        openMainWindow: @escaping @MainActor () -> Void = { MainWindowOpener.shared.openMainWindow() },
        openMainWindowWithoutActivation: @escaping @MainActor () -> Void = {
            MainWindowOpener.shared.openMainWindowWithoutActivation()
        },
        initialSettingsCategory: SettingsCategory? = nil,
        settingsDefaults: UserDefaults = .standard,
        launchEnvironment: [String: String] = ProcessInfo.processInfo.environment
    ) {
        self.openMainWindow = openMainWindow
        self.openMainWindowWithoutActivation = openMainWindowWithoutActivation
        self.settingsDefaults = settingsDefaults
        let storedSidebarWidth = settingsDefaults.object(forKey: MainSidebarLayout.widthDefaultsKey) == nil
            ? MainSidebarLayout.defaultWidth
            : settingsDefaults.double(forKey: MainSidebarLayout.widthDefaultsKey)
        let clampedSidebarWidth = MainSidebarLayout.clampedWidth(storedSidebarWidth)
        sidebarWidth = clampedSidebarWidth
        if clampedSidebarWidth != storedSidebarWidth {
            settingsDefaults.set(clampedSidebarWidth, forKey: MainSidebarLayout.widthDefaultsKey)
        }
        let storedChatSidebarWidth = settingsDefaults.object(forKey: MainChatSidebarLayout.widthDefaultsKey) == nil
            ? MainChatSidebarLayout.defaultWidth
            : settingsDefaults.double(forKey: MainChatSidebarLayout.widthDefaultsKey)
        let clampedChatSidebarWidth = MainChatSidebarLayout.clampedWidth(storedChatSidebarWidth)
        chatSidebarWidth = clampedChatSidebarWidth
        if clampedChatSidebarWidth != storedChatSidebarWidth {
            settingsDefaults.set(clampedChatSidebarWidth, forKey: MainChatSidebarLayout.widthDefaultsKey)
        }
        let category = initialSettingsCategory ?? SettingsNavigation.savedCategory(in: settingsDefaults)
        settingsCategory = SettingsNavigation.visibleSelection(category)
        #if DEBUG
            isShowingSettings = launchEnvironment[DahliaApplicationSupport.profileEnvironmentKey]
                == DahliaRuntimeProfile.development.rawValue
                && launchEnvironment["DAHLIA_DEV_OPEN_SETTINGS"] == "1"
        #endif
        pinnedProjectIDsByWorkspace = Self.loadPinnedProjectIDs(from: settingsDefaults)
        projectAppearancesByWorkspace = Self.loadProjectAppearances(from: settingsDefaults)
        projectDetailDisplayModesByWorkspace = Self.loadProjectDetailDisplayModes(from: settingsDefaults)
        selectSettingsTab(for: category)
    }

    func showMeetings() {
        section = .meetings
    }

    /// The Omnigent session the main area shows: the current location, while the chat section presents it and its
    /// Databricks connection is the open account's. `showMeetings()` changes the section without leaving the location.
    func shownOmnigentSessionID(for connectionID: UUID?) -> String? {
        section == .chat ? currentLocation.omnigentSessionID(for: connectionID) : nil
    }

    func showProjects() {
        section = .projects
    }

    func openProjects() {
        dismissSettings()
        recordNavigation(to: .projects)
        openMainWindow()
    }

    func pinnedProjectIDs(workspaceId: UUID?) -> [UUID] {
        guard let workspaceId else { return [] }
        return pinnedProjectIDsByWorkspace[workspaceId.uuidString, default: []].compactMap(UUID.init(uuidString:))
    }

    func toggleProjectPin(_ projectId: UUID, workspaceId: UUID?) {
        guard let workspaceId else { return }
        let workspaceKey = workspaceId.uuidString
        var ids = pinnedProjectIDsByWorkspace[workspaceKey, default: []]
        let id = projectId.uuidString
        if let index = ids.firstIndex(of: id) {
            ids.remove(at: index)
        } else {
            ids.insert(id, at: 0)
        }
        pinnedProjectIDsByWorkspace[workspaceKey] = ids
        savePinnedProjectIDs()
    }

    func projectAppearance(projectId: UUID, workspaceId: UUID?) -> ProjectAppearance {
        guard let workspaceId else { return .default }
        return canonicalProjectAppearancesByWorkspace[workspaceId.uuidString]?[projectId.uuidString]
            ?? projectAppearancesByWorkspace[workspaceId.uuidString]?[projectId.uuidString] ?? .default
    }

    func projectAppearance(
        for projectId: UUID,
        in projectsByID: [UUID: ProjectOverviewItem],
        workspaceId: UUID?
    ) -> ProjectAppearance {
        guard let project = projectsByID[projectId] else { return .default }
        let ownerId = project.parentProjectId ?? project.projectId
        return projectAppearance(projectId: ownerId, workspaceId: workspaceId)
    }

    func updateProjectAppearances(_ projects: [ProjectOverviewItem], workspaceId: UUID) {
        canonicalProjectAppearancesByWorkspace[workspaceId.uuidString] = Dictionary(uniqueKeysWithValues: projects.map {
            ($0.projectId.uuidString, ProjectAppearance(
                icon: $0.icon.flatMap(ProjectIcon.init(rawValue:)) ?? .folder,
                color: $0.color.flatMap(ProjectThemeColor.init(rawValue:)) ?? .neutral
            ))
        })
    }

    func migrateProjectAppearances(workspaceId: UUID, dbQueue: any DatabaseWriter) async throws {
        guard let saved = projectAppearancesByWorkspace[workspaceId.uuidString], !saved.isEmpty else { return }
        let completed = try await ProjectAppearanceMigration.migrate(saved, workspaceId: workspaceId, dbQueue: dbQueue)
        for id in completed where projectAppearancesByWorkspace[workspaceId.uuidString]?[id] == saved[id] {
            projectAppearancesByWorkspace[workspaceId.uuidString]?.removeValue(forKey: id)
        }
        if !completed.isEmpty { saveProjectAppearances() }
    }

    func projectDetailDisplayMode(workspaceId: UUID?) -> ProjectDetailDisplayMode {
        guard let workspaceId else { return .list }
        return projectDetailDisplayModesByWorkspace[workspaceId.uuidString] ?? .list
    }

    func setProjectDetailDisplayMode(_ mode: ProjectDetailDisplayMode, workspaceId: UUID?) {
        guard let workspaceId else { return }
        projectDetailDisplayModesByWorkspace[workspaceId.uuidString] = mode
        saveProjectDetailDisplayModes()
    }

    func openMeetings() {
        dismissSettings()
        showMeetings()
        openMainWindow()
    }

    func openMeetingsWithoutActivation() {
        dismissSettings()
        showMeetings()
        openMainWindowWithoutActivation()
    }

    func presentHelp() {
        isShowingHelp = true
    }

    func dismissHelp() {
        isShowingHelp = false
    }

    func openSettings(category: SettingsCategory? = nil) {
        dismissHelp()
        if let category {
            selectSettingsTab(for: category)
            settingsCategory = SettingsNavigation.visibleSelection(category)
        }
        isShowingSettings = true
        openMainWindow()
    }

    private func selectSettingsTab(for category: SettingsCategory) {
        switch category {
        case .eventDisplay:
            calendarTab = .eventDisplay
        case .calendar:
            calendarTab = .sources
        case .transcription, .recordingStopDetection:
            meetingProcessingSelection = .transcription
        case .liveSubtitles:
            meetingProcessingSelection = .liveTranscription
        case .screenshots:
            meetingProcessingSelection = .screenshots
        case .accountPreferences, .aiSummary:
            meetingProcessingSelection = .summary
        case .agents, .macInference, .dahliaAccounts:
            agentSettingsTab = .general
        default:
            break
        }
    }

    func presentSettingsModal(_ modal: some View) {
        settingsModal = AnyView(modal)
    }

    func dismissSettingsModal() {
        settingsModal = nil
    }

    func dismissSettings() {
        dismissSettingsModal()
        isShowingSettings = false
    }

    func presentInitialSetupTour() {
        setupTourMode = .initial
        isShowingSettings = false
    }

    func openSetupTour() {
        setupTourMode = .manual
        isShowingSettings = false
        openMainWindow()
    }

    func dismissSetupTour() {
        guard setupTourMode == .manual else { return }
        setupTourMode = nil
        isShowingSettings = true
    }

    func completeSetupTour() {
        let returnsToSettings = setupTourMode == .manual
        setupTourMode = nil
        isShowingSettings = returnsToSettings
    }

    func openUnprocessedRecordings() {
        recordNavigation(to: .unprocessedRecordings)
        dismissSettings()
    }

    func updateSidebarWidth(_ width: CGFloat) {
        let clampedWidth = MainSidebarLayout.clampedWidth(width)
        guard clampedWidth != sidebarWidth else { return }
        sidebarWidth = clampedWidth
        settingsDefaults.set(clampedWidth, forKey: MainSidebarLayout.widthDefaultsKey)
    }

    func updateChatSidebarWidth(_ width: CGFloat) {
        let clampedWidth = MainChatSidebarLayout.clampedWidth(width)
        guard clampedWidth != chatSidebarWidth else { return }
        chatSidebarWidth = clampedWidth
        settingsDefaults.set(clampedWidth, forKey: MainChatSidebarLayout.widthDefaultsKey)
    }

    private static func loadPinnedProjectIDs(from defaults: UserDefaults) -> [String: [String]] {
        guard let data = defaults.data(forKey: pinnedProjectIDsDefaultsKey),
              let values = try? JSONDecoder().decode([String: [String]].self, from: data) else { return [:] }
        return values
    }

    private func savePinnedProjectIDs() {
        guard let data = try? JSONEncoder().encode(pinnedProjectIDsByWorkspace) else { return }
        settingsDefaults.set(data, forKey: Self.pinnedProjectIDsDefaultsKey)
    }

    private static func loadProjectAppearances(from defaults: UserDefaults) -> [String: [String: ProjectAppearance]] {
        guard let data = defaults.data(forKey: projectAppearancesDefaultsKey),
              let values = try? JSONDecoder().decode([String: [String: ProjectAppearance]].self, from: data) else { return [:] }
        return values
    }

    private func saveProjectAppearances() {
        guard let data = try? JSONEncoder().encode(projectAppearancesByWorkspace) else { return }
        settingsDefaults.set(data, forKey: Self.projectAppearancesDefaultsKey)
    }

    private static func loadProjectDetailDisplayModes(from defaults: UserDefaults) -> [String: ProjectDetailDisplayMode] {
        guard let data = defaults.data(forKey: projectDetailDisplayModesDefaultsKey),
              let values = try? JSONDecoder().decode([String: ProjectDetailDisplayMode].self, from: data) else { return [:] }
        return values
    }

    private func saveProjectDetailDisplayModes() {
        guard let data = try? JSONEncoder().encode(projectDetailDisplayModesByWorkspace) else { return }
        settingsDefaults.set(data, forKey: Self.projectDetailDisplayModesDefaultsKey)
    }

    var canGoBack: Bool { !backHistory.isEmpty && !isNavigatingHistory }
    var canGoForward: Bool { !forwardHistory.isEmpty && !isNavigatingHistory }

    func recordNavigation(to location: MainWindowLocation) {
        hasInitializedNavigationHistory = true
        cancelHistoryNavigation()
        guard currentLocation != location else {
            section = location.section
            return
        }
        appendToHistory(&backHistory, location: currentLocation)
        currentLocation = location
        forwardHistory = []
        section = location.section
    }

    /// A newly started conversation gains its durable ID without adding an empty-chat history entry.
    func bindCurrentChatThread(accountID: String, threadID: String) {
        guard section == .chat else { return }
        let location = MainWindowLocation.chatThread(accountID: accountID, threadID: threadID)
        if currentLocation == .chat {
            currentLocation = location
        } else {
            recordNavigation(to: location)
        }
    }

    func recordMeetingActivationFromChat(_ meetingID: UUID, isShowingChat: Bool) {
        guard isShowingChat else { return }
        recordNavigation(to: .meeting(meetingID))
    }

    func updateDraftNavigation(_ draftMeeting: DraftMeeting, noteText: String) {
        guard case let .meetingDraft(currentDraft, _) = currentLocation,
              currentDraft.id == draftMeeting.id else { return }
        currentLocation = .meetingDraft(draftMeeting, noteText: noteText)
    }

    func replaceDraftNavigation(draftID: UUID, with meetingID: UUID) {
        let replacement = MainWindowLocation.meeting(meetingID)
        currentLocation = currentLocation.replacingDraft(id: draftID, with: replacement)
        backHistory = backHistory.map { $0.replacingDraft(id: draftID, with: replacement) }
        forwardHistory = forwardHistory.map { $0.replacingDraft(id: draftID, with: replacement) }
        collapseRepeatedHistory()
    }

    /// Drops the repeats a rewrite of the history leaves next to each other or next to the current location.
    private func collapseRepeatedHistory() {
        let collapse: ([MainWindowLocation]) -> [MainWindowLocation] = { history in
            history.reduce(into: []) { result, location in
                if result.last != location { result.append(location) }
            }
        }
        backHistory = collapse(backHistory)
        forwardHistory = collapse(forwardHistory)
        if backHistory.last == currentLocation { backHistory.removeLast() }
        if forwardHistory.last == currentLocation { forwardHistory.removeLast() }
    }

    func recordUpcomingScheduleIfVisible(_ isVisible: Bool) {
        guard isVisible, section == .meetings,
              case .meeting = currentLocation else { return }
        recordNavigation(to: .upcomingSchedule)
    }

    func resetNavigationHistory(to location: MainWindowLocation) {
        hasInitializedNavigationHistory = true
        navigationGeneration += 1
        isNavigatingHistory = false
        currentLocation = location
        backHistory = []
        forwardHistory = []
        section = location.section
    }

    func initializeNavigationHistoryIfNeeded(to location: MainWindowLocation) {
        guard !hasInitializedNavigationHistory else { return }
        resetNavigationHistory(to: location)
    }

    /// The conversations shown and in the history stay; the locations of the previous Workspace leave the history.
    func changeWorkspace(to _: UUID?, revealedChatLocation: MainWindowLocation = .chat) {
        let location: MainWindowLocation = if section == .chat, currentLocation.isWorkspaceIndependent {
            currentLocation
        } else if section == .chat {
            revealedChatLocation
        } else if section == .projects {
            .projects
        } else if currentLocation == .unprocessedRecordings {
            .unprocessedRecordings
        } else {
            .upcomingSchedule
        }
        let back = backHistory.filter(\.isWorkspaceIndependent)
        let forward = forwardHistory.filter(\.isWorkspaceIndependent)
        resetNavigationHistory(to: location)
        backHistory = back
        forwardHistory = forward
        collapseRepeatedHistory()
    }

    func goBack(
        validatingWith validate: (MainWindowLocation) async -> Bool,
        restoringWith restore: (MainWindowLocation) -> Void
    ) async {
        guard canGoBack else { return }
        await navigate(.backward, validatingWith: validate, restoringWith: restore)
    }

    func goForward(
        validatingWith validate: (MainWindowLocation) async -> Bool,
        restoringWith restore: (MainWindowLocation) -> Void
    ) async {
        guard canGoForward else { return }
        await navigate(.forward, validatingWith: validate, restoringWith: restore)
    }

    func cancelHistoryNavigation() {
        guard isNavigatingHistory else { return }
        navigationGeneration += 1
        isNavigatingHistory = false
    }

    private func navigate(
        _ direction: HistoryDirection,
        validatingWith validate: (MainWindowLocation) async -> Bool,
        restoringWith restore: (MainWindowLocation) -> Void
    ) async {
        navigationGeneration += 1
        let generation = navigationGeneration
        isNavigatingHistory = true
        defer {
            if generation == navigationGeneration {
                isNavigatingHistory = false
            }
        }

        while let location = nextLocation(for: direction) {
            let canRestore = await validate(location)
            guard generation == navigationGeneration else { return }
            removeNextLocation(for: direction)
            if canRestore {
                switch direction {
                case .backward:
                    appendToHistory(&forwardHistory, location: currentLocation)
                case .forward:
                    appendToHistory(&backHistory, location: currentLocation)
                }
                currentLocation = location
                section = location.section
                restore(location)
                return
            }
        }
    }

    private func nextLocation(for direction: HistoryDirection) -> MainWindowLocation? {
        switch direction {
        case .backward:
            backHistory.last
        case .forward:
            forwardHistory.last
        }
    }

    private func removeNextLocation(for direction: HistoryDirection) {
        switch direction {
        case .backward:
            backHistory.removeLast()
        case .forward:
            forwardHistory.removeLast()
        }
    }

    private func appendToHistory(
        _ history: inout [MainWindowLocation],
        location: MainWindowLocation
    ) {
        if history.last != location {
            history.append(location)
        }
        if history.count > Self.historyLimit {
            history.removeFirst(history.count - Self.historyLimit)
        }
    }

}

private extension MainWindowLocation {
    func replacingDraft(id: UUID, with replacement: MainWindowLocation) -> MainWindowLocation {
        guard case let .meetingDraft(draftMeeting, _) = self,
              draftMeeting.id == id else { return self }
        return replacement
    }
}
