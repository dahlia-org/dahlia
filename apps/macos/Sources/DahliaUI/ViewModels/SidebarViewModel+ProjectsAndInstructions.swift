import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

package extension SidebarViewModel {

    // MARK: - Instruction CRUD

    func useInstructionForSummary(_ instructionID: UUID?) {
        settings.selectedInstructionID = instructionID
    }

    func createInstruction() -> InstructionRecord? {
        guard let workspace = currentWorkspace,
              let meetingRepository else { return nil }

        do {
            let instruction = try meetingRepository.createInstruction(
                workspaceId: workspace.id,
                name: nextInstructionName(),
                content: AppPreferences.defaultSummaryPrompt
            )
            selectedInstruction = instruction
            return instruction
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    func updateInstruction(id: UUID, name: String, content: String) {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return }

        do {
            try meetingRepository?.updateInstruction(id: id, name: trimmedName, content: content)
        } catch {
            lastError = error.localizedDescription
        }
    }

    func deleteInstruction(id: UUID) {
        do {
            try meetingRepository?.deleteInstruction(id: id)
            if selectedInstruction?.id == id {
                selectedInstruction = nil
            }
            if settings.selectedInstructionID == id {
                settings.selectedInstructionID = nil
            }
        } catch {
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
    ) -> ProjectRecord? {
        guard canEditCurrentWorkspace, let projectWorkspaceService else { return nil }
        do {
            let project = try projectWorkspaceService.createProject(
                name: name,
                parentProjectId: parentProjectId,
                projectType: projectType,
                description: description,
                appearance: appearance
            )
            lastError = nil
            return project
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    func renameProject(
        id: UUID,
        newName: String,
        expectedRevision: Int? = nil
    ) -> ProjectRecord? {
        guard canEditCurrentWorkspace, let projectWorkspaceService else { return nil }
        do {
            let project = try projectWorkspaceService.renameProject(
                id: id,
                newName: newName,
                expectedRevision: expectedRevision
            )
            lastError = nil
            return project
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    func reparentProject(
        id: UUID,
        parentProjectId: UUID?,
        expectedRevision: Int? = nil
    ) -> ProjectRecord? {
        guard canEditCurrentWorkspace, let projectWorkspaceService else { return nil }
        do {
            let project = try projectWorkspaceService.reparentProject(
                id: id,
                parentProjectId: parentProjectId,
                expectedRevision: expectedRevision
            )
            lastError = nil
            return project
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    func updateRootProjectType(
        id: UUID,
        projectType: ProjectType,
        expectedRevision: Int? = nil
    ) -> ProjectRecord? {
        guard canEditCurrentWorkspace, let projectWorkspaceService else { return nil }
        do {
            let project = try projectWorkspaceService.updateRootProjectType(
                id: id,
                projectType: projectType,
                expectedRevision: expectedRevision
            )
            lastError = nil
            return project
        } catch {
            lastError = error.localizedDescription
            return nil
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
        guard canEditCurrentWorkspace, let projectWorkspaceService else { return nil }
        do {
            let project = try await projectWorkspaceService.updateProjectAsync(
                id: id,
                name: name,
                parentProjectId: parentProjectId,
                projectType: projectType,
                description: description,
                expectedRevision: expectedRevision,
                appearance: appearance
            )
            lastError = nil
            return project
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    @discardableResult
    func deleteProjectHierarchy(
        id: UUID,
        meetingDisposition: ProjectMeetingDisposition,
        deletesSummaryFiles: Bool = false
    ) async -> Bool {
        guard canEditCurrentWorkspace, let projectWorkspaceService else { return false }
        do {
            try await projectWorkspaceService.deleteProjectHierarchy(
                id: id,
                meetingDisposition: meetingDisposition,
                deletesSummaryFiles: deletesSummaryFiles
            )
            lastError = nil
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    /// プロジェクトを取得または作成し、派生する Summary 書き出し先 URL を返す。
    func fetchOrCreateProject(name: String) -> (record: ProjectRecord, url: URL?)? {
        guard canEditCurrentWorkspace,
              let workspace = currentWorkspace,
              let projectWorkspaceService else { return nil }

        do {
            let record = try projectWorkspaceService.fetchOrCreateRootProject(name: name)
            let projectURL = workspace.url?.appending(path: record.path, directoryHint: .isDirectory)
            return (record, projectURL)
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }
}
