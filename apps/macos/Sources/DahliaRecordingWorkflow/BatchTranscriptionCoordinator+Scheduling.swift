import DahliaCapture
import DahliaFoundation
import Foundation

extension BatchTranscriptionCoordinator: BatchTranscriptionScheduling {
    package func notify(meetingId: UUID, state: BatchTranscriptionState) async {
        await onStateChange(BatchTranscriptionUpdate(meetingId: meetingId, state: state))
    }

}
