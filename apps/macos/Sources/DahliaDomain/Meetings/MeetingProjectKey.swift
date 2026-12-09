import Foundation

package enum MeetingProjectKey: Hashable, Sendable {
    case project(UUID)
    case unassigned

    package var projectId: UUID? {
        switch self {
        case let .project(id): id
        case .unassigned: nil
        }
    }
}
