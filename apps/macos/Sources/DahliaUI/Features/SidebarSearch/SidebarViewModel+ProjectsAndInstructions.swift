import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

package extension SidebarViewModel {

    // MARK: - Instruction CRUD

    func useInstructionForSummary(_ instructionID: UUID?) {
        settings.selectedInstructionID = instructionID
    }

    func createInstruction() async -> InstructionRecord? {
        guard let workspace = currentWorkspace,
              let dbQueue else { return nil }

        do {
            let instruction = try await InstructionStore(database: dbQueue).createInstruction(
                workspaceId: workspace.id,
                name: nextInstructionName(),
                content: AppPreferences.defaultSummaryPrompt
            )
            guard currentWorkspace?.id == workspace.id else { return nil }
            selectedInstruction = instruction
            return instruction
        } catch {
            guard currentWorkspace?.id == workspace.id else { return nil }
            lastError = error.localizedDescription
            return nil
        }
    }

    func updateInstruction(id: UUID, name: String, content: String) async {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, let dbQueue else { return }

        let workspaceID = currentWorkspace?.id
        do {
            try await InstructionStore(database: dbQueue).updateInstruction(id: id, name: trimmedName, content: content)
        } catch {
            guard currentWorkspace?.id == workspaceID else { return }
            lastError = error.localizedDescription
        }
    }

    func deleteInstruction(id: UUID) async {
        guard let dbQueue else { return }
        let workspaceID = currentWorkspace?.id
        do {
            try await InstructionStore(database: dbQueue).deleteInstruction(id: id)
            guard currentWorkspace?.id == workspaceID else { return }
            if selectedInstruction?.id == id {
                selectedInstruction = nil
            }
            if settings.selectedInstructionID == id {
                settings.selectedInstructionID = nil
            }
        } catch {
            guard currentWorkspace?.id == workspaceID else { return }
            lastError = error.localizedDescription
        }
    }

    private func nextInstructionName() -> String {
        let existingNames = Set(allInstructions.map(\.name))
        var name = "new_instruction"
        var counter = 1

        while existingNames.contains(name) {
            name = "new_instruction_\(counter)"
            counter += 1
        }

        return name
    }

    // MARK: - Project Helpers

    func retryProjectCatalogLoading() {
        guard let dbQueue, let workspace = currentWorkspace else { return }
        startProjectOverviewObservation(dbQueue: dbQueue, workspaceId: workspace.id)
    }

    func createProject(
        name: String,
        parentProjectId: UUID?,
        projectType: ProjectType? = nil,
        description: String = "",
        appearance: ProjectAppearance? = nil
    ) async -> ProjectRecord? {
        await performProjectMutation { service in
            try await service.createProject(
                name: name,
                parentProjectId: parentProjectId,
                projectType: projectType,
                description: description,
                appearance: appearance
            )
        }
    }

    func updateProject(
        id: UUID,
        name: String,
        parentProjectId: UUID?,
        projectType: ProjectType,
        description: String,
        expectedRevision: Int,
        appearance: ProjectAppearance? = nil
    ) async -> ProjectRecord? {
        await performProjectMutation { service in
            try await service.updateProject(
                id: id,
                name: name,
                parentProjectId: parentProjectId,
                projectType: projectType,
                description: description,
                expectedRevision: expectedRevision,
                appearance: appearance
            )
        }
    }

    @discardableResult
    func deleteProjectHierarchy(
        id: UUID,
        meetingDisposition: ProjectMeetingDisposition,
        deletesSummaryFiles: Bool = false
    ) async -> Bool {
        await performProjectMutation { service in
            try await service.deleteProjectHierarchy(
                id: id,
                meetingDisposition: meetingDisposition,
                deletesSummaryFiles: deletesSummaryFiles
            )
        } != nil
    }

    private func performProjectMutation<Result>(
        _ operation: (ProjectWorkspaceService) async throws -> Result
    ) async -> Result? {
        guard canEditCurrentWorkspace, let projectWorkspaceService else { return nil }
        let workspaceID = currentWorkspace?.id
        do {
            let result = try await operation(projectWorkspaceService)
            guard currentWorkspace?.id == workspaceID else { return nil }
            lastError = nil
            return result
        } catch {
            guard currentWorkspace?.id == workspaceID else { return nil }
            lastError = error.localizedDescription
            return nil
        }
    }

    /// プロジェクトを取得または作成し、派生する Summary 書き出し先 URL を返す。
    func fetchOrCreateProject(name: String) async -> (record: ProjectRecord, url: URL?)? {
        guard canEditCurrentWorkspace,
              let workspace = currentWorkspace,
              let projectWorkspaceService else { return nil }

        do {
            let record = try await projectWorkspaceService.fetchOrCreateRootProject(name: name)
            guard currentWorkspace?.id == workspace.id else { return nil }
            let projectURL = workspace.url?.appending(path: record.path, directoryHint: .isDirectory)
            return (record, projectURL)
        } catch {
            guard currentWorkspace?.id == workspace.id else { return nil }
            lastError = error.localizedDescription
            return nil
        }
    }
}
