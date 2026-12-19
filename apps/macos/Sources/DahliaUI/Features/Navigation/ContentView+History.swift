import DahliaDomain
import DahliaFoundation
import SwiftUI

package extension ContentView {
    func showProjectCatalog() {
        showWorkspacePage(.projects)
    }

    func showWorkspacePage(_ location: MainWindowLocation) {
        mainWindowNavigation.recordNavigation(to: location)
        syncChatContext()
    }

    func openProjectDetail(_ id: UUID) {
        mainWindowNavigation.recordNavigation(to: .project(id))
        syncChatContext()
    }

    func openProjectMeeting(_ id: UUID) {
        guard viewModel.canChangeDisplayedMeeting else { return }
        mainWindowNavigation.showMeetings()
        sidebarViewModel.selectMeeting(id)
    }

    func presentProjectCreation() {
        guard sidebarViewModel.canEditCurrentWorkspace else { return }
        projectEditorRequest = .create
    }

    func presentProjectEditor(_ project: ProjectOverviewItem) {
        projectEditorRequest = .edit(project)
    }

    func dismissProjectEditor() {
        projectEditorRequest = nil
    }

    func requestProjectDeletionFromEditor(_ project: ProjectOverviewItem) {
        projectPendingDeletion = project
    }

    func dismissProjectDeletion() {
        projectPendingDeletion = nil
    }

    func saveProjectEditor(
        request: ProjectEditorRequest,
        name: String,
        description: String,
        parentProjectId: UUID?,
        projectType: ProjectType,
        appearance: ProjectAppearance
    ) async -> String? {
        switch request {
        case .create:
            await createProject(
                name: name,
                description: description,
                parentProjectId: parentProjectId,
                projectType: projectType,
                appearance: appearance
            )
        case let .edit(project):
            await updateProject(
                project,
                name: name,
                description: description,
                parentProjectId: parentProjectId,
                projectType: projectType,
                appearance: appearance,
                expectedRevision: project.revision
            )
        }
    }

    func createProject(
        name: String,
        description: String,
        parentProjectId: UUID?,
        projectType: ProjectType,
        appearance: ProjectAppearance
    ) async -> String? {
        guard await sidebarViewModel.createProject(
            name: name,
            parentProjectId: parentProjectId,
            projectType: parentProjectId == nil ? projectType : nil,
            description: description,
            appearance: parentProjectId == nil ? appearance : nil
        ) != nil else {
            return sidebarViewModel.lastError ?? L10n.projectCreationFailedDescription
        }

        dismissProjectEditor()
        showProjectCatalog()
        return nil
    }

    func updateProject(
        _ project: ProjectOverviewItem,
        name: String,
        description: String,
        parentProjectId: UUID?,
        projectType: ProjectType,
        appearance: ProjectAppearance,
        expectedRevision: Int
    ) async -> String? {
        let projectDataChanged = name != projectDisplayName(project)
            || (parentProjectId == nil && appearance != projectAppearance(project))
            || description != project.projectDescription
            || parentProjectId != project.parentProjectId
            || (parentProjectId == nil && projectType != project.effectiveProjectType)
        if projectDataChanged {
            guard await sidebarViewModel.updateProject(
                id: project.projectId,
                name: name,
                parentProjectId: parentProjectId,
                projectType: projectType,
                description: description,
                expectedRevision: expectedRevision,
                appearance: parentProjectId == nil ? appearance : nil
            ) != nil else {
                return sidebarViewModel.lastError ?? L10n.projectOperationFailedDescription
            }
        }

        dismissProjectEditor()
        return nil
    }

    func projectAppearance(_ project: ProjectOverviewItem) -> ProjectAppearance {
        mainWindowNavigation.projectAppearance(
            for: project.projectId,
            in: sidebarViewModel.projectItemsByID,
            workspaceId: sidebarViewModel.currentWorkspace?.id
        )
    }

    func projectAppearance(_ projectId: UUID) -> ProjectAppearance {
        mainWindowNavigation.projectAppearance(
            for: projectId,
            in: sidebarViewModel.projectItemsByID,
            workspaceId: sidebarViewModel.currentWorkspace?.id
        )
    }

    func projectDisplayName(_ project: ProjectOverviewItem) -> String {
        project.projectDisplayName.nilIfBlank
            ?? project.projectName.split(separator: "/").last.map(String.init)
            ?? project.projectName
    }

    func prepareSectionWithoutMeeting() {
        isShowingUnprocessedRecordings = false
        viewModel.details.clearCurrentMeetingForProjectNavigation()
        sidebarViewModel.clearMeetingSelection()
        syncChatContext()
    }

    func prepareInitialPresentation() {
        if mainWindowNavigation.hasInitializedNavigationHistory {
            restoreCurrentPresentation()
            return
        }
        if isShowingFullScreenChat {
            mainWindowNavigation.initializeNavigationHistoryIfNeeded(to: .chat)
            restoreFullScreenChatPresentation()
            return
        }
        if mainWindowNavigation.section == .projects {
            prepareSectionWithoutMeeting()
            mainWindowNavigation.initializeNavigationHistoryIfNeeded(
                to: .projects
            )
            return
        }
        if sidebarViewModel.selectedMeetingIds.count == 1,
           let detail = sidebarViewModel.selectedMeetingDetail,
           viewModel.details.currentMeetingId != detail.meetingId {
            handleMeetingSelection(detail)
        }
        let initialLocation = sidebarViewModel.selectedMeetingId.map(MainWindowLocation.meeting)
            ?? .upcomingSchedule
        mainWindowNavigation.initializeNavigationHistoryIfNeeded(to: initialLocation)
        syncChatContext()
    }

    func restoreCurrentPresentation() {
        if sidebarViewModel.selectedMeetingIds.count > 1 {
            mainWindowNavigation.showMeetings()
            isShowingUnprocessedRecordings = false
            syncChatContext()
            return
        }

        restoreNavigation(mainWindowNavigation.currentLocation)
        syncChatContext()
    }

    func goBack() {
        guard canNavigateHistory else { return }
        Task {
            await mainWindowNavigation.goBack(
                validatingWith: validateNavigation,
                restoringWith: restoreNavigation
            )
        }
    }

    func goForward() {
        guard canNavigateHistory else { return }
        Task {
            await mainWindowNavigation.goForward(
                validatingWith: validateNavigation,
                restoringWith: restoreNavigation
            )
        }
    }

    func validateNavigation(_ location: MainWindowLocation) async -> Bool {
        switch location {
        case .upcomingSchedule, .unprocessedRecordings, .chat, .inbox:
            return true
        case let .chatDraft(accountID, sessionID):
            return chatCoordinator.session(for: sessionID)?.accountID == accountID
                && chatCoordinator.dockedSession.accountID == accountID
        case let .chatThread(accountID, threadID):
            return await chatCoordinator.canRestoreThread(id: threadID, accountID: accountID)
        case let .meeting(meetingID):
            let selectedMeetingIds = sidebarViewModel.selectedMeetingIds
            let draftMeeting = viewModel.details.draftMeeting
            let currentMeetingID = viewModel.details.currentMeetingId
            let isRecordingStartPending = viewModel.isRecordingStartPending
            let isFinalizingRecording = viewModel.isFinalizingRecording
            let exists = await sidebarViewModel.containsMeeting(id: meetingID)
            guard canNavigateHistory,
                  sidebarViewModel.selectedMeetingIds == selectedMeetingIds,
                  viewModel.details.draftMeeting == draftMeeting,
                  viewModel.details.currentMeetingId == currentMeetingID,
                  viewModel.isRecordingStartPending == isRecordingStartPending,
                  viewModel.isFinalizingRecording == isFinalizingRecording else {
                mainWindowNavigation.cancelHistoryNavigation()
                return false
            }
            return exists
        case .meetingDraft:
            return sidebarViewModel.dbQueue != nil && sidebarViewModel.currentWorkspace != nil
        case .projects, .workspaceHome:
            return true
        case let .project(projectID):
            return sidebarViewModel.allProjectItems.contains(where: { $0.projectId == projectID })
        }
    }

    func restoreNavigation(_ location: MainWindowLocation) {
        switch location {
        case .upcomingSchedule:
            displayUpcomingSchedule()
        case .unprocessedRecordings:
            displayUnprocessedRecordings()
        case let .meeting(meetingID):
            mainWindowNavigation.showMeetings()
            isShowingUnprocessedRecordings = false
            sidebarViewModel.selectMeeting(meetingID)
        case let .meetingDraft(draftMeeting, noteText):
            guard let dbQueue = sidebarViewModel.dbQueue,
                  let workspace = sidebarViewModel.currentWorkspace else { return }
            mainWindowNavigation.showMeetings()
            isShowingUnprocessedRecordings = false
            guard viewModel.details.draftMeeting?.id != draftMeeting.id else { return }
            sidebarViewModel.clearMeetingSelection()
            viewModel.details.restoreDraftMeeting(
                draftMeeting,
                noteText: noteText,
                dbQueue: dbQueue,
                workspaceURL: workspace.url
            )
        case .projects, .project, .workspaceHome:
            mainWindowNavigation.showProjects()
        case .inbox:
            dismissChatConfiguration()
        case .chat:
            restoreFullScreenChatPresentation()
            if chatCoordinator.dockedSession.backendThreadID != nil {
                chatCoordinator.newDockedChat(showDockedSidebar: false)
            }
        case let .chatDraft(accountID, sessionID):
            guard chatCoordinator.session(for: sessionID)?.accountID == accountID else { return }
            chatCoordinator.showLiveSession(sessionID, showDockedSidebar: false)
            restoreFullScreenChatPresentation()
        case let .chatThread(accountID, threadID):
            restoreFullScreenChatPresentation()
            Task {
                guard mainWindowNavigation.currentLocation == location,
                      chatCoordinator.dockedSession.accountID == accountID else { return }
                let thread = ChatThreadSummary(id: threadID, title: "", updatedAt: .now)
                _ = await chatCoordinator.openHistoryThread(thread, showDockedSidebar: false, reattachDetachedSession: true)
            }
        }
        syncChatContext()
    }

    func deleteProject(
        _ project: ProjectOverviewItem,
        meetingDisposition: ProjectMeetingDisposition,
        deletesSummaryFiles: Bool
    ) async -> String? {
        guard await sidebarViewModel.deleteProjectHierarchy(
            id: project.projectId,
            meetingDisposition: meetingDisposition,
            deletesSummaryFiles: deletesSummaryFiles
        ) else {
            return sidebarViewModel.lastError ?? L10n.projectOperationFailedDescription
        }
        dismissProjectEditor()
        return nil
    }

    func handleMeetingSelection(_ detail: MeetingDetailItem) {
        guard let dbQueue = sidebarViewModel.dbQueue,
              let workspace = sidebarViewModel.currentWorkspace,
              sidebarViewModel.selectedMeetingId == detail.meetingId,
              detail.workspaceId == workspace.id else { return }

        viewModel.details.loadMeeting(
            detail.meetingId,
            dbQueue: dbQueue,
            projectURL: detail.projectName.flatMap { projectName in
                workspace.url?.appending(path: projectName, directoryHint: .isDirectory)
            },
            projectId: detail.projectId,
            projectName: detail.projectName,
            workspaceURL: workspace.url
        )
    }

    func loadSelectedMeetingIfPossible() {
        guard canLoadSelectedMeeting,
              let detail = sidebarViewModel.selectedMeetingDetail,
              detail.meetingId != viewModel.details.currentMeetingId else { return }
        handleMeetingSelection(detail)
    }
}
