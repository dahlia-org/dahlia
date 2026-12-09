import DahliaDomain
import DahliaFoundation
import SwiftUI

package struct ProjectCatalogView: View {
    @Preference(UIPreferenceKeys.mainContentWidth) private var mainContentWidth = ContentWidth.mainDefault
    package enum SortField {
        case name
        case updated
    }

    package let projects: [ProjectOverviewItem]
    package let pinnedProjectIDs: Set<UUID>
    package let canEdit: Bool
    package let canCreateMeeting: Bool
    package let appearanceForProject: (UUID) -> ProjectAppearance
    package let onOpenProject: (ProjectOverviewItem) -> Void
    package let onEditProject: (ProjectOverviewItem) -> Void
    package let onDeleteProject: (ProjectOverviewItem) -> Void
    package let onTogglePin: (ProjectOverviewItem) -> Void
    package let onCreateMeeting: (ProjectOverviewItem) -> Void
    package let onCreateProject: () -> Void

    @State private var searchText = ""
    @State private var sortField = SortField.updated
    @State private var sortAscending = false

    package var body: some View {
        let visibleProjects = Self.projects(
            projects,
            matching: searchText,
            sortedBy: sortField,
            ascending: sortAscending
        )

        VStack(alignment: .leading, spacing: 24) {
            Text(L10n.projects)
                .font(.dahliaTitle)
                .accessibilityAddTraits(.isHeader)

            TextField(L10n.searchProjects, text: $searchText)
                .textFieldStyle(.roundedBorder)

            if projects.isEmpty {
                ContentUnavailableView {
                    Label(L10n.noProjectsYet, systemImage: "folder.badge.plus")
                } description: {
                    Text(L10n.createFirstProjectDescription)
                } actions: {
                    Button(L10n.newProject, systemImage: "plus", action: onCreateProject)
                        .disabled(!canEdit)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if visibleProjects.isEmpty {
                ContentUnavailableView {
                    Label(L10n.noProjectsMatchFilter, systemImage: "magnifyingglass")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 0) {
                    ProjectCatalogHeader(
                        sortField: sortField,
                        sortAscending: sortAscending,
                        onSort: updateSort
                    )
                    Divider()

                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(visibleProjects) { project in
                                ProjectCatalogRow(
                                    project: project,
                                    appearance: appearanceForProject(project.projectId),
                                    isPinned: pinnedProjectIDs.contains(project.projectId),
                                    canEdit: canEdit,
                                    canCreateMeeting: canCreateMeeting,
                                    onOpen: { onOpenProject(project) },
                                    onEdit: { onEditProject(project) },
                                    onDelete: { onDeleteProject(project) },
                                    onTogglePin: { onTogglePin(project) },
                                    onCreateMeeting: { onCreateMeeting(project) }
                                )
                                Divider()
                            }
                        }
                    }
                }
            }
        }
        .padding(.top, DahliaDesign.detailTopPadding)
        .padding(.horizontal, 28)
        .padding(.bottom, 24)
        .frame(maxWidth: mainContentWidth.maxWidth, maxHeight: .infinity, alignment: .topLeading)
        .frame(maxWidth: .infinity, alignment: .top)
    }

    package static func projects(
        _ projects: [ProjectOverviewItem],
        matching query: String,
        sortedBy sortField: SortField = .updated,
        ascending: Bool = false
    ) -> [ProjectOverviewItem] {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return projects
            .filter { trimmedQuery.isEmpty || $0.projectName.localizedStandardContains(trimmedQuery) }
            .sorted {
                switch sortField {
                case .name:
                    let comparison = $0.projectName.localizedStandardCompare($1.projectName)
                    return ascending ? comparison == .orderedAscending : comparison == .orderedDescending
                case .updated:
                    let firstDate = $0.latestMeetingDate ?? $0.createdAt
                    let secondDate = $1.latestMeetingDate ?? $1.createdAt
                    return firstDate == secondDate
                        ? $0.projectName.localizedStandardCompare($1.projectName) == .orderedAscending
                        : ascending ? firstDate < secondDate : firstDate > secondDate
                }
            }
    }

    private func updateSort(_ field: SortField) {
        if sortField == field {
            sortAscending.toggle()
        } else {
            sortField = field
            sortAscending = field == .name
        }
    }

}
