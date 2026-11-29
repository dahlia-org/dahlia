import SwiftUI

struct ProjectEditorPresentation: View {
    let request: ProjectEditorRequest
    let parentProjects: [ProjectOverviewItem]
    let projectName: String
    let appearance: ProjectAppearance
    let appearanceForParentProject: (UUID) -> ProjectAppearance
    let onCancel: () -> Void
    let onDelete: (() -> Void)?
    let onSave: (String, String, UUID?, ProjectType, ProjectAppearance) async -> String?

    @State private var isSaving = false

    var body: some View {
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
}
