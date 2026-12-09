import DahliaFoundation
import SwiftUI

package struct ProjectEditorPresentation: View {
    package let request: ProjectEditorRequest
    package let parentProjects: [ProjectOverviewItem]
    package let projectName: String
    package let appearance: ProjectAppearance
    package let appearanceForParentProject: (UUID) -> ProjectAppearance
    package let onCancel: () -> Void
    package let onDelete: (() -> Void)?
    package let onSave: (String, String, UUID?, ProjectType, ProjectAppearance) async -> String?

    @State private var isSaving = false

    package var body: some View {
        let project = request.project
        ZStack {
            DahliaModalBackdrop(action: cancel)

            ProjectEditorSheet(
                title: project == nil ? L10n.createProject : L10n.editProject,
                actionTitle: project == nil ? L10n.createProject : L10n.save,
                parentProjects: parentProjects,
                projectName: projectName,
                projectDescription: project?.projectDescription ?? "",
                parentProjectId: project?.parentProjectId,
                projectType: project?.effectiveProjectType ?? .undefined,
                appearance: appearance,
                isSaving: $isSaving,
                initiallyFocusesName: project == nil,
                appearanceForParentProject: appearanceForParentProject,
                onCancel: cancel,
                onDelete: onDelete,
                onSave: onSave
            )
            .dahliaModalSurface()
        }
        .transition(.identity)
    }

    private func cancel() {
        guard !isSaving else { return }
        onCancel()
    }

    package init(
        request: ProjectEditorRequest,
        parentProjects: [ProjectOverviewItem],
        projectName: String,
        appearance: ProjectAppearance,
        appearanceForParentProject: @escaping (UUID) -> ProjectAppearance,
        onCancel: @escaping () -> Void,
        onDelete: (() -> Void)? = nil,
        onSave: @escaping (String, String, UUID?, ProjectType, ProjectAppearance) async -> String?
    ) {
        self.request = request
        self.parentProjects = parentProjects
        self.projectName = projectName
        self.appearance = appearance
        self.appearanceForParentProject = appearanceForParentProject
        self.onCancel = onCancel
        self.onDelete = onDelete
        self.onSave = onSave
    }
}
