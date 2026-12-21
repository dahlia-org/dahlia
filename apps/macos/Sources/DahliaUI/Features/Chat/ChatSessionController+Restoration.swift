import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

package extension ChatSessionController {
    func slashCommands() async throws -> [ChatSlashCommand] {
        guard isBoundToCurrentAccount, !turnControl.isReleased else { return [] }
        let commands = try await service.commands(threadID: backendThreadID)
        try Task.checkCancellation()
        guard !turnControl.isReleased else { throw CancellationError() }
        // Dahlia's `/clear` replaces any Pi command of that name, which would act on a session the thread still treats as live.
        guard canStartFreshSession else { return commands }
        return [Self.clearCommand] + commands.filter { $0.name != Self.clearCommand.name }
    }

    static var clearCommand: ChatSlashCommand {
        ChatSlashCommand(name: "clear", description: L10n.chatClearCommandDescription, source: "dahlia")
    }

    /// Arms `/clear` and removes the command from the draft; references and images stay for the next message.
    func armFreshSession() {
        guard canStartFreshSession else { return }
        composer.startsFreshSession = true
        composer.draft = ""
    }

    /// A conversation with nothing earlier has no context to clear.
    var canStartFreshSession: Bool {
        backendThreadID != nil && !isReadOnly && (!timeline.messages.isEmpty || timeline.earlierMessagesCursor != nil)
    }

    func prepare(forceRefresh: Bool = false) async {
        composer.modelPreparationErrorMessage = nil
        if forceRefresh { errorMessage = nil }
        // A chat that was hidden when the models changed (it missed `modelsDidChange`) lists the new ones when it shows.
        let modelsGeneration = service.modelChanges.current
        guard composer.models.isEmpty
            || forceRefresh
            || composer.preparedModelsGeneration != modelsGeneration
        else { return }
        composer.isLoading = true
        defer {
            composer.isLoading = false
            unsubscribeIfPossible()
        }
        do {
            let loadedModels = try await service.models(forceRefresh: forceRefresh)
            composer.models = loadedModels
            composer.modelPreparationErrorMessage = nil
            composer.preparedModelsGeneration = modelsGeneration
            resolveSelections()
        } catch is CancellationError {
            return
        } catch {
            composer.modelPreparationErrorMessage = error.localizedDescription
        }
    }

    func restore() async {
        guard !turnControl.isReleased else { return }
        if let restoreTask = turnControl.restoreTask {
            await restoreTask.value
            return
        }
        guard let backendThreadID, timeline.messages.isEmpty, !hasPendingGenerationWork else {
            await prepare()
            return
        }
        // A conversation can move between windows while loading. Its session owns the load,
        // so cancelling a disappearing view only cancels that caller, not the shared restore.
        let task = Task {
            defer { turnControl.restoreTask = nil }
            await restoreThread(id: backendThreadID)
        }
        turnControl.restoreTask = task
        await task.value
    }

    func restoreThread(id backendThreadID: String) async {
        guard !turnControl.isReleased, !Task.isCancelled else { return }
        if approval.restoreSelectionGeneration == nil {
            approval.restoreSelectionGeneration = approval.approvalMethodSelectionGeneration
        }
        guard let selectionGeneration = approval.restoreSelectionGeneration else { return }
        var didRestoreThread = false
        composer.isLoading = true
        turnControl.isRestoring = true
        errorMessage = nil
        defer {
            composer.isLoading = false
            turnControl.isRestoring = false
            if didRestoreThread {
                synchronizeApprovalMethodIfNeeded()
            }
            unsubscribeIfPossible()
        }
        do {
            async let restoredThread = service.resumeThread(id: backendThreadID)
            let models: [AIModel]
            do {
                models = try await service.models(forceRefresh: false)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                models = []
                composer.modelPreparationErrorMessage = error.localizedDescription
            }
            let thread = try await restoredThread
            try Task.checkCancellation()
            try await ensureThreadLease(thread.id)
            try Task.checkCancellation()
            guard !turnControl.isReleased, !hasPendingGenerationWork, timeline.messages.isEmpty else { return }
            self.composer.models = models
            apply(thread)
            restoreApprovalMethod(
                thread.approvalMethod,
                ifSelectionGenerationUnchangedSince: selectionGeneration
            )
            resolveSelections()
            turnControl.needsRestore = false
            approval.restoreSelectionGeneration = nil
            didRestoreThread = true
            Task { await self.synchronizeThread() }
        } catch is CancellationError {
            // Releasing the session cancels its display projection.
        } catch {
            guard !turnControl.isReleased else { return }
            errorMessage = error.localizedDescription
        }
    }

    func loadEarlierMessages() async {
        guard !turnControl.isReleased, !turnControl.isGenerating, !turnControl.isRestoring, !timeline.isLoadingEarlierMessages,
              let threadID = backendThreadID, let cursor = timeline.earlierMessagesCursor else { return }
        let requestedRevision = timeline.conversationWindow.revision
        let wasAtStart = timeline.conversationWindow.range.lowerBound == 0
        timeline.isLoadingEarlierMessages = true
        timeline.earlierMessagesError = nil
        defer { timeline.isLoadingEarlierMessages = false }
        do {
            let page = try await service.loadEarlierMessages(threadID: threadID, cursor: cursor)
            try Task.checkCancellation()
            guard !turnControl.isReleased, !turnControl.isGenerating, backendThreadID == threadID,
                  timeline.earlierMessagesCursor == cursor else { return }
            let merge = ChatMessage.mergingEarlierHistory(page.messages, into: timeline.messages)
            let revealsEarlier = !page.messages.isEmpty && wasAtStart && timeline.conversationWindow.revision == requestedRevision
            timeline.conversationWindow.applyHistory(merge, replacing: timeline.conversationMessages, reveal: revealsEarlier)
            timeline.messages = merge.messages
            timeline.earlierMessagesCursor = page.earlierCursor
        } catch is CancellationError {
            // Closing or switching a conversation cancels only its display projection.
        } catch {
            guard !turnControl.isReleased, backendThreadID == threadID else { return }
            timeline.earlierMessagesError = error.localizedDescription
        }
    }
}
