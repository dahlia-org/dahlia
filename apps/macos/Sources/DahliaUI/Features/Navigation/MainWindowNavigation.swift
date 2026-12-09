import DahliaDomain
import DahliaFoundation
import Foundation
import Observation
import SwiftUI

package enum MainWindowLocation: Equatable {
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
    package var isWorkspaceIndependent: Bool {
        switch self {
        case .chat, .chatThread: true
        default: false
        }
    }

    package var section: MainWindowSection {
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
    package func omnigentSessionID(for connectionID: UUID?) -> String? {
        guard case let .omnigentSession(sessionConnectionID, sessionID) = self, sessionConnectionID == connectionID else { return nil }
        return sessionID
    }
}

@MainActor
@Observable
package final class MainWindowNavigation {
    enum HistoryDirection {
        case backward
        case forward
    }

    static let historyLimit = 50
    private static let pinnedProjectIDsDefaultsKey = "meetingSidebarPinnedProjectIDs"
    private static let projectAppearancesDefaultsKey = "projectAppearances"
    private static let projectDetailDisplayModesDefaultsKey = "projectDetailDisplayModes"

    package private(set) var pendingChatCommands: [ChatNavigationCommand] = []

    package func enqueueChatCommand(_ destination: ChatNavigationCommand.Destination) {
        pendingChatCommands.append(ChatNavigationCommand(destination: destination))
        openMainWindow()
    }

    package func takeChatCommands() -> [ChatNavigationCommand] {
        let commands = pendingChatCommands
        pendingChatCommands.removeAll()
        return commands
    }

    package internal(set) var section: MainWindowSection = .meetings
    package internal(set) var currentLocation: MainWindowLocation = .upcomingSchedule
    /// Chosen only by the sidebar menu buttons; it changes what the sidebar lists, never the main area.
    package var sidebarTab: MainSidebarTab = .meetings
    package internal(set) var isNavigatingHistory = false
    package internal(set) var hasInitializedNavigationHistory = false
    package private(set) var isShowingSettings = false
    package private(set) var isShowingHelp = false
    /// A settings modal card shown over the whole window.
    package private(set) var settingsModal: SettingsModalPresentation?
    package private(set) var setupTourMode: SetupTourMode?
    package private(set) var sidebarWidth: CGFloat
    package private(set) var chatSidebarWidth: CGFloat
    /// Settings tabs kept here so links can open the tab they name.
    package var agentSettingsTab = AgentSettingsView.Tab.general
    package var appearanceTab = AppearanceSettingsView.Tab.general
    package var calendarTab = CalendarSettingsView.Tab.sources
    package var meetingProcessingSelection = MeetingProcessingFlow.Node.transcription
    package var settingsCategory: SettingsCategory {
        didSet {
            SettingsNavigation.saveSelection(settingsCategory, in: settingsDefaults)
        }
    }

    package var meetingSidebarDisplayMode: MeetingSidebarDisplayMode {
        sidebarTab == .projects ? .byProject : .chronological
    }

    private var pinnedProjectIDsByWorkspace: [String: [String]]
    private var canonicalProjectAppearancesByWorkspace: [String: [String: ProjectAppearance]] = [:]
    private var projectAppearancesByWorkspace: [String: [String: ProjectAppearance]]
    private var projectDetailDisplayModesByWorkspace: [String: ProjectDetailDisplayMode]
    var navigationGeneration = 0
    var backHistory: [MainWindowLocation] = []
    var forwardHistory: [MainWindowLocation] = []

    private let openMainWindow: @MainActor () -> Void
    private let openMainWindowWithoutActivation: @MainActor () -> Void
    private let settingsDefaults: PreferencesAccess

    package init(
        openMainWindow: @escaping @MainActor () -> Void = {},
        openMainWindowWithoutActivation: @escaping @MainActor () -> Void = {},
        initialSettingsCategory: SettingsCategory? = nil,
        settingsDefaults: UserDefaults? = nil,
        launchEnvironment: [String: String] = ProcessInfo.processInfo.environment
    ) {
        let settingsDefaults = PreferencesAccess(defaults: PreferencesStore.resolveDefaults(settingsDefaults))
        self.openMainWindow = openMainWindow
        self.openMainWindowWithoutActivation = openMainWindowWithoutActivation
        self.settingsDefaults = settingsDefaults
        let storedSidebarWidth = CGFloat(settingsDefaults.double(
            for: PreferenceKey(MainSidebarLayout.widthDefaultsKey), default: Double(MainSidebarLayout.defaultWidth)
        ))
        let clampedSidebarWidth = MainSidebarLayout.clampedWidth(storedSidebarWidth)
        sidebarWidth = clampedSidebarWidth
        if clampedSidebarWidth != storedSidebarWidth {
            settingsDefaults.set(clampedSidebarWidth, for: PreferenceKey(MainSidebarLayout.widthDefaultsKey))
        }
        let storedChatSidebarWidth = CGFloat(settingsDefaults.double(
            for: PreferenceKey(MainChatSidebarLayout.widthDefaultsKey), default: Double(MainChatSidebarLayout.defaultWidth)
        ))
        let clampedChatSidebarWidth = MainChatSidebarLayout.clampedWidth(storedChatSidebarWidth)
        chatSidebarWidth = clampedChatSidebarWidth
        if clampedChatSidebarWidth != storedChatSidebarWidth {
            settingsDefaults.set(clampedChatSidebarWidth, for: PreferenceKey(MainChatSidebarLayout.widthDefaultsKey))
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

    package func showMeetings() {
        section = .meetings
    }

    /// The Omnigent session the main area shows: the current location, while the chat section presents it and its
    /// Databricks connection is the open account's. `showMeetings()` changes the section without leaving the location.
    package func shownOmnigentSessionID(for connectionID: UUID?) -> String? {
        section == .chat ? currentLocation.omnigentSessionID(for: connectionID) : nil
    }

    package func showProjects() {
        section = .projects
    }

    package func openProjects() {
        dismissSettings()
        recordNavigation(to: .projects)
        openMainWindow()
    }

    package func pinnedProjectIDs(workspaceId: UUID?) -> [UUID] {
        guard let workspaceId else { return [] }
        return pinnedProjectIDsByWorkspace[workspaceId.uuidString, default: []].compactMap(UUID.init(uuidString:))
    }

    package func toggleProjectPin(_ projectId: UUID, workspaceId: UUID?) {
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

    package func projectAppearance(projectId: UUID, workspaceId: UUID?) -> ProjectAppearance {
        guard let workspaceId else { return .default }
        return canonicalProjectAppearancesByWorkspace[workspaceId.uuidString]?[projectId.uuidString]
            ?? projectAppearancesByWorkspace[workspaceId.uuidString]?[projectId.uuidString] ?? .default
    }

    package func projectAppearance(
        for projectId: UUID,
        in projectsByID: [UUID: ProjectOverviewItem],
        workspaceId: UUID?
    ) -> ProjectAppearance {
        guard let project = projectsByID[projectId] else { return .default }
        let ownerId = project.parentProjectId ?? project.projectId
        return projectAppearance(projectId: ownerId, workspaceId: workspaceId)
    }

    package func updateProjectAppearances(_ projects: [ProjectOverviewItem], workspaceId: UUID) {
        canonicalProjectAppearancesByWorkspace[workspaceId.uuidString] = Dictionary(uniqueKeysWithValues: projects.map {
            ($0.projectId.uuidString, ProjectAppearance(
                icon: $0.icon.flatMap(ProjectIcon.init(rawValue:)) ?? .folder,
                color: $0.color.flatMap(ProjectThemeColor.init(rawValue:)) ?? .neutral
            ))
        })
    }

    package func migrateProjectAppearances(workspaceId: UUID, dbQueue: any WriteDatabase) async throws {
        guard let saved = projectAppearancesByWorkspace[workspaceId.uuidString], !saved.isEmpty else { return }
        let completed = try await ProjectAppearanceMigration.migrate(saved, workspaceId: workspaceId, dbQueue: dbQueue)
        for id in completed where projectAppearancesByWorkspace[workspaceId.uuidString]?[id] == saved[id] {
            projectAppearancesByWorkspace[workspaceId.uuidString]?.removeValue(forKey: id)
        }
        if !completed.isEmpty { saveProjectAppearances() }
    }

    package func projectDetailDisplayMode(workspaceId: UUID?) -> ProjectDetailDisplayMode {
        guard let workspaceId else { return .list }
        return projectDetailDisplayModesByWorkspace[workspaceId.uuidString] ?? .list
    }

    package func setProjectDetailDisplayMode(_ mode: ProjectDetailDisplayMode, workspaceId: UUID?) {
        guard let workspaceId else { return }
        projectDetailDisplayModesByWorkspace[workspaceId.uuidString] = mode
        saveProjectDetailDisplayModes()
    }

    package func openMeetings() {
        dismissSettings()
        showMeetings()
        openMainWindow()
    }

    package func openMeetingsWithoutActivation() {
        dismissSettings()
        showMeetings()
        openMainWindowWithoutActivation()
    }

    package func presentHelp() {
        isShowingHelp = true
    }

    package func dismissHelp() {
        isShowingHelp = false
    }

    package func openSettings(category: SettingsCategory? = nil) {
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

    package func presentSettingsModal(_ destination: SettingsModalDestination) {
        settingsModal = SettingsModalPresentation(destination: destination)
    }

    package func dismissSettingsModal() {
        settingsModal = nil
    }

    package func dismissSettings() {
        dismissSettingsModal()
        isShowingSettings = false
    }

    package func presentInitialSetupTour() {
        setupTourMode = .initial
        isShowingSettings = false
    }

    package func openSetupTour() {
        setupTourMode = .manual
        isShowingSettings = false
        openMainWindow()
    }

    package func dismissSetupTour() {
        guard setupTourMode == .manual else { return }
        setupTourMode = nil
        isShowingSettings = true
    }

    package func completeSetupTour() {
        let returnsToSettings = setupTourMode == .manual
        setupTourMode = nil
        isShowingSettings = returnsToSettings
    }

    package func openUnprocessedRecordings() {
        recordNavigation(to: .unprocessedRecordings)
        dismissSettings()
    }

    package func updateSidebarWidth(_ width: CGFloat) {
        let clampedWidth = MainSidebarLayout.clampedWidth(width)
        guard clampedWidth != sidebarWidth else { return }
        sidebarWidth = clampedWidth
        settingsDefaults.set(clampedWidth, for: PreferenceKey(MainSidebarLayout.widthDefaultsKey))
    }

    package func updateChatSidebarWidth(_ width: CGFloat) {
        let clampedWidth = MainChatSidebarLayout.clampedWidth(width)
        guard clampedWidth != chatSidebarWidth else { return }
        chatSidebarWidth = clampedWidth
        settingsDefaults.set(clampedWidth, for: PreferenceKey(MainChatSidebarLayout.widthDefaultsKey))
    }

    private static func loadPinnedProjectIDs(from defaults: PreferencesAccess) -> [String: [String]] {
        guard let data = defaults.optionalValue(for: PreferenceKey<Data>(pinnedProjectIDsDefaultsKey)),
              let values = try? JSONDecoder().decode([String: [String]].self, from: data) else { return [:] }
        return values
    }

    private func savePinnedProjectIDs() {
        guard let data = try? JSONEncoder().encode(pinnedProjectIDsByWorkspace) else { return }
        settingsDefaults.set(data, for: PreferenceKey(Self.pinnedProjectIDsDefaultsKey))
    }

    private static func loadProjectAppearances(from defaults: PreferencesAccess) -> [String: [String: ProjectAppearance]] {
        guard let data = defaults.optionalValue(for: PreferenceKey<Data>(projectAppearancesDefaultsKey)),
              let values = try? JSONDecoder().decode([String: [String: ProjectAppearance]].self, from: data) else { return [:] }
        return values
    }

    private func saveProjectAppearances() {
        guard let data = try? JSONEncoder().encode(projectAppearancesByWorkspace) else { return }
        settingsDefaults.set(data, for: PreferenceKey(Self.projectAppearancesDefaultsKey))
    }

    private static func loadProjectDetailDisplayModes(from defaults: PreferencesAccess) -> [String: ProjectDetailDisplayMode] {
        guard let data = defaults.optionalValue(for: PreferenceKey<Data>(projectDetailDisplayModesDefaultsKey)),
              let values = try? JSONDecoder().decode([String: ProjectDetailDisplayMode].self, from: data) else { return [:] }
        return values
    }

    private func saveProjectDetailDisplayModes() {
        guard let data = try? JSONEncoder().encode(projectDetailDisplayModesByWorkspace) else { return }
        settingsDefaults.set(data, for: PreferenceKey(Self.projectDetailDisplayModesDefaultsKey))
    }

}

extension MainWindowLocation {
    func replacingDraft(id: UUID, with replacement: MainWindowLocation) -> MainWindowLocation {
        guard case let .meetingDraft(draftMeeting, _) = self,
              draftMeeting.id == id else { return self }
        return replacement
    }
}
