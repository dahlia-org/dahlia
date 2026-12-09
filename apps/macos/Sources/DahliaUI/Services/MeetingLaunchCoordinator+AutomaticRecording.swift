import DahliaDomain
import DahliaFoundation
import Foundation

extension MeetingLaunchCoordinator {
    func openMainWindowOnFailure(if shouldOpen: Bool) {
        guard shouldOpen else { return }
        openMainWindow()
    }

    func recordDraftNavigation() {
        guard let draftMeeting = viewModel.details.draftMeeting else { return }
        mainWindowNavigation.recordNavigation(to: .meetingDraft(draftMeeting, noteText: viewModel.notes.text))
    }

    package func joinAndStartRecording(_ meeting: DetectedMeeting, in db: AppDatabaseManager) {
        guard let event = meeting.calendarEvent else {
            handleDetectedMeeting(meeting, in: db, startTranscription: true)
            return
        }
        openMeetingLink(for: event) {
            handleDetectedMeeting(meeting, in: db, startTranscription: true)
        }
    }

    package func handleDetectedMeeting(
        _ meeting: DetectedMeeting,
        in db: AppDatabaseManager,
        startTranscription: Bool
    ) {
        detectedMeetingTask?.cancel()
        detectedMeetingTask = Task {
            guard viewModel.canChangeDisplayedMeeting,
                  isAppReady(),
                  let workspace = sidebarViewModel.currentWorkspace else { return }
            mainWindowNavigation.openMeetings()

            if let event = meeting.calendarEvent {
                let writes = MeetingWriteStore(database: db.dataStore)
                do {
                    let existingMeetingId = try await writes.resolveMeetingIdForCalendarEvent(
                        event,
                        workspaceId: workspace.id
                    )
                    guard !Task.isCancelled, isAppReady(), viewModel.canChangeDisplayedMeeting,
                          sidebarViewModel.currentWorkspace?.id == workspace.id else { return }
                    if let existingMeetingId {
                        sidebarViewModel.selectMeeting(existingMeetingId)
                        if startTranscription {
                            await startTranscriptionForMeeting(
                                existingMeetingId,
                                in: db,
                                workspace: workspace
                            )
                        }
                        return
                    }
                } catch {
                    viewModel.setErrorMessage(error.localizedDescription, meetingId: nil)
                    FeatureErrorReporter.capture(error, context: ["source": "calendarMeetingResolution"])
                    return
                }

                sidebarViewModel.clearMeetingSelection()
                viewModel.details.beginDraftMeeting(
                    from: event,
                    dbQueue: db.dataStore,
                    workspaceURL: workspace.url
                )
                guard let meetingId = await viewModel.details.materializeDraftMeeting(),
                      !Task.isCancelled, sidebarViewModel.currentWorkspace?.id == workspace.id else { return }
                sidebarViewModel.selectMeeting(meetingId)
                if startTranscription {
                    await startTranscriptionForMeeting(
                        meetingId,
                        in: db,
                        workspace: workspace
                    )
                }
                return
            }

            guard let meetingId = await viewModel.details.createEmptyMeeting(
                dbQueue: db.dataStore,
                projectURL: nil,
                workspaceId: workspace.id,
                projectId: nil,
                name: "",
                projectName: nil,
                workspaceURL: workspace.url
            ) else { return }
            guard !Task.isCancelled, sidebarViewModel.currentWorkspace?.id == workspace.id else { return }
            sidebarViewModel.selectMeeting(meetingId)
            if startTranscription {
                await startTranscriptionForMeeting(meetingId, in: db, workspace: workspace)
            }

        }
    }

    private func startTranscriptionForMeeting(
        _ meetingId: UUID,
        in db: AppDatabaseManager,
        workspace: WorkspaceRecord
    ) async {
        let ctx: (projectURL: URL?, projectId: UUID?, projectName: String?)
        do {
            ctx = try await meetingContext(for: meetingId, in: db, workspace: workspace)
        } catch {
            viewModel.setErrorMessage(error.localizedDescription, meetingId: meetingId)
            FeatureErrorReporter.capture(error, context: ["source": "meetingContext"])
            return
        }
        guard !Task.isCancelled, isAppReady(), sidebarViewModel.currentWorkspace?.id == workspace.id,
              let reservation = viewModel.reserveRecordingStart() else { return }
        await viewModel.startListening(
            dbQueue: db.dataStore,
            projectURL: ctx.projectURL,
            workspaceId: workspace.id,
            projectId: ctx.projectId,
            projectName: ctx.projectName,
            workspaceURL: workspace.url,
            appendingTo: meetingId,
            reservation: reservation
        )
        recordingDidStart()
    }

}
