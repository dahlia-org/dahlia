import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

package extension ChatSessionModel {
    func slashCommands() async throws -> [ChatSlashCommand] {
        guard isBoundToCurrentAccount, !isReleased else { return [] }
        let commands = try await service.commands(threadID: backendThreadID)
        try Task.checkCancellation()
        guard !isReleased else { throw CancellationError() }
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
        startsFreshSession = true
        draft = ""
    }

    /// A conversation with nothing earlier has no context to clear.
    var canStartFreshSession: Bool {
        backendThreadID != nil && !isReadOnly && (!messages.isEmpty || earlierMessagesCursor != nil)
    }

    func prepare(forceRefresh: Bool = false) async {
        modelPreparationErrorMessage = nil
        if forceRefresh { errorMessage = nil }
        // A chat that was hidden when the models changed (it missed `modelsDidChange`) lists the new ones when it shows.
        let modelsGeneration = PiRuntimeService.modelsGeneration.withLock { $0 }
        guard models.isEmpty
            || forceRefresh
            || preparedModelsGeneration != modelsGeneration
        else { return }
        isLoading = true
        defer {
            isLoading = false
            unsubscribeIfPossible()
        }
        do {
            let loadedModels = try await service.models(forceRefresh: forceRefresh)
            models = loadedModels
            modelPreparationErrorMessage = nil
            preparedModelsGeneration = modelsGeneration
            resolveSelections()
        } catch is CancellationError {
            return
        } catch {
            modelPreparationErrorMessage = error.localizedDescription
        }
    }

    func restore() async {
        guard !isReleased else { return }
        if let restoreTask {
            await restoreTask.value
            return
        }
        guard let backendThreadID, messages.isEmpty, !hasPendingGenerationWork else {
            await prepare()
            return
        }
        // A conversation can move between windows while loading. Its session owns the load,
        // so cancelling a disappearing view only cancels that caller, not the shared restore.
        let task = Task {
            defer { restoreTask = nil }
            await restoreThread(id: backendThreadID)
        }
        restoreTask = task
        await task.value
    }

    func restoreThread(id backendThreadID: String) async {
        guard !isReleased, !Task.isCancelled else { return }
        if restoreSelectionGeneration == nil {
            restoreSelectionGeneration = approvalMethodSelectionGeneration
        }
        guard let selectionGeneration = restoreSelectionGeneration else { return }
        var didRestoreThread = false
        isLoading = true
        isRestoring = true
        errorMessage = nil
        defer {
            isLoading = false
            isRestoring = false
            if didRestoreThread {
                synchronizeApprovalMethodIfNeeded()
            }
            unsubscribeIfPossible()
        }
        do {
            async let availableModels = service.models(forceRefresh: false)
            async let restoredThread = service.resumeThread(id: backendThreadID)
            let (models, thread) = try await (availableModels, restoredThread)
            try Task.checkCancellation()
            try await ensureThreadLease(thread.id)
            try Task.checkCancellation()
            guard !isReleased, !hasPendingGenerationWork, messages.isEmpty else { return }
            self.models = models
            apply(thread)
            restoreApprovalMethod(
                thread.approvalMethod,
                ifSelectionGenerationUnchangedSince: selectionGeneration
            )
            resolveSelections()
            needsRestore = false
            restoreSelectionGeneration = nil
            didRestoreThread = true
            Task { await self.synchronizeThread() }
        } catch is CancellationError {
            // Releasing the session cancels its display projection.
        } catch {
            guard !isReleased else { return }
            errorMessage = error.localizedDescription
        }
    }

    func loadEarlierMessages() async {
        guard !isReleased, !isGenerating, !isRestoring, !isLoadingEarlierMessages,
              let threadID = backendThreadID, let cursor = earlierMessagesCursor else { return }
        let requestedRevision = conversationWindow.revision
        let wasAtStart = conversationWindow.range.lowerBound == 0
        isLoadingEarlierMessages = true
        earlierMessagesError = nil
        defer { isLoadingEarlierMessages = false }
        do {
            let page = try await service.loadEarlierMessages(threadID: threadID, cursor: cursor)
            try Task.checkCancellation()
            guard !isReleased, !isGenerating, backendThreadID == threadID, earlierMessagesCursor == cursor else { return }
            let merge = ChatMessage.mergingEarlierHistory(page.messages, into: messages)
            let revealsEarlier = !page.messages.isEmpty && wasAtStart && conversationWindow.revision == requestedRevision
            conversationWindow.applyHistory(merge, replacing: conversationMessages, reveal: revealsEarlier)
            messages = merge.messages
            earlierMessagesCursor = page.earlierCursor
        } catch is CancellationError {
            // Closing or switching a conversation cancels only its display projection.
        } catch {
            guard !isReleased, backendThreadID == threadID else { return }
            earlierMessagesError = error.localizedDescription
        }
    }
}
