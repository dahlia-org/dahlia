import Foundation

package struct BatchTranscriptionUpdate: Sendable {
    package let meetingId: UUID
    package let state: BatchTranscriptionState

    package init(meetingId: UUID, state: BatchTranscriptionState) {
        self.meetingId = meetingId
        self.state = state
    }
}
