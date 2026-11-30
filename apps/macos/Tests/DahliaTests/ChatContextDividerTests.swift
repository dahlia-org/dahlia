import Foundation
@testable import Dahlia

#if canImport(Testing)
    import Testing

    @MainActor
    struct ChatContextDividerTests {
        @Test
        func labelsDescribeMeetingDraftAndClearedContext() {
            let meeting = ChatContext.meeting(
                id: UUID.v7(),
                name: "Planning",
                calendarEvent: nil
            )
            let blankDraft = ChatContext.meetingDraft(
                id: UUID.v7(),
                name: "",
                calendarEvent: nil
            )
            let meetingDivider = ChatContextDivider(context: meeting)
            let draftDivider = ChatContextDivider(context: blankDraft)
            let clearedDivider = ChatContextDivider(context: nil)

            #expect(meetingDivider.title == "Planning")
            #expect(draftDivider.title == L10n.chatMeetingDraft(L10n.newMeeting))
            #expect(clearedDivider.title == L10n.noMeetingSelected)
            #expect(meetingDivider.systemImage == "doc.text")
            #expect(draftDivider.systemImage == "doc.text")
            #expect(clearedDivider.systemImage == "rectangle.3.group")
            #expect(meetingDivider.accessibilityLabel == L10n.chatContextChanged("Planning"))
            #expect(clearedDivider.accessibilityLabel == L10n.chatContextChanged(L10n.noMeetingSelected))
        }

        @Test
        func projectDividerUsesProjectName() {
            let context = ChatContext.project(id: .v7(), name: "Customer/Project", description: "Facts")
            let divider = ChatContextDivider(context: context)

            #expect(divider.title == "Customer/Project")
            #expect(divider.systemImage == "rectangle.3.group")
            #expect(divider.accessibilityLabel == L10n.chatContextChanged("Customer/Project"))
        }
    }
#endif
