import DahliaFoundation
import SwiftUI

package struct ProjectEditorSheet: View {
    package let title: String
    package let actionTitle: String
    package let parentProjects: [ProjectOverviewItem]
    package let onCancel: () -> Void
    package let onDelete: (() -> Void)?
    package let initiallyFocusesName: Bool
    package let appearanceForParentProject: (UUID) -> ProjectAppearance
    package let onSave: (String, String, UUID?, ProjectType, ProjectAppearance) async -> String?
    @Binding var isSaving: Bool

    @State private var projectName: String
    @State private var projectDescription: String
    @State private var parentProjectId: UUID?
    @State private var projectType: ProjectType
    @State private var appearance: ProjectAppearance
    @State private var rootAppearance: ProjectAppearance
    @State private var hasRootAppearanceDraft: Bool
    @State private var errorMessage = ""
    @FocusState private var isProjectNameFocused: Bool
    @FocusState private var isProjectDescriptionFocused: Bool

    package init(
        title: String,
        actionTitle: String,
        parentProjects: [ProjectOverviewItem],
        projectName: String,
        projectDescription: String,
        parentProjectId: UUID?,
        projectType: ProjectType,
        appearance: ProjectAppearance,
        isSaving: Binding<Bool>,
        initiallyFocusesName: Bool,
        appearanceForParentProject: @escaping (UUID) -> ProjectAppearance,
        onCancel: @escaping () -> Void,
        onDelete: (() -> Void)? = nil,
        onSave: @escaping (String, String, UUID?, ProjectType, ProjectAppearance) async -> String?
    ) {
        self.title = title
        self.actionTitle = actionTitle
        self.parentProjects = parentProjects
        self.initiallyFocusesName = initiallyFocusesName
        self.appearanceForParentProject = appearanceForParentProject
        self.onCancel = onCancel
        self.onDelete = onDelete
        self.onSave = onSave
        _isSaving = isSaving
        _projectName = State(initialValue: projectName)
        _projectDescription = State(initialValue: projectDescription)
        _parentProjectId = State(initialValue: parentProjectId)
        _projectType = State(initialValue: projectType)
        _appearance = State(initialValue: appearance)
        _rootAppearance = State(initialValue: appearance)
        _hasRootAppearanceDraft = State(initialValue: parentProjectId == nil)
    }

    package var body: some View {
        ZStack {
            Button(action: { isProjectNameFocused = false }) {
                Color.clear
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .focusable(false)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 22) {
                ProjectEditorSheetHeader(title: title, isDisabled: isSaving, onClose: onCancel)

                ScrollView {
                    ZStack {
                        Button(action: { isProjectNameFocused = false }) {
                            Color.clear
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .focusable(false)
                        .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: 22) {
                            if !errorMessage.isEmpty {
                                SettingsStatusMessage(
                                    text: errorMessage,
                                    systemImage: "exclamationmark.triangle",
                                    tint: .orange
                                )
                            }

                            ProjectNameAppearanceField(
                                projectName: $projectName,
                                appearance: $appearance,
                                isProjectNameFocused: $isProjectNameFocused,
                                isAppearanceEditable: parentProjectId == nil,
                                onSubmit: save
                            )

                            ProjectEditorDescriptionField(
                                description: $projectDescription,
                                isFocused: $isProjectDescriptionFocused
                            )

                            ProjectEditorHierarchyFields(
                                parentProjects: parentProjects,
                                parentProjectId: $parentProjectId,
                                projectType: $projectType
                            )
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .disabled(isSaving)

                ProjectEditorActions(
                    actionTitle: actionTitle,
                    isSaving: isSaving,
                    isSaveDisabled: trimmedProjectName.isEmpty,
                    onCancel: onCancel,
                    onDelete: onDelete,
                    onSave: save
                )
            }
        }
        .padding(24)
        .frame(width: 560, height: 500)
        .background(Color(nsColor: .windowBackgroundColor))
        .defaultFocus($isProjectNameFocused, initiallyFocusesName)
        .onChange(of: parentProjectId) { previousParentProjectId, parentProjectId in
            if let parentProjectId {
                if previousParentProjectId == nil, hasRootAppearanceDraft {
                    rootAppearance = appearance
                }
                appearance = appearanceForParentProject(parentProjectId)
                if !hasRootAppearanceDraft {
                    rootAppearance = appearance
                }
            } else {
                appearance = rootAppearance
                hasRootAppearanceDraft = true
            }
        }
    }

    private var trimmedProjectName: String {
        projectName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func save() {
        guard !trimmedProjectName.isEmpty, !isSaving else { return }
        isSaving = true
        errorMessage = ""
        Task {
            if let error = await onSave(
                trimmedProjectName,
                projectDescription,
                parentProjectId,
                projectType,
                appearance
            ) {
                errorMessage = error
                isSaving = false
            }
        }
    }
}
