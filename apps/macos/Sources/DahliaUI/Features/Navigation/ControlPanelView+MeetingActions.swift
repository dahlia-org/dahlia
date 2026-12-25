import DahliaDomain
import DahliaFoundation
import SwiftUI

extension ControlPanelView {
    var displayedMeetingTitle: String? {
        if let currentMeetingItem {
            return currentMeetingItem.meetingName
        }
        if viewModel.details.currentMeetingId != nil {
            return ""
        }
        if viewModel.details.hasDraftMeeting {
            return viewModel.details.draftMeeting?.title ?? ""
        }
        return nil
    }

    var displayedMeetingIdentity: String? {
        if let currentMeetingItem {
            return currentMeetingItem.meetingId.uuidString
        }
        if let currentMeetingId = viewModel.details.currentMeetingId {
            return currentMeetingId.uuidString
        }
        if viewModel.details.hasDraftMeeting {
            return "draft"
        }
        return nil
    }

    var tabContentBackgroundColor: AnyShapeStyle {
        selectedTab == .notes ? AnyShapeStyle(Color(nsColor: .textBackgroundColor)) : AnyShapeStyle(.dahliaWindowBackground)
    }

    var meetingMetadataText: String {
        let activeRecordingStartedAt = viewModel.isListening
            && viewModel.recordingMeetingId == viewModel.details.currentMeetingId
            ? viewModel.details.store.recordingStartTime
            : nil
        let recordingStartedAt = currentMeetingItem?.recordingStartedAt
            ?? activeRecordingStartedAt
            ?? viewModel.details.draftMeeting?.linkedCalendarEvent?.startDate
            ?? viewModel.details.store.recordingStartTime
            ?? currentMeetingItem?.createdAt
            ?? Date.now
        var parts = [recordingStartedAt.formatted(date: .abbreviated, time: .shortened)]

        if let duration = currentMeetingItem?.duration {
            parts.append(formatDuration(duration))
        } else if viewModel.isListening {
            parts.append(L10n.recordingNow)
        }

        return parts.joined(separator: " · ")
    }

    private func formatDuration(_ duration: TimeInterval) -> String {
        let totalSeconds = max(0, Int(duration.rounded()))
        let minutes = totalSeconds / 60
        let seconds = totalSeconds % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }

    func beginMeetingRename() {
        guard sidebarViewModel.canEditCurrentWorkspace else { return }
        editingMeetingName = displayedMeetingTitle ?? ""
        isEditingMeetingName = true
        didTapInsideMeetingNameEditor = false
    }

    func cancelMeetingRename() {
        editingMeetingName = displayedMeetingTitle ?? ""
        isEditingMeetingName = false
        isMeetingNameFieldFocused = false
        didTapInsideMeetingNameEditor = false
    }

    func commitMeetingRename() {
        Task {
            guard isEditingMeetingName else { return }
            let trimmed = editingMeetingName.trimmingCharacters(in: .whitespacesAndNewlines)
            if let currentMeetingItem {
                sidebarViewModel.renameMeeting(id: currentMeetingItem.meetingId, newName: trimmed)
            } else if viewModel.details.hasDraftMeeting {
                viewModel.details.updateDraftMeetingTitle(trimmed)
                if let meetingId = await viewModel.details.materializeDraftMeeting() {
                    sidebarViewModel.selectMeeting(meetingId)
                }
            }
            isEditingMeetingName = false
            isMeetingNameFieldFocused = false
            didTapInsideMeetingNameEditor = false

        }
    }

    func requestCurrentMeetingDeletion() {
        guard sidebarViewModel.canEditCurrentWorkspace else { return }
        guard let meetingId = viewModel.details.currentMeetingId else { return }
        pendingMeetingDeletion = MeetingDeletionRequest(
            meetingIds: [meetingId],
            meetingName: displayedMeetingTitle?.nilIfBlank
        )
    }

    func markMeetingNameEditorTap() {
        didTapInsideMeetingNameEditor = true
    }

    func dismissFocusedInputs() {
        if didTapInsideMeetingNameEditor {
            didTapInsideMeetingNameEditor = false
        } else if isEditingMeetingName {
            isMeetingNameFieldFocused = false
        }

        if didTapInsideNotesField {
            didTapInsideNotesField = false
        } else if isNotesFieldFocused {
            isNotesFieldFocused = false
        }
    }

    func updateSummaryTabSelection() {
        if viewModel.summaries.requestShowSummaryTab {
            selectedTab = .summary
            viewModel.summaries.requestShowSummaryTab = false
        }
    }

}
