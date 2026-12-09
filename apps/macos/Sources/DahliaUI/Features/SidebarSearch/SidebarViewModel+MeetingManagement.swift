import DahliaDomain
import Foundation

package extension SidebarViewModel {
    private static let tagColorPalette = [
        "#FF6B6B", "#4ECDC4", "#45B7D1", "#96CEB4",
        "#FFEAA7", "#DDA0DD", "#98D8C8", "#F7DC6F",
        "#BB8FCE", "#85C1E9",
    ]

    func renameMeeting(id: UUID, newName: String) {
        guard canEditCurrentWorkspace, let dbQueue else { return }
        let workspaceID = currentWorkspace?.id
        Task {
            do {
                try await MeetingWriteStore(database: dbQueue).renameMeeting(id: id, newName: newName)
                guard currentWorkspace?.id == workspaceID else { return }
                updateCachedMeetingName(id: id, name: newName)
            } catch {
                guard currentWorkspace?.id == workspaceID else { return }
                lastError = error.localizedDescription
            }
        }
    }

    func addTagToMeeting(id: UUID, tag: String) {
        let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let dbQueue else { return }
        let colorHex = Self.tagColorPalette.randomElement() ?? "#808080"
        let workspaceID = currentWorkspace?.id
        Task {
            do {
                try await MeetingWriteStore(database: dbQueue).addTag(name: trimmed, toMeetingId: id, colorHex: colorHex)
            } catch {
                if currentWorkspace?.id == workspaceID { lastError = error.localizedDescription }
            }
            if currentWorkspace?.id == workspaceID { restartCurrentMeetingSearch() }
        }
    }

    func removeTagFromMeeting(id: UUID, tag: String) {
        guard let dbQueue else { return }
        let workspaceID = currentWorkspace?.id
        Task {
            do {
                try await MeetingWriteStore(database: dbQueue).removeTag(name: tag, fromMeetingId: id)
            } catch {
                if currentWorkspace?.id == workspaceID { lastError = error.localizedDescription }
            }
            if currentWorkspace?.id == workspaceID { restartCurrentMeetingSearch() }
        }
    }

    func deleteMeetings(ids: Set<UUID>) {
        guard canEditCurrentWorkspace, !ids.isEmpty else { return }
        guard let dbQueue else { return }
        let workspaceID = currentWorkspace?.id
        Task {
            do {
                try await MeetingDeletionStore(database: dbQueue).deleteMeetings(ids: ids)
                guard currentWorkspace?.id == workspaceID else { return }
                removeCachedMeetings(ids: ids)
                selectedMeetingIds.subtract(ids)
            } catch {
                if currentWorkspace?.id == workspaceID { lastError = error.localizedDescription }
            }
        }
    }

    @discardableResult
    func moveMeeting(id: UUID, toProjectId: UUID?) async -> Bool {
        guard canEditCurrentWorkspace, let projectWorkspaceService else { return false }
        let workspaceID = currentWorkspace?.id
        do {
            try await projectWorkspaceService.moveMeeting(id: id, toProjectId: toProjectId)
            guard currentWorkspace?.id == workspaceID else { return false }
            let projectName = toProjectId.flatMap { projectId in
                allProjectItems.first(where: { $0.projectId == projectId })?.projectName
            }
            updateCachedMeetingProject(id: id, projectId: toProjectId, projectName: projectName)
            restartCurrentMeetingSearch()
            lastError = nil
            return true
        } catch {
            guard currentWorkspace?.id == workspaceID else { return false }
            lastError = error.localizedDescription
            return false
        }
    }

    @discardableResult
    func moveMeetings(ids: Set<UUID>, toProjectId: UUID?) async -> Bool {
        guard canEditCurrentWorkspace, let projectWorkspaceService, !ids.isEmpty else { return false }
        let workspaceID = currentWorkspace?.id
        do {
            try await projectWorkspaceService.moveMeetings(ids: ids, toProjectId: toProjectId)
            guard currentWorkspace?.id == workspaceID else { return false }
            let projectName = toProjectId.flatMap { projectId in
                allProjectItems.first(where: { $0.projectId == projectId })?.projectName
            }
            for id in ids {
                updateCachedMeetingProject(id: id, projectId: toProjectId, projectName: projectName)
            }
            restartCurrentMeetingSearch()
            lastError = nil
            return true
        } catch {
            guard currentWorkspace?.id == workspaceID else { return false }
            lastError = error.localizedDescription
            return false
        }
    }
}
