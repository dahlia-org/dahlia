import DahliaAI
import DahliaDomain
import DahliaFoundation
import SwiftUI

package struct SettingsDetailView: View {
    @Environment(PiApplicationServices.self) private var pi
    @Environment(MainWindowNavigation.self) private var mainWindowNavigation
    @Environment(\.backgroundJobWorker) private var searchIndexer
    @Binding var selection: SettingsCategory
    package var captionViewModel: RecordingStore
    package var sidebarViewModel: SidebarViewModel
    package let appDatabase: AppDatabaseManager?
    package var workspaceManagementModel: WorkspaceManagementModel
    package let onShowUnprocessedRecordings: (UUID) -> Void

    @Environment(WorkspaceAISettingsModel.self) private var workspaceSettings
    @Environment(AppSettings.self) private var appSettings
    @State private var workspaceDetailsID: UUID?
    @State private var deletingWorkspace: WorkspaceRecord?

    package var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    EmptyView()
                } header: {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(SettingsNavigation.visibleSelection(selection).label)
                                .font(.dahliaHeadline)
                                .foregroundStyle(.primary)
                                .accessibilityAddTraits(.isHeader)
                            Text(scopeDescription)
                                .font(.dahliaBody)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        if selection == .general {
                            Button(L10n.initialSetup, action: mainWindowNavigation.openSetupTour)
                                .buttonStyle(.dahlia())
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .font(.dahliaBody)
            .fixedSize(horizontal: false, vertical: true)
            .frame(minHeight: 90)
            .padding(.top, DahliaDesign.windowHeaderHeight)

            selectedSettings
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .dahliaModal {
            if let workspace = workspaceManagementModel.workspaces.first(where: { $0.id == workspaceDetailsID }) {
                WorkspaceSettingsDetailsView(
                    workspace: workspace,
                    onClose: { workspaceDetailsID = nil }
                )
            }
        }
        .dahliaModal {
            if let workspace = deletingWorkspace {
                WorkspaceDeletionDialog(
                    workspace: workspace,
                    destinations: workspaceManagementModel.deletionTransferCandidates(for: workspace),
                    onCancel: { deletingWorkspace = nil },
                    onConfirm: { destinationID in
                        await workspaceManagementModel.removeWorkspace(
                            workspace, currentWorkspaceId: appSettings.currentWorkspace?.id, transferringTo: destinationID
                        )
                    }
                )
                .id(workspace.id)
            }
        }
        .scrollContentBackground(.hidden)
        .scrollEdgeEffectHidden()
        .onChange(of: selection) {
            workspaceDetailsID = nil
        }
    }

    @ViewBuilder
    private var selectedSettings: some View {
        switch selection {
        case .general, .language:
            GeneralSettingsView()
        case .appearance:
            AppearanceSettingsView()
        case .dahliaAccounts, .macInference, .agents:
            AgentSettingsView()
        case .accountsAndWorkspaces, .modelProvider:
            AgentModelsPageView(oauth: workspaceSettings.databricksService, runtime: pi.runtime)
        case .mcp:
            AgentConnectorSettingsView(oauth: workspaceSettings.databricksService, runtime: pi.runtime)
        case .workspace, .workspacePreferences:
            WorkspaceSettingsView(
                appDatabase: appDatabase,
                model: workspaceManagementModel,
                currentWorkspace: appSettings.currentWorkspace,
                onShowDetails: { workspaceDetailsID = $0 },
                onRequestDeletion: { deletingWorkspace = $0 },
                onUpdateWorkspace: updateCurrentWorkspaceIfNeeded
            )
        case .providers:
            ProviderAccountsSettingsView(oauth: workspaceSettings.databricksService, runtime: pi.runtime)
        case .skills:
            SkillSettingsView()
        case .profile:
            UserProfileSettingsView()
        case .memory:
            MemorySettingsView()
        case .permissions:
            PermissionSettingsView()
        case .storage:
            StorageSettingsView()
        case .backups:
            BackupSettingsView(
                context: sidebarViewModel.backupSettings(
                    resources: pi.runtime.resources,
                    oauth: workspaceSettings.databricksService,
                    restoreState: appSettings.restoreState
                ),
                captionViewModel: captionViewModel,
                onShowUnprocessedRecordings: onShowUnprocessedRecordings
            )
        case .search:
            SearchSettingsView(database: appDatabase, searchIndexer: searchIndexer, settings: appSettings)
        case .tracing:
            Form { OTelSettingsSection() }
                .formStyle(.grouped)
                .font(.dahliaBody)
        case .meetings, .transcription, .recordingStopDetection, .liveSubtitles, .screenshots, .accountPreferences, .aiSummary:
            MeetingProcessingSettingsView()
        case .meetingLinks:
            MeetingLinkSettingsView()
        case .dahliaMCP:
            MCPSettingsView(
                workspaces: workspaceManagementModel.workspaces,
                currentWorkspace: appSettings.currentWorkspace
            )
        case .calendar, .eventDisplay:
            CalendarSettingsView()
        case .instructions:
            InstructionsSettingsView(sidebarViewModel: sidebarViewModel)
        case .audioDiagnostics:
            DebugSettingsView()
        }
    }

    private var scopeDescription: String {
        switch SettingsNavigation.visibleSelection(selection) {
        case .accountsAndWorkspaces: L10n.settingsAccountsIntro
        case .providers: L10n.providerAccountsDescription
        case .agents: L10n.settingsAgentsIntro
        case .modelProvider: L10n.settingsModelsIntro
        case .mcp: L10n.settingsConnectorsIntro
        case .skills: L10n.settingsSkillsIntro
        case .profile: L10n.settingsProfileIntro
        case .memory: L10n.settingsMemoryIntro
        case .meetings: L10n.settingsMeetingsIntro
        case .meetingLinks: L10n.settingsMeetingLinksIntro
        case .dahliaMCP: L10n.settingsDahliaMCPIntro
        case .workspace: L10n.settingsWorkspaceManagementIntro
        case .storage: L10n.settingsStorageIntro
        case .backups: L10n.settingsBackupsIntro
        default: L10n.thisMacSettingsDescription
        }
    }

    private func updateCurrentWorkspaceIfNeeded(_ workspace: WorkspaceRecord) {
        guard let currentWorkspace = appSettings.currentWorkspace, currentWorkspace.id == workspace.id else { return }
        let exportFolderChanged = currentWorkspace.path != workspace.path
        appSettings.currentWorkspace = workspace
        guard exportFolderChanged else { return }
        captionViewModel.details.updateWorkspaceExportFolder(workspace.url)
        sidebarViewModel.refreshCurrentWorkspaceFilesystemServices(workspace)
    }

}
