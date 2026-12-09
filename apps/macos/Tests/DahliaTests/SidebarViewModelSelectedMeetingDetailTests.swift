import DahliaFoundation
import Foundation
import GRDB
@testable import Dahlia
@testable import DahliaDomain
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    @MainActor
    struct SidebarViewModelSelectedMeetingDetailTests {
        @Test
        func selectionLoadingResumesAfterRecordingLifecycleTransition() {
            #expect(!ContentView.canLoadMeetingSelection(
                isRecordingStartPending: true,
                isFinalizingRecording: false
            ))
            #expect(!ContentView.canLoadMeetingSelection(
                isRecordingStartPending: false,
                isFinalizingRecording: true
            ))
            #expect(ContentView.canLoadMeetingSelection(
                isRecordingStartPending: false,
                isFinalizingRecording: false
            ))
        }

        @Test
        func draftMaterializationOnlyChangesNavigationForTheVisibleDraft() {
            let meetingID = UUID.v7()
            let otherMeetingID = UUID.v7()
            let draft = DraftMeeting(id: .v7(), title: "Draft")

            #expect(ContentView.shouldSelectCurrentMeeting(
                meetingID,
                at: .meetingDraft(draft, noteText: "")
            ))
            #expect(ContentView.shouldSelectCurrentMeeting(meetingID, at: .meeting(meetingID)))
            #expect(!ContentView.shouldSelectCurrentMeeting(meetingID, at: .meeting(otherMeetingID)))
            #expect(!ContentView.shouldSelectCurrentMeeting(meetingID, at: .projects))
            #expect(!ContentView.shouldSelectCurrentMeeting(meetingID, at: .upcomingSchedule))
            #expect(!ContentView.shouldSelectCurrentMeeting(meetingID, at: .unprocessedRecordings))
        }

        @Test
        func transientDraftRecordingSelectionIsNotRecorded() {
            #expect(!ContentView.shouldRecordMeetingNavigation(
                isRecordingStartPending: true,
                hasDraftMeeting: true
            ))
            #expect(ContentView.shouldRecordMeetingNavigation(
                isRecordingStartPending: true,
                hasDraftMeeting: false
            ))
            #expect(ContentView.shouldRecordMeetingNavigation(
                isRecordingStartPending: false,
                hasDraftMeeting: true
            ))
        }

        @Test(.timeLimit(.minutes(1)))
        func rapidSelectionChangePublishesOnlyLatestMeetingDetail() async throws {
            let fixture = try SidebarViewModelMeetingListFixture()
            defer { fixture.stop() }
            let firstID = UUID.v7()
            let secondID = UUID.v7()
            try await fixture.manager.dbQueue.write { db in
                try insertMeeting(id: firstID, workspaceId: fixture.workspace.id, name: "First", in: db)
                try insertMeeting(id: secondID, workspaceId: fixture.workspace.id, name: "Second", in: db)
            }
            let viewModel = fixture.makeViewModel()
            defer { viewModel.setAppDatabase(nil) }

            viewModel.selectMeeting(firstID)
            viewModel.selectMeeting(secondID)

            #expect(ContentView.isMeetingSelectionPending(
                selectedMeetingID: secondID,
                currentMeetingID: firstID
            ))
            #expect(await waitUntil { viewModel.selectedMeetingDetail?.meetingId == secondID })
            #expect(viewModel.selectedMeetingIds == Set([secondID]))
            #expect(!ContentView.isMeetingSelectionPending(
                selectedMeetingID: secondID,
                currentMeetingID: secondID
            ))
        }

        @Test(.timeLimit(.minutes(1)))
        func databaseChangeRejectsStaleSelectedMeetingDetail() async throws {
            let fixture = try SidebarViewModelMeetingListFixture()
            defer { fixture.stop() }
            let meetingID = UUID.v7()
            try await fixture.manager.dbQueue.write { db in
                try insertMeeting(id: meetingID, workspaceId: fixture.workspace.id, name: "Stale", in: db)
            }
            let viewModel = fixture.makeViewModel()

            viewModel.selectMeeting(meetingID)
            viewModel.setAppDatabase(nil)
            await Task.yield()

            #expect(viewModel.selectedMeetingDetail == nil)
            #expect(viewModel.selectedMeetingIds.isEmpty)
        }

        @Test(.timeLimit(.minutes(1)))
        func selectedMeetingDetailFailureCanBeRetried() async throws {
            let fixture = try SidebarViewModelMeetingListFixture()
            defer { fixture.stop() }
            let meetingID = UUID.v7()
            try await fixture.manager.dbQueue.write { db in
                try insertMeeting(id: meetingID, workspaceId: fixture.workspace.id, name: "Retry", in: db)
            }
            let viewModel = fixture.makeViewModel()
            defer { viewModel.setAppDatabase(nil) }
            try await fixture.manager.dbQueue.write { db in
                try db.execute(sql: "ALTER TABLE meeting_tags RENAME TO unavailable_meeting_tags")
            }

            viewModel.selectMeeting(meetingID)
            #expect(await waitUntil { viewModel.selectedMeetingDetailLoadError != nil })
            #expect(viewModel.selectedMeetingDetail == nil)

            try await fixture.manager.dbQueue.write { db in
                try db.execute(sql: "ALTER TABLE unavailable_meeting_tags RENAME TO meeting_tags")
            }
            viewModel.startSelectedMeetingObservationIfNeeded()

            #expect(await waitUntil { viewModel.selectedMeetingDetail?.meetingId == meetingID })
            #expect(viewModel.selectedMeetingDetailLoadError == nil)
        }

        @Test(.timeLimit(.minutes(1)))
        func meetingExistenceIsScopedToCurrentWorkspace() async throws {
            let fixture = try SidebarViewModelMeetingListFixture()
            defer { fixture.stop() }
            let meetingID = UUID.v7()
            try await fixture.manager.dbQueue.write { db in
                try insertMeeting(id: meetingID, workspaceId: fixture.workspace.id, name: "Current workspace", in: db)
            }
            let viewModel = fixture.makeViewModel()
            defer { viewModel.setAppDatabase(nil) }

            #expect(await viewModel.containsMeeting(id: meetingID))
            let missingMeetingExists = await viewModel.containsMeeting(id: UUID.v7())
            #expect(!missingMeetingExists)
        }

        private func waitUntil(
            timeout: Duration = testPollTimeout,
            _ predicate: @MainActor () -> Bool
        ) async -> Bool {
            await pollUntil(timeout: timeout) { predicate() }
        }
    }
#endif
