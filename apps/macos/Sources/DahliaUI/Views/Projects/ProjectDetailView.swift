import DahliaDomain
import DahliaFoundation
import SwiftUI

package struct ProjectDetailView: View {
    @Preference(UIPreferenceKeys.mainContentWidth) private var mainContentWidth = ContentWidth.mainDefault
    package let project: ProjectOverviewItem
    package let projects: [ProjectOverviewItem]
    package let appearance: ProjectAppearance
    package let appearanceForProject: (UUID) -> ProjectAppearance
    package let workspaceID: UUID?
    package let store: WorkspaceReadStore?
    package let workspaceChangeToken: UInt64
    package let displayMode: ProjectDetailDisplayMode
    package let onChangeDisplayMode: (ProjectDetailDisplayMode) -> Void
    package let onBack: () -> Void
    package let canEdit: Bool
    package let onEdit: () -> Void
    package let onOpenMeeting: (UUID) -> Void

    @State private var model = ProjectDetailViewModel()
    @State private var displayedMonth = Date.now

    private var hierarchy: [ProjectOverviewItem] {
        [project] + projects.filter { $0.parentProjectId == project.projectId }
    }

    private var projectIDs: [UUID] { hierarchy.map(\.projectId) }

    package var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            header
            ProjectDetailToolbar(
                displayedMonth: $displayedMonth,
                displayMode: displayMode,
                onChangeDisplayMode: onChangeDisplayMode
            )

            if displayMode == .list {
                ProjectDetailListView(
                    items: model.listItems,
                    isLoading: model.isLoadingList,
                    hasMore: model.hasMoreListItems,
                    isLimited: model.isListLimited,
                    error: model.listError,
                    onOpenMeeting: onOpenMeeting,
                    onLoadMore: { Task { await model.loadMore() } }
                )
            } else {
                ProjectDetailCalendarView(
                    displayedMonth: displayedMonth,
                    items: model.calendarItems,
                    appearanceForProject: appearanceForProject,
                    isLoading: model.isLoadingCalendar,
                    isLimited: model.isCalendarLimited,
                    error: model.calendarError,
                    onOpenMeeting: onOpenMeeting,
                    onRetry: { Task { await loadCalendar() } }
                )
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, DahliaDesign.detailTopPadding)
        .padding(.bottom, 24)
        .frame(maxWidth: mainContentWidth.maxWidth, maxHeight: .infinity, alignment: .topLeading)
        .frame(maxWidth: .infinity, alignment: .top)
        .task(id: ListLoadID(hierarchy: hierarchy, workspaceID: workspaceID, changeToken: workspaceChangeToken)) {
            await model.reload(projectIDs: projectIDs, workspaceID: workspaceID, store: store)
        }
        .task(id: CalendarLoadID(
            hierarchy: hierarchy,
            workspaceID: workspaceID,
            month: displayedMonth,
            changeToken: workspaceChangeToken,
            isVisible: displayMode == .calendar
        )) {
            guard displayMode == .calendar else { return }
            await loadCalendar()
        }
        .onChange(of: project.projectId) {
            displayedMonth = .now
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button(L10n.projects, systemImage: "arrow.backward", action: onBack)
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)

            HStack(spacing: 12) {
                ProjectAppearanceIcon(appearance: appearance)
                    .font(.dahliaTitle2)

                Text(project.projectDisplayName)
                    .font(.dahliaTitle)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .accessibilityAddTraits(.isHeader)

                if canEdit {
                    DahliaWindowHeaderIconButton(
                        label: L10n.editProject,
                        systemImage: "pencil",
                        presentsHelpInContainerOverlay: true,
                        controlSize: 36,
                        symbolFont: .title2,
                        action: onEdit
                    )
                }

                Spacer()
            }
        }
    }

    private func loadCalendar() async {
        await model.loadCalendar(
            containing: displayedMonth,
            projectIDs: projectIDs,
            workspaceID: workspaceID,
            store: store
        )
    }

    package init(
        project: ProjectOverviewItem,
        projects: [ProjectOverviewItem],
        appearance: ProjectAppearance,
        appearanceForProject: @escaping (UUID) -> ProjectAppearance,
        workspaceID: UUID? = nil,
        store: WorkspaceReadStore? = nil,
        workspaceChangeToken: UInt64,
        displayMode: ProjectDetailDisplayMode,
        onChangeDisplayMode: @escaping (ProjectDetailDisplayMode) -> Void,
        onBack: @escaping () -> Void,
        canEdit: Bool,
        onEdit: @escaping () -> Void,
        onOpenMeeting: @escaping (UUID) -> Void
    ) {
        self.project = project
        self.projects = projects
        self.appearance = appearance
        self.appearanceForProject = appearanceForProject
        self.workspaceID = workspaceID
        self.store = store
        self.workspaceChangeToken = workspaceChangeToken
        self.displayMode = displayMode
        self.onChangeDisplayMode = onChangeDisplayMode
        self.onBack = onBack
        self.canEdit = canEdit
        self.onEdit = onEdit
        self.onOpenMeeting = onOpenMeeting
    }
}

private struct ListLoadID: Equatable {
    package let hierarchy: [ProjectOverviewItem]
    package let workspaceID: UUID?
    package let changeToken: UInt64

}

private struct CalendarLoadID: Equatable {
    package let hierarchy: [ProjectOverviewItem]
    package let workspaceID: UUID?
    package let month: Date
    package let changeToken: UInt64
    package let isVisible: Bool

}
