import DahliaDomain
import DahliaFoundation
import SwiftUI

package struct MainNavigationBreadcrumbs: View {
    package let workspace: WorkspaceRecord
    package let workspaces: [WorkspaceRecord]
    package let projects: [UUID: ProjectOverviewItem]
    package let projectID: UUID?
    package let meetingTitle: String?
    package let meetings: WorkspaceReadStore?
    package let onOpenMeeting: (UUID) -> Void
    package let appearanceForProject: (UUID) -> ProjectAppearance
    package let onSelectWorkspace: (WorkspaceRecord) -> Void
    package let onShowProjects: () -> Void
    package let onOpenProject: (UUID) -> Void

    @State private var hoverSession = BreadcrumbHoverSession()

    package var body: some View {
        let childrenByParent = Dictionary(grouping: projects.values, by: \.parentProjectId)
        HStack(spacing: 4) {
            BreadcrumbSwitcher(
                title: workspace.name,
                systemImage: (workspace.appearance ?? .workspaceDefault).icon.systemImageName,
                hasExportFolder: workspace.path != nil,
                sectionTitle: L10n.workspace,
                action: onShowProjects
            ) {
                ForEach(workspaces) { item in
                    BreadcrumbNavigationButton(
                        title: item.name,
                        systemImage: (item.appearance ?? .workspaceDefault).icon.systemImageName,
                        hasExportFolder: item.path != nil
                    ) {
                        onSelectWorkspace(item)
                    }
                }
            }

            ForEach(Self.projectPath(projectID: projectID, projects: projects)) { project in
                Text("/").accessibilityHidden(true)
                BreadcrumbSwitcher(
                    title: project.projectDisplayName.nilIfBlank ?? project.projectName,
                    systemImage: appearanceForProject(project.projectId).icon.systemImageName,
                    sectionTitle: L10n.projects,
                    action: { onOpenProject(project.projectId) }
                ) {
                    ProjectBreadcrumbMenu(
                        childrenByParent: childrenByParent,
                        parentID: project.parentProjectId,
                        workspaceID: workspace.id,
                        meetings: meetings,
                        appearanceForProject: appearanceForProject,
                        onOpenProject: onOpenProject,
                        onOpenMeeting: onOpenMeeting
                    )
                }
            }

            if let meetingTitle {
                let title = meetingTitle.nilIfBlank ?? L10n.newMeeting
                Text("/").accessibilityHidden(true)
                BreadcrumbSwitcher(title: title, systemImage: "doc.text", sectionTitle: L10n.meetings, action: {}) {
                    MeetingBreadcrumbList(
                        workspaceID: workspace.id,
                        projectID: projectID,
                        meetings: meetings,
                        onOpenMeeting: onOpenMeeting
                    )
                    .id(projectID)
                }
                .layoutPriority(-1)
            }
        }
        .environment(hoverSession)
        .font(.dahliaBody)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    package static func projectPath(projectID: UUID?, projects: [UUID: ProjectOverviewItem]) -> [ProjectOverviewItem] {
        var path: [ProjectOverviewItem] = []
        var currentID = projectID
        var visited: Set<UUID> = []
        while let id = currentID, visited.insert(id).inserted, let project = projects[id] {
            path.append(project)
            currentID = project.parentProjectId
        }
        return path.reversed()
    }

}
