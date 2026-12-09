import DahliaAI
import DahliaDomain
import DahliaFoundation
import DahliaRecordingWorkflow
import Foundation
import Observation

package extension MeetingDetailStore {
    @discardableResult
    func createEmptyMeeting(
        dbQueue: any WriteDatabase,
        projectURL: URL?,
        workspaceId: UUID,
        projectId: UUID?,
        name: String = "",
        projectName: String? = nil,
        workspaceURL: URL?
    ) async -> UUID? {
        guard !isRecordingStartPending, !isFinalizingRecording else { return nil }
        let generation = meetingLoadGeneration

        let meetingId = UUID.v7()
        let now = Date()
        let record = MeetingRecord(
            id: meetingId,
            workspaceId: workspaceId,
            projectId: projectId,
            name: name,
            createdAt: now,
            updatedAt: now
        )
        let result = await meetingEdits.submit(.init(
            id: meetingId, database: dbQueue,
            draft: .init(meeting: record), note: nil, completion: { _ in }
        )).value
        guard result != nil else {
            setErrorMessage(meetingEdits.failure, meetingId: nil)
            return nil
        }
        guard generation == meetingLoadGeneration, canChangeDisplayedMeeting else { return nil }

        resetMeetingState()
        setMeetingContext(
            id: meetingId,
            dbQueue: dbQueue,
            projectURL: projectURL,
            projectId: projectId,
            projectName: projectName,
            workspaceURL: workspaceURL
        )
        return meetingId
    }

    func beginDraftMeeting(
        from event: CalendarEvent? = nil,
        dbQueue: any WriteDatabase,
        projectURL: URL? = nil,
        projectId: UUID? = nil,
        projectName: String? = nil,
        workspaceURL: URL?
    ) {
        guard !isRecordingStartPending, !isFinalizingRecording else { return }

        clearCurrentMeeting()
        let draftId = UUID.v7()
        currentMeetingId = nil
        currentProjectURL = projectURL
        currentProjectId = projectId
        currentProjectName = projectName
        currentWorkspaceURL = workspaceURL
        currentDbQueue = dbQueue
        draftMeeting = DraftMeeting(
            id: draftId,
            title: event?.title ?? "",
            linkedCalendarEvent: event,
            projectURL: projectURL,
            projectId: projectId,
            projectName: projectName
        )
        notes.beginAutoSave()
    }

    func restoreDraftMeeting(
        _ draftMeeting: DraftMeeting,
        noteText: String,
        dbQueue: any WriteDatabase,
        workspaceURL: URL?
    ) {
        guard canChangeDisplayedMeeting else { return }
        beginDraftMeeting(
            from: draftMeeting.linkedCalendarEvent,
            dbQueue: dbQueue,
            projectURL: draftMeeting.projectURL,
            projectId: draftMeeting.projectId,
            projectName: draftMeeting.projectName,
            workspaceURL: workspaceURL
        )
        guard self.draftMeeting != nil else { return }
        self.draftMeeting = draftMeeting
        notes.text = noteText
        notes.beginAutoSave()
    }

    func updateDraftMeetingTitle(_ title: String) {
        guard draftMeeting != nil else { return }
        draftMeeting?.title = title
    }

    func materializeDraftMeeting(
        projectURL: URL? = nil,
        projectId: UUID? = nil,
        projectName: String? = nil
    ) async -> UUID? {
        guard !isRecordingStartPending else { return nil }
        if let currentMeetingId { return currentMeetingId }
        guard let edit = makeMeetingEdit(
            text: notes.text, projectURL: projectURL, projectId: projectId, projectName: projectName
        ) else { return nil }
        let result = await meetingEdits.submit(edit).value
        guard result != nil else {
            setErrorMessage(meetingEdits.failure, meetingId: edit.id)
            return nil
        }
        // A caller waiting on a draft must never navigate back after the user leaves it.
        return currentMeetingId == edit.id ? edit.id : nil
    }

    func makeMeetingEdit(
        text: String, projectURL: URL? = nil, projectId: UUID? = nil, projectName: String? = nil
    ) -> MeetingEditQueue.Edit? {
        guard let dbQueue = currentDbQueue,
              let id = currentMeetingId ?? draftMeeting?.id else { return nil }
        let draft = draftMeeting
        let workspaceURL = currentWorkspaceURL
        let requestedURL = projectURL ?? draft?.projectURL ?? currentProjectURL
        let requestedName = projectName ?? draft?.projectName ?? currentProjectName
        let now = Date.now
        let creation: MeetingWriteStore.Draft?
        if let draft {
            guard let workspace = settings.currentWorkspace else { return nil }
            creation = .init(
                meeting: MeetingRecord(
                    id: id, workspaceId: workspace.id,
                    projectId: projectId ?? draft.projectId ?? currentProjectId,
                    name: draft.title.trimmingCharacters(in: .whitespacesAndNewlines),
                    status: .transcriptNotFound, createdAt: now, updatedAt: now,
                    calendarEventIcalUid: draft.linkedCalendarEvent?.key?.icalUid,
                    calendarEventRecurrenceId: draft.linkedCalendarEvent?.key?.recurrenceId
                ),
                calendarEvent: draft.linkedCalendarEvent,
                inheritsCalendarProject: draft.allowsCalendarSeriesProjectInheritance
            )
        } else { creation = nil }
        let note = notes.note(
            meetingID: id, text: text, hasAcceptedNote: meetingEdits.acceptedNote(for: id) != nil, now: now
        )
        return .init(id: id, database: dbQueue, draft: creation, note: note, completion: { [weak self] result in
            guard let self else { return }
            if draft != nil, result.created {
                pendingDraftMaterializations.append(.init(draftID: id, meetingID: id))
            }
            guard currentMeetingId == id || draftMeeting?.id == id else { return }
            let adoptsDraft = draftMeeting?.id == id
            if adoptsDraft {
                setMeetingContext(
                    id: id, dbQueue: dbQueue,
                    projectURL: result.projectPath.flatMap { workspaceURL?.appending(path: $0, directoryHint: .isDirectory) } ?? requestedURL,
                    projectId: result.meeting.projectId,
                    projectName: result.projectPath ?? requestedName,
                    workspaceURL: workspaceURL
                )
            }
            if let note {
                notes.didSave(note)
            }
            if adoptsDraft { saveNoteImmediately() }
        }, onFailure: { [weak self] message in
            self?.setErrorMessage(message, meetingId: id)
        })
    }

    func finishMeetingEdits() async -> String? {
        saveNoteImmediately()
        return await meetingEdits.drain()
    }

}
