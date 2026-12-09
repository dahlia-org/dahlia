import DahliaFoundation
@testable import DahliaUI
#if canImport(Testing)
    import DahliaStorage
    import Foundation
    import Testing
    @testable import Dahlia

    @MainActor
    struct MeetingNotesStoreTests {
        @Test
        func navigationAcceptsLatestTextBeforeReset() {
            var accepted: [String] = []
            let notes = MeetingNotesStore { accepted.append($0) }
            notes.beginAutoSave()
            notes.text = "first"
            notes.text = "latest"
            notes.flush(accepted: nil)
            notes.reset()
            #expect(accepted == ["latest"])
            #expect(notes.text.isEmpty)
        }

        @Test
        func clearingAnExistingNotePreservesItsCreationTime() throws {
            let id = UUID.v7()
            let original = MeetingNoteRecord(meetingId: id, text: "saved", createdAt: .distantPast, updatedAt: .distantPast)
            let notes = MeetingNotesStore { _ in }
            notes.load(visible: original, saved: original)
            notes.text = ""
            let edit = try #require(notes.note(meetingID: id, text: notes.text, hasAcceptedNote: false, now: .now))
            #expect(edit.text.isEmpty)
            #expect(edit.createdAt == original.createdAt)
            #expect(edit.meetingId == id)
            notes.reset()
            #expect(notes.note(meetingID: UUID.v7(), text: "", hasAcceptedNote: false, now: .now) == nil)
        }

        @Test
        func acceptedEditSuppressesDuplicateFlushWhileNewTextStillSaves() {
            var accepted: [String] = []
            let id = UUID.v7()
            let pending = MeetingNoteRecord(meetingId: id, text: "pending", createdAt: .now, updatedAt: .now)
            let notes = MeetingNotesStore { accepted.append($0) }
            notes.load(visible: pending, saved: nil)
            notes.flush(accepted: pending)
            #expect(accepted.isEmpty)
            notes.text = "newer"
            notes.flush(accepted: pending)
            #expect(accepted == ["newer"])
            notes.didSave(pending)
            notes.flush(accepted: nil)
            #expect(accepted == ["newer", "newer"])
        }
    }
#endif
