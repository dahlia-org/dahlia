import DahliaDomain
import DahliaFoundation
import SwiftUI

/// The Projects section's detail pane: the Workspace's landing page, the project or artifact catalog, or one project's detail.
package struct ProjectManagementView: View {
    @Environment(AppSettings.self) private var settings
    package var sidebarViewModel: SidebarViewModel
    @Bindable var captionViewModel: RecordingStore
    package let recordingCoordinator: MeetingLaunchCoordinator
    package var mainWindowNavigation: MainWindowNavigation
    package let onCreateProject: () -> Void
    package let onOpenProject: (UUID) -> Void
    package let onOpenMeeting: (UUID) -> Void
    package let onShowProjectCatalog: () -> Void
    package let onShowArtifacts: () -> Void
    package let onEditProject: (ProjectOverviewItem) -> Void
    package let onRequestProjectDeletion: (ProjectOverviewItem) -> Void

    private var canEdit: Bool { sidebarViewModel.canEditCurrentWorkspace }
    @Preference(UIPreferenceKeys.artifactsBetaEnabled) private var artifactsBetaEnabled = false

    package var body: some View {
        projectCatalog
            .onChange(of: sidebarViewModel.allProjectItems) {
                reconcileVisibleProject()
            }
    }

    @ViewBuilder
    private var projectCatalog: some View {
        if settings.currentWorkspace == nil {
            ContentUnavailableView {
                Label(L10n.noWorkspaceSelected, systemImage: ProjectIcon.workspace.systemImageName)
            } description: {
                Text(L10n.projectManagementNoWorkspaceDescription)
            }
        } else if !sidebarViewModel.isProjectCatalogLoaded {
            ProgressView(L10n.loadingProjects)
        } else if sidebarViewModel.projectCatalogLoadFailed {
            ContentUnavailableView {
                Label(L10n.projectCatalogLoadFailed, systemImage: "exclamationmark.triangle")
            } description: {
                Text(L10n.projectCatalogLoadFailedDescription)
            } actions: {
                Button(L10n.retry, action: sidebarViewModel.retryProjectCatalogLoading)
            }
        } else if mainWindowNavigation
            .currentLocation == .workspaceHome || (mainWindowNavigation.currentLocation == .artifacts && !artifactsBetaEnabled),
            let workspace = sidebarViewModel.currentWorkspace {
            WorkspaceHomeView(
                workspaceName: workspace.name,
                workspaceID: workspace.id,
                meetingStore: sidebarViewModel.workspaceReads,
                artifactStore: sidebarViewModel.artifactPresentation,
                projects: sidebarViewModel.allProjectItems,
                canEdit: canEdit,
                appearanceForProject: projectAppearance,
                onOpenMeeting: onOpenMeeting,
                onOpenProject: onOpenProject,
                onShowProjects: onShowProjectCatalog,
                onShowArtifacts: artifactsBetaEnabled ? onShowArtifacts : nil
            )
        } else if mainWindowNavigation.currentLocation == .artifacts {
            ArtifactCatalogView(workspaceID: sidebarViewModel.currentWorkspace?.id, store: sidebarViewModel.artifactPresentation, canEdit: canEdit)
        } else if case let .project(projectID) = mainWindowNavigation.currentLocation,
                  let project = sidebarViewModel.allProjectItems.first(where: { $0.projectId == projectID }) {
            ProjectDetailView(
                project: project,
                projects: sidebarViewModel.allProjectItems,
                appearance: projectAppearance(project.projectId),
                appearanceForProject: projectAppearance,
                workspaceID: sidebarViewModel.currentWorkspace?.id,
                store: sidebarViewModel.workspaceReads,
                workspaceChangeToken: sidebarViewModel.workspaceChangeToken,
                displayMode: mainWindowNavigation.projectDetailDisplayMode(workspaceId: sidebarViewModel.currentWorkspace?.id),
                onChangeDisplayMode: {
                    mainWindowNavigation.setProjectDetailDisplayMode($0, workspaceId: sidebarViewModel.currentWorkspace?.id)
                },
                onBack: onShowProjectCatalog,
                canEdit: canEdit,
                onEdit: { onEditProject(project) },
                onOpenMeeting: onOpenMeeting
            )
        } else {
            ProjectCatalogView(
                projects: sidebarViewModel.allProjectItems,
                pinnedProjectIDs: Set(mainWindowNavigation.pinnedProjectIDs(workspaceId: sidebarViewModel.currentWorkspace?.id)),
                canEdit: canEdit,
                canCreateMeeting: canEdit && !captionViewModel.isRecordingStartPending && !captionViewModel.isFinalizingRecording,
                appearanceForProject: projectAppearance,
                onOpenProject: { onOpenProject($0.projectId) },
                onEditProject: onEditProject,
                onDeleteProject: onRequestProjectDeletion,
                onTogglePin: toggleProjectPin,
                onCreateMeeting: recordingCoordinator.createDraftMeeting,
                onCreateProject: onCreateProject
            )
        }
    }

    private func reconcileVisibleProject() {
        guard case let .project(projectID) = mainWindowNavigation.currentLocation,
              !sidebarViewModel.allProjectItems.contains(where: { $0.projectId == projectID }) else { return }
        onShowProjectCatalog()
    }

    private func toggleProjectPin(_ project: ProjectOverviewItem) {
        mainWindowNavigation.toggleProjectPin(project.projectId, workspaceId: sidebarViewModel.currentWorkspace?.id)
    }

    private func projectAppearance(_ projectId: UUID) -> ProjectAppearance {
        mainWindowNavigation.projectAppearance(
            for: projectId,
            in: sidebarViewModel.projectItemsByID,
            workspaceId: sidebarViewModel.currentWorkspace?.id
        )
    }
}
