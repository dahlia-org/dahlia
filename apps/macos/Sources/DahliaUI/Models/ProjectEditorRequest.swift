import DahliaFoundation
import Foundation

package enum ProjectEditorRequest: Identifiable {
    case create
    case edit(ProjectOverviewItem)

    package var id: String {
        switch self {
        case .create: "create"
        case let .edit(project): project.projectId.uuidString
        }
    }

    package var project: ProjectOverviewItem? {
        guard case let .edit(project) = self else { return nil }
        return project
    }
}
