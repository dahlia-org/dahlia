import DahliaDomain
import DahliaFoundation
import SwiftUI

package struct ProjectBreadcrumbMenu: View {
    package let childrenByParent: [UUID?: [ProjectOverviewItem]]
    package let parentID: UUID?
    package var ancestorIDs: Set<UUID> = []
    package let workspaceID: UUID
    package let meetings: WorkspaceReadStore?
    package let appearanceForProject: (UUID) -> ProjectAppearance
    package let onOpenProject: (UUID) -> Void
    package let onOpenMeeting: (UUID) -> Void

    package var body: some View {
        ForEach(childrenByParent[parentID, default: []].filter {
            !ancestorIDs.contains($0.projectId)
        }.sorted { $0.projectName.localizedStandardCompare($1.projectName) == .orderedAscending }) { project in
            BreadcrumbSwitcher(
                title: project.projectDisplayName.nilIfBlank ?? project.projectName,
                systemImage: appearanceForProject(project.projectId).icon.systemImageName,
                arrowEdge: .trailing,
                action: { onOpenProject(project.projectId) }
            ) {
                Self(
                    childrenByParent: childrenByParent,
                    parentID: project.projectId,
                    ancestorIDs: ancestorIDs.union([project.projectId]),
                    workspaceID: workspaceID,
                    meetings: meetings,
                    appearanceForProject: appearanceForProject,
                    onOpenProject: onOpenProject,
                    onOpenMeeting: onOpenMeeting
                )
                MeetingBreadcrumbList(
                    workspaceID: workspaceID,
                    projectID: project.projectId,
                    meetings: meetings,
                    onOpenMeeting: onOpenMeeting
                )
            }
        }
    }

}
