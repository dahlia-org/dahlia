import DahliaDomain
import DahliaFoundation
import Foundation
import Observation
import SwiftUI

package extension MainWindowNavigation {
    var canGoBack: Bool { !backHistory.isEmpty && !isNavigatingHistory }
    var canGoForward: Bool { !forwardHistory.isEmpty && !isNavigatingHistory }

    func recordNavigation(to location: MainWindowLocation) {
        hasInitializedNavigationHistory = true
        cancelHistoryNavigation()
        guard currentLocation != location else {
            if section != location.section { navigationGeneration += 1 }
            section = location.section
            return
        }
        navigationGeneration += 1
        appendToHistory(&backHistory, location: currentLocation)
        currentLocation = location
        forwardHistory = []
        section = location.section
    }

    /// Every session publishes its durable identity, including while another screen is shown.
    func bindChatThread(accountID: String, threadID: String, sessionID: ChatSessionID) {
        let draft = MainWindowLocation.chatDraft(accountID: accountID, sessionID: sessionID)
        let location = MainWindowLocation.chatThread(accountID: accountID, threadID: threadID)
        if currentLocation == draft { currentLocation = location }
        backHistory = backHistory.map { $0 == draft ? location : $0 }
        forwardHistory = forwardHistory.map { $0 == draft ? location : $0 }
        collapseRepeatedHistory()
    }

    /// A newly started conversation gains its durable ID without adding an empty-chat history entry.
    func bindCurrentChatThread(accountID: String, threadID: String, sessionID: ChatSessionID? = nil) {
        guard section == .chat else { return }
        if let sessionID { bindChatThread(accountID: accountID, threadID: threadID, sessionID: sessionID) }
        let location = MainWindowLocation.chatThread(accountID: accountID, threadID: threadID)
        if currentLocation == .chat {
            currentLocation = location
            collapseRepeatedHistory()
        } else if currentLocation != location {
            recordNavigation(to: location)
        }
    }

    func recordMeetingActivationFromChat(_ meetingID: UUID, isShowingChat: Bool) {
        guard isShowingChat else { return }
        recordNavigation(to: .meeting(meetingID))
    }

    func updateDraftNavigation(_ draftMeeting: DraftMeeting, noteText: String) {
        guard case let .meetingDraft(currentDraft, _) = currentLocation,
              currentDraft.id == draftMeeting.id else { return }
        currentLocation = .meetingDraft(draftMeeting, noteText: noteText)
    }

    func replaceDraftNavigation(draftID: UUID, with meetingID: UUID) {
        let replacement = MainWindowLocation.meeting(meetingID)
        currentLocation = currentLocation.replacingDraft(id: draftID, with: replacement)
        backHistory = backHistory.map { $0.replacingDraft(id: draftID, with: replacement) }
        forwardHistory = forwardHistory.map { $0.replacingDraft(id: draftID, with: replacement) }
        collapseRepeatedHistory()
    }

    /// Drops the repeats a rewrite of the history leaves next to each other or next to the current location.
    private func collapseRepeatedHistory() {
        let collapse: ([MainWindowLocation]) -> [MainWindowLocation] = { history in
            history.reduce(into: []) { result, location in
                if result.last != location { result.append(location) }
            }
        }
        backHistory = collapse(backHistory)
        forwardHistory = collapse(forwardHistory)
        if backHistory.last == currentLocation { backHistory.removeLast() }
        if forwardHistory.last == currentLocation { forwardHistory.removeLast() }
    }

    func recordUpcomingScheduleIfVisible(_ isVisible: Bool) {
        guard isVisible, section == .meetings,
              case .meeting = currentLocation else { return }
        recordNavigation(to: .upcomingSchedule)
    }

    func resetNavigationHistory(to location: MainWindowLocation) {
        hasInitializedNavigationHistory = true
        navigationGeneration += 1
        isNavigatingHistory = false
        currentLocation = location
        backHistory = []
        forwardHistory = []
        section = location.section
    }

    func initializeNavigationHistoryIfNeeded(to location: MainWindowLocation) {
        guard !hasInitializedNavigationHistory else { return }
        resetNavigationHistory(to: location)
    }

    /// The conversations shown and in the history stay; the locations of the previous Workspace leave the history.
    func changeWorkspace(to _: UUID?) {
        let location: MainWindowLocation = if section == .chat || section == .inbox, currentLocation.isWorkspaceIndependent {
            currentLocation
        } else if section == .projects {
            .projects
        } else if currentLocation == .unprocessedRecordings {
            .unprocessedRecordings
        } else {
            .upcomingSchedule
        }
        let back = backHistory.filter(\.isWorkspaceIndependent)
        let forward = forwardHistory.filter(\.isWorkspaceIndependent)
        resetNavigationHistory(to: location)
        backHistory = back
        forwardHistory = forward
        collapseRepeatedHistory()
    }

    func goBack(
        validatingWith validate: (MainWindowLocation) async -> Bool,
        restoringWith restore: (MainWindowLocation) -> Void
    ) async {
        guard canGoBack else { return }
        await navigate(.backward, validatingWith: validate, restoringWith: restore)
    }

    func goForward(
        validatingWith validate: (MainWindowLocation) async -> Bool,
        restoringWith restore: (MainWindowLocation) -> Void
    ) async {
        guard canGoForward else { return }
        await navigate(.forward, validatingWith: validate, restoringWith: restore)
    }

    func cancelHistoryNavigation() {
        guard isNavigatingHistory else { return }
        navigationGeneration += 1
        isNavigatingHistory = false
    }

    private func navigate(
        _ direction: HistoryDirection,
        validatingWith validate: (MainWindowLocation) async -> Bool,
        restoringWith restore: (MainWindowLocation) -> Void
    ) async {
        navigationGeneration += 1
        let generation = navigationGeneration
        isNavigatingHistory = true
        defer {
            if generation == navigationGeneration {
                isNavigatingHistory = false
            }
        }

        while let location = nextLocation(for: direction) {
            let canRestore = await validate(location)
            guard generation == navigationGeneration else { return }
            removeNextLocation(for: direction)
            if canRestore {
                switch direction {
                case .backward:
                    appendToHistory(&forwardHistory, location: currentLocation)
                case .forward:
                    appendToHistory(&backHistory, location: currentLocation)
                }
                currentLocation = location
                section = location.section
                restore(location)
                return
            }
        }
    }

    private func nextLocation(for direction: HistoryDirection) -> MainWindowLocation? {
        switch direction {
        case .backward:
            backHistory.last
        case .forward:
            forwardHistory.last
        }
    }

    private func removeNextLocation(for direction: HistoryDirection) {
        switch direction {
        case .backward:
            backHistory.removeLast()
        case .forward:
            forwardHistory.removeLast()
        }
    }

    private func appendToHistory(
        _ history: inout [MainWindowLocation],
        location: MainWindowLocation
    ) {
        if history.last != location {
            history.append(location)
        }
        if history.count > Self.historyLimit {
            history.removeFirst(history.count - Self.historyLimit)
        }
    }

}
