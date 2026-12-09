import Foundation

/// Centralizes recording command state shared by the main-window controls.
package struct RecordingCommandState: Equatable {
    package enum Action: Equatable {
        case start
        case stop
    }

    package let action: Action
    package let isEnabled: Bool

    package init(isListening: Bool, canStartNewMeeting: Bool) {
        action = isListening ? .stop : .start
        isEnabled = isListening || canStartNewMeeting
    }

    package static func showsDetailCommand(
        isShowingSettings: Bool,
        isListening: Bool,
        recordingMeetingID: UUID?,
        currentMeetingID: UUID?
    ) -> Bool {
        !isShowingSettings && (!isListening || recordingMeetingID == currentMeetingID)
    }
}
