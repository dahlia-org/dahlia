import Foundation

package enum ProjectMeetingDisposition: Equatable, Sendable {
    case move(to: UUID)
    case deleteMeetings
}
