import DahliaFoundation
import Foundation
@testable import Dahlia
@testable import DahliaDomain
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    struct MeetingSidebarItemTests {
        @Test
        func displayTitleTrimsMeetingNamesAndFallsBackForBlankOnes() {
            #expect(item(meetingName: "  Weekly sync  ").displayTitle == "Weekly sync")
            #expect(item(meetingName: " \n ").displayTitle == L10n.newMeeting)
        }

        private func item(meetingName: String) -> MeetingSidebarItem {
            MeetingSidebarItem(
                meetingId: UUID.v7(),
                workspaceId: UUID.v7(),
                projectId: nil,
                projectName: nil,
                meetingName: meetingName,
                status: .ready,
                duration: nil,
                createdAt: .now,
                calendarEventTitle: nil
            )
        }
    }
#endif
