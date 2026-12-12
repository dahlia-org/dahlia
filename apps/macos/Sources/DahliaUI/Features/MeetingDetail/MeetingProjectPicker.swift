import DahliaFoundation
import SwiftUI

// MARK: - Project Picker

package struct MeetingProjectPicker: View {
    package enum Style {
        case regular
        case compact
    }

    @Environment(MainWindowNavigation.self) private var mainWindowNavigation
    @Bindable var viewModel: RecordingStore
    package var sidebarViewModel: SidebarViewModel
    package var style: Style = .regular

    @State private var showProjectPopover = false
    @State private var projectInput = ""
    @FocusState private var isProjectFieldFocused: Bool
    @FocusState private var isRemoveFocused: Bool
    @State private var isHovered = false
    @State private var isAssigningProject = false

    private var hasProjectAssignment: Bool {
        viewModel.details.currentProjectId != nil
    }

    private var canEdit: Bool {
        sidebarViewModel.canEditCurrentWorkspace
    }

    private var showsRemoveButton: Bool {
        canEdit && hasProjectAssignment && (isHovered || isRemoveFocused)
    }

    private var trimmedProjectInput: String {
        projectInput.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var currentProjectName: String? {
        guard let projectId = viewModel.details.currentProjectId else { return nil }
        return sidebarViewModel.flatProjects.first(where: { $0.id == projectId })?.name
    }

    private var currentProjectTint: Color? {
        guard let projectId = viewModel.details.currentProjectId else { return nil }
        guard let project = sidebarViewModel.projectItemsByID[projectId] else { return nil }
        return mainWindowNavigation.projectAppearance(
            for: project.projectId,
            in: sidebarViewModel.projectItemsByID,
            workspaceId: sidebarViewModel.currentWorkspace?.id
        ).color.color
    }

    private var filteredProjects: [FlatProjectRow] {
        guard !trimmedProjectInput.isEmpty else { return sidebarViewModel.flatProjects }
        return sidebarViewModel.flatProjects.filter { project in
            project.name.localizedStandardContains(trimmedProjectInput)
                || project.displayName.localizedStandardContains(trimmedProjectInput)
        }
    }

    private var shouldShowCreateSuggestion: Bool {
        canEdit
            && !trimmedProjectInput.isEmpty
            && !filteredProjects.contains(where: {
                $0.name.caseInsensitiveCompare(trimmedProjectInput) == .orderedSame
            })
    }

    private var emptyProjectMessage: String {
        sidebarViewModel.flatProjects.isEmpty && trimmedProjectInput.isEmpty ? L10n.noProjectsYet : L10n.noResultsFound
    }

    package var body: some View {
        HStack(spacing: style == .compact ? 3 : 4) {
            ZStack {
                Image(systemName: "folder")
                    .font(.dahliaSecondary)
                    .foregroundStyle(DahliaDesign.secondaryTextColor)
                    .opacity(showsRemoveButton ? 0 : 1)

                if hasProjectAssignment {
                    Button(action: clearProject) {
                        Image(systemName: "xmark")
                            .font(.system(size: DahliaTypography.size(offset: -6), weight: .bold))
                            .foregroundStyle(DahliaDesign.secondaryTextColor)
                            .frame(minWidth: 16, minHeight: 16)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .focusable()
                    .focused($isRemoveFocused)
                    .opacity(showsRemoveButton ? 1 : 0)
                    .allowsHitTesting(showsRemoveButton)
                    .accessibilityLabel(L10n.removeProjectAssignment)
                }
            }
            .frame(width: 16, height: 16)

            projectSelectionButton
        }
        .foregroundStyle(DahliaDesign.secondaryTextColor)
        .dahliaChipSurface(isHovered: isHovered, tint: currentProjectTint)
        .contentShape(Capsule())
        .fixedSize(horizontal: true, vertical: false)
        .pointerStyle(.link)
        .onHover { hovering in
            isHovered = hovering
        }
        .contextMenu {
            if canEdit, hasProjectAssignment {
                Button(L10n.removeProjectAssignment, role: .destructive, action: clearProject)
            }
        }
        .popover(isPresented: $showProjectPopover, arrowEdge: .bottom) {
            projectPopoverContent
                .disabled(isAssigningProject)
        }
        .help(currentProjectName ?? L10n.noProject)
        .disabled(isAssigningProject)
    }

    @ViewBuilder
    private var projectSelectionButton: some View {
        let button = Button(action: presentProjectPopover) {
            HStack(spacing: 4) {
                if style == .regular {
                    Text(currentProjectName ?? L10n.noProject)
                        .font(.dahliaSecondary.weight(.medium))
                        .lineLimit(1)
                }
                Image(systemName: "chevron.down")
                    .font(.system(size: DahliaTypography.size(offset: -6), weight: .medium))
            }
        }
        .buttonStyle(.plain)
        .disabled(!canEdit)

        if canEdit, hasProjectAssignment {
            button.accessibilityAction(named: Text(L10n.removeProjectAssignment), clearProject)
        } else {
            button
        }
    }

    private func presentProjectPopover() {
        guard canEdit else { return }
        projectInput = ""
        showProjectPopover.toggle()
    }

    private var projectPopoverContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            TextField(L10n.searchOrCreateProject, text: $projectInput)
                .textFieldStyle(.plain)
                .padding(10)
                .focused($isProjectFieldFocused)
                .onSubmit {
                    submitProjectInput()
                }

            Divider()

            if !filteredProjects.isEmpty || shouldShowCreateSuggestion {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        popoverRow(
                            icon: "minus.circle",
                            name: L10n.noProject,
                            isSelected: viewModel.details.currentProjectId == nil,
                            action: clearProject
                        )

                        ForEach(filteredProjects, id: \.id) { project in
                            popoverRow(
                                icon: "folder",
                                name: project.name,
                                isSelected: project.id == viewModel.details.currentProjectId
                            ) {
                                assignMeeting(to: project.id, projectName: project.name)
                            }
                        }

                        if shouldShowCreateSuggestion {
                            popoverRow(icon: "plus", name: trimmedProjectInput) {
                                createAndAssignProject(named: trimmedProjectInput)
                            }
                        }
                    }
                }
                .frame(maxHeight: 260)
            } else {
                VStack {
                    Spacer()
                    Text(emptyProjectMessage)
                        .font(.dahliaBody)
                        .foregroundStyle(DahliaDesign.optionalTextColor)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
                .frame(height: 180)
            }
        }
        .frame(width: 280)
        .onAppear {
            isProjectFieldFocused = true
        }
    }

    private func popoverRow(
        icon: String,
        name: String,
        isSelected: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.dahliaBody)
                    .foregroundStyle(DahliaDesign.secondaryTextColor)

                Text(name)
                    .font(.dahliaBody)
                    .foregroundStyle(DahliaDesign.primaryTextColor)
                    .lineLimit(1)

                Spacer(minLength: 8)

                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.dahliaSecondary.weight(.medium))
                        .foregroundStyle(DahliaDesign.secondaryTextColor)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .padding(.vertical, 8)
            .padding(.horizontal, 10)
        }
        .buttonStyle(.plain)
    }

    private func submitProjectInput() {
        guard canEdit, !trimmedProjectInput.isEmpty else { return }

        if let matchingProject = sidebarViewModel.flatProjects.first(where: {
            $0.name.caseInsensitiveCompare(trimmedProjectInput) == .orderedSame
        }) {
            assignMeeting(to: matchingProject.id, projectName: matchingProject.name)
            return
        }

        createAndAssignProject(named: trimmedProjectInput)
    }

    private func createAndAssignProject(named name: String) {
        guard canEdit, !isAssigningProject else { return }
        let targetID = viewModel.details.currentMeetingId ?? viewModel.details.draftMeeting?.id
        isAssigningProject = true
        Task {
            defer { isAssigningProject = false }
            guard let project = await sidebarViewModel.fetchOrCreateProject(name: name),
                  targetID == (viewModel.details.currentMeetingId ?? viewModel.details.draftMeeting?.id) else { return }
            await assignProject(to: project.record.id, projectName: project.record.path)
        }
    }

    private func clearProject() {
        guard canEdit, !isAssigningProject else { return }
        let existingMeetingId = viewModel.details.currentMeetingId
        let draftID = viewModel.details.draftMeeting?.id
        let removesPersistedProject = viewModel.details.currentProjectId != nil
        isAssigningProject = true
        Task {
            defer { isAssigningProject = false }
            guard viewModel.details.currentMeetingId == existingMeetingId, viewModel.details.draftMeeting?.id == draftID else { return }
            if removesPersistedProject, let existingMeetingId {
                guard await sidebarViewModel.moveMeetings(ids: [existingMeetingId], toProjectId: nil) else { return }
                guard viewModel.details.currentMeetingId == existingMeetingId else { return }
                sidebarViewModel.selectMeeting(existingMeetingId)
            }
            viewModel.details.setExplicitProjectContext(projectURL: nil, projectId: nil, projectName: nil)
            projectInput = ""
            showProjectPopover = false
        }
    }

    private func assignMeeting(to projectId: UUID, projectName: String) {
        guard canEdit, !isAssigningProject else { return }
        let targetID = viewModel.details.currentMeetingId ?? viewModel.details.draftMeeting?.id
        isAssigningProject = true
        Task {
            defer { isAssigningProject = false }
            guard targetID == (viewModel.details.currentMeetingId ?? viewModel.details.draftMeeting?.id) else { return }
            await assignProject(to: projectId, projectName: projectName)
        }
    }

    private func assignProject(to projectId: UUID, projectName: String) async {
        guard canEdit else { return }
        let projectURL = sidebarViewModel.projectURL(for: projectName)
        guard let meetingId = await viewModel.details.materializeDraftMeeting(
            projectURL: projectURL,
            projectId: projectId,
            projectName: projectName
        ) else { return }

        guard viewModel.details.currentMeetingId == meetingId else { return }
        if projectId != viewModel.details.currentProjectId {
            let moved = await sidebarViewModel.moveMeetings(ids: [meetingId], toProjectId: projectId)
            guard moved, viewModel.details.currentMeetingId == meetingId else { return }
        }
        viewModel.details.setExplicitProjectContext(
            projectURL: projectURL,
            projectId: projectId,
            projectName: projectName
        )
        sidebarViewModel.selectMeeting(meetingId)
        projectInput = ""
        showProjectPopover = false

    }
}
