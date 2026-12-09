import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

package extension ChatCoordinator {
    func canRestoreThread(id: String, accountID: String) async -> Bool {
        guard dockedSession.accountID == accountID else { return false }
        do {
            _ = try await service.loadThread(id: id)
            return dockedSession.accountID == accountID
        } catch {
            return false
        }
    }

    func openHistoryThread(
        _ thread: ChatThreadSummary,
        showDockedSidebar: Bool = true,
        reattachDetachedSession: Bool = false,
        onDisplacedSession: (@MainActor (ChatSessionID) -> Void)? = nil
    ) async -> ChatSessionID {
        let accountID = dockedSession.accountID
        // Select synchronously before awaiting I/O so an older open cannot replace a newer selection.
        if let existing = sessions.values.first(where: {
            $0.backendThreadID == thread.id && $0.accountID == accountID
        }) {
            if reattachDetachedSession, detachedSessionIDs.remove(existing.id) != nil {
                reattachedSessionIDs.insert(existing.id)
            }
            if !detachedSessionIDs.contains(existing.id) {
                replaceDockedSession(with: existing, isVisible: showDockedSidebar || isDockedVisible, onDisplacedSession: onDisplacedSession)
            }
            await existing.synchronizeThread()
            await markThreadSeen(in: existing)
            return existing.id
        }

        let session = makeSession(
            backendThreadID: thread.id,
            title: thread.title
        )
        replaceDockedSession(with: session, isVisible: showDockedSidebar || isDockedVisible, onDisplacedSession: onDisplacedSession)
        await restoreSession(session)
        return session.id
    }

    func openHistoryThreadInDetachedWindow(_ thread: ChatThreadSummary) async -> ChatSessionID {
        let id = selectHistoryThreadInDetachedWindow(thread)
        guard let session = sessions[id] else { return id }
        if session.turnControl.needsRestore {
            await restoreSession(session)
        } else {
            await session.synchronizeThread()
            await markThreadSeen(in: session)
        }
        return id
    }

    /// The window adopts the selected session before its ChatView starts loading it.
    func selectHistoryThreadInDetachedWindow(_ thread: ChatThreadSummary) -> ChatSessionID {
        let accountID = dockedSession.accountID
        if let existing = sessions.values.first(where: {
            $0.backendThreadID == thread.id && $0.accountID == accountID
        }) {
            if existing.id == dockedSessionID {
                detachedSessionIDs.insert(existing.id)
                let replacement = makeSession()
                replaceDockedSession(with: replacement, isVisible: false)
            } else {
                detachedSessionIDs.insert(existing.id)
            }
            return existing.id
        }

        let session = makeSession(
            backendThreadID: thread.id,
            title: thread.title
        )
        sessions[session.id] = session
        detachedSessionIDs.insert(session.id)
        return session.id
    }

    func restoreSession(_ session: ChatSessionController) async {
        await session.restore()
        await markThreadSeen(in: session)
    }

    private func markThreadSeen(in session: ChatSessionController) async {
        guard let threadID = session.backendThreadID, let seq = session.timeline.lastLoadedItemSeq, session.isBoundToCurrentAccount,
              !session.turnControl.needsRestore, !session.turnControl.isRestoring, session.errorMessage == nil,
              session.accountID == dockedSession.accountID else { return }
        let accountID = session.accountID
        do {
            try await service.markThreadSeen(id: threadID, through: seq)
            guard dockedSession.accountID == accountID,
                  let index = history.firstIndex(where: { $0.id == threadID }),
                  let latestSeq = history[index].lastItemSeq, latestSeq <= seq else { return }
            history[index].isUnread = false
        } catch {
            if dockedSession.accountID == accountID { historyError = error.localizedDescription }
        }
    }

}
