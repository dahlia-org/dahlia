import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

@MainActor @Observable
package final class DocumentEditorModel {
    // Keep failed/uncommitted input alive when the view is replaced. Only local commits are drained.
    private static var retained: [UUID: DocumentEditorModel] = [:]
    private static var removals: [UUID: (database: ObjectIdentifier, meetings: Set<UUID>, workspace: UUID?)] = [:]
    private let sessionID = UUID.v7()
    private var visible = false
    private var loadGeneration = 0
    package static func activeMeetingIDs(databaseID: ObjectIdentifier) -> Set<UUID> {
        Set(retained.values.filter { $0.databaseIdentity == databaseID }.map(\.documentID))
    }

    /// A logical lease spans the asynchronous deletion transaction without holding a lock.
    /// Open or failed editors defer deletion; a newly opened editor cannot race a reserved deletion.
    package static func reserveRemoval(meetingIDs: Set<UUID>, databaseID: ObjectIdentifier, workspaceID: UUID? = nil) -> UUID? {
        guard activeMeetingIDs(databaseID: databaseID).isDisjoint(with: meetingIDs) else { return nil }
        if let workspaceID,
           retained.values.contains(where: { $0.databaseIdentity == databaseID && $0.orphan?.workspaceID == workspaceID }) { return nil }
        let token = UUID.v7()
        removals[token] = (databaseID, meetingIDs, workspaceID)
        return token
    }

    package static func releaseRemoval(_ token: UUID) { removals[token] = nil }

    package static func finishLocalSaves(databaseID: ObjectIdentifier? = nil, meetingID: UUID? = nil) async throws {
        for model in Array(retained.values)
            where (databaseID == nil || model.databaseIdentity == databaseID) && (meetingID == nil || model.documentID == meetingID) {
            try await model.finishLocalSaves()
        }
    }

    package var checkpoint = ""
    package var receivedUpdate = ""
    package var receivedVector = ""
    /// Published to the Notes viewport; empty while local saves succeed.
    package var error = ""
    package var legacyText = ""
    package var recoveries: [DocumentRecoveryRecord] = []
    package var recoveryOpen = false
    package var recoveryNext: Int64?
    private var recoveryBefore: Int64?
    private var recoveryPages: [Int64?] = []
    package var recoveryPrevious: Bool { !recoveryPages.isEmpty }
    package var fullRecovery: (id: UUID, text: String)?
    private var recoveryTask: Task<Void, Never>?
    package var recoveryText: [UUID: String] = [:]
    package var ready = false
    package private(set) var editorGeneration = 0
    package private(set) var needsEditorRecovery = false
    package private(set) var isRecoveringEditor = false
    private let persistence: DocumentPersistence
    private let databaseIdentity: ObjectIdentifier
    private let documentID: UUID
    private let orphan: DocumentPersistence.OrphanContext?
    private var hasUnresolvedDraft = false
    package var flushEditor: (@MainActor () async throws -> Void)?
    private var saveTask: Task<Void, Never>?
    private var draftTask: Task<Void, Never>?
    private struct Edit {
        package let update: String
        package let recovery: String?
        package let meetingID: UUID?
        package let restoreDraft: Bool

        package init(update: String, recovery: String? = nil, meetingID: UUID? = nil, restoreDraft: Bool) {
            self.update = update
            self.recovery = recovery
            self.meetingID = meetingID
            self.restoreDraft = restoreDraft
        }
    }

    private var failedUpdates: [Edit] = []
    package private(set) var meetingID: UUID?
    package var resolveMeeting: @MainActor () async -> UUID?

    package init(
        persistence: DocumentPersistence,
        meetingID: UUID?,
        orphan: DocumentPersistence.OrphanContext? = nil,
        resolveMeeting: @escaping @MainActor () async -> UUID?
    ) {
        self.databaseIdentity = persistence.databaseIdentity
        self.meetingID = meetingID
        self.orphan = orphan
        documentID = meetingID ?? orphan?.meetingID ?? .v7()
        self.resolveMeeting = resolveMeeting
        self.persistence = persistence
    }

    package func load() async {
        loadGeneration &+= 1
        let generation = loadGeneration
        draftTask?.cancel()
        draftTask = nil
        ready = false
        visible = true
        do {
            if Self.removals.values.contains(where: {
                $0
                    .database == databaseIdentity &&
                    ($0.meetings.contains(documentID) || ($0.workspace != nil && $0.workspace == orphan?.workspaceID))
            }) {
                throw DocumentCoreError.unavailable
            }
            Self.retained[sessionID] = self
            if let meetingID {
                let legacy = try await readLegacyText(meetingID: meetingID)
                guard isVisible(generation) else { return }
                legacyText = legacy
            }
            try await Self.finishLocalSaves(databaseID: databaseIdentity, meetingID: meetingID)
            guard isVisible(generation) else { return }
            if let meetingID {
                let prepared = try await persistence.prepare(meetingID: meetingID)
                try await persistence.markAccessed(meetingID: meetingID)
                let legacy = try await readLegacyText(meetingID: meetingID)
                guard isVisible(generation) else { return }
                checkpoint = prepared.checkpoint
                receivedVector = prepared.vector
                legacyText = legacy
            }
            guard isVisible(generation) else { return }
            ready = true
            startWatching(generation: generation)
        } catch {
            if isVisible(generation) { self.error = (error as? DocumentCoreError)?.errorDescription ?? L10n.documentSaveFailed }
        }
    }

    /// WebContent has gone away. Persist every accepted edit before rebuilding its full checkpoint.
    package func recoverEditor() async {
        guard !isRecoveringEditor else { return }
        needsEditorRecovery = true
        isRecoveringEditor = true
        defer { isRecoveringEditor = false }
        let generation = loadGeneration
        flushEditor = nil
        focused = false
        do {
            try await finishLocalSaves()
            guard isVisible(generation) else { return }
            let prepared = try await persistence.recoverEditor(meetingID: meetingID ?? documentID, orphan: orphan)
            guard isVisible(generation) else { return }
            checkpoint = prepared.checkpoint
            receivedUpdate = ""
            receivedVector = prepared.vector
            editorGeneration += 1
            needsEditorRecovery = false
        } catch {
            if isVisible(generation) { self.error = L10n.documentSaveFailed }
        }
    }

    /// A draft's notes save once its meeting exists.
    private func startWatching(generation: Int) {
        draftTask = Task { [weak self] in
            guard let self else { return }
            while self.isVisible(generation), self.meetingID == nil {
                try? await self.finishLocalSaves()
                if self.meetingID == nil { try? await Task.sleep(for: .seconds(2)) }
            }
        }
    }

    private func refreshBody(meetingID: UUID) async throws {
        let generation = loadGeneration
        let received = try await persistence.editorState(meetingID: meetingID, vector: receivedVector)
        let pending = try await persistence.hasPendingUpdates(meetingID: meetingID)
        guard isVisible(generation) else { return }
        receivedUpdate = received.update
        receivedVector = received.vector
        if !pending, failedUpdates.isEmpty { error = "" }
    }

    private func isVisible(_ generation: Int) -> Bool {
        visible && loadGeneration == generation && !Task.isCancelled
    }

    private func readLegacyText(meetingID: UUID) async throws -> String {
        try await persistence.legacyText(meetingID: meetingID)
    }

    package var focused = false

    @discardableResult
    private func resolveDraft() async -> Bool {
        guard meetingID == nil, let resolved = await resolveMeeting(), orphan == nil || orphan?.meetingID == resolved else { return false }
        meetingID = resolved
        return true
    }

    package func accept(_ update: String, recovery: String? = nil) {
        let restoreDraft = hasUnresolvedDraft && meetingID != nil
        hasUnresolvedDraft = meetingID == nil
        failedUpdates.append(Edit(update: update, recovery: recovery, meetingID: meetingID, restoreDraft: restoreDraft))
        enqueueSave()
    }

    private func enqueueSave() {
        let previous = saveTask
        saveTask = Task {
            await previous?.value
            do {
                if meetingID == nil { await resolveDraft() }
                while let next = failedUpdates.first {
                    do {
                        try await persistence.append(
                            meetingID: next.meetingID ?? meetingID ?? documentID, update: next.update, local: true, orphan: orphan,
                            privateOnly: next.meetingID == nil && meetingID == nil,
                            restoreDraft: next.restoreDraft || (next.meetingID == nil && meetingID != nil), recovery: next.recovery
                        )
                    } catch DocumentCoreError.editPreservedPrivately {
                        // Saved in the local archive of a meeting deleted or moved while its notes were open.
                    } catch DocumentCoreError.unavailable {
                        // Its meeting and Workspace are gone; the user's deletion already removed these notes. Retrying
                        // could never succeed and would block quitting.
                    }
                    failedUpdates.removeFirst()
                }
                error = ""
            } catch { self.error = L10n.documentSaveFailed }
        }
    }

    package func finishLocalSaves() async throws {
        try await flushEditor?()
        if visible, hasUnresolvedDraft, await resolveDraft() { accept("AAA=") }
        await saveTask?.value
        if !failedUpdates.isEmpty {
            enqueueSave()
            await saveTask?.value
        }
        guard failedUpdates.isEmpty else { throw DocumentCoreError.failed }
        if !visible { Self.retained[sessionID] = nil }
    }

    package func stop() {
        loadGeneration &+= 1
        visible = false
        focused = false
        draftTask?.cancel()
        draftTask = nil
        recoveryTask?.cancel()
        recoveryTask = nil
        Task { try? await finishLocalSaves() }
    }

    package func refreshRecoveries() async {
        guard let meetingID else { return }
        let generation = loadGeneration
        let before = recoveryBefore
        do {
            let loaded = try await persistence.recoveryPage(meetingID: meetingID, before: before)
            guard isVisible(generation), recoveryOpen, recoveryBefore == before else { return }
            recoveries = loaded.records
            recoveryText = loaded.previews
            recoveryNext = loaded.next
        } catch {
            if isVisible(generation) { self.error = L10n.documentSaveFailed }
        }
    }

    package func setRecoveryOpen(_ open: Bool) {
        recoveryOpen = open
        recoveryTask?.cancel()
        recoveryTask = nil
        guard open, let meetingID else { recoveries = []
            recoveryText = [:]
            fullRecovery = nil
            return
        }
        recoveryBefore = nil
        recoveryPages = []
        let changes = persistence.recoveryChanges(meetingID: meetingID)
        recoveryTask = Task { [weak self] in
            do { for try await _ in changes {
                guard let self, self.visible, self.recoveryOpen else { return }
                await self.refreshRecoveries()
            } } catch {}
        }
    }

    package func nextRecoveryPage() {
        fullRecovery = nil
        guard let next = recoveryNext else { return }
        recoveryPages.append(recoveryBefore)
        recoveryBefore = next
        Task { await refreshRecoveries() }
    }

    package func previousRecoveryPage() {
        fullRecovery = nil
        guard !recoveryPages.isEmpty else { return }
        recoveryBefore = recoveryPages.removeLast()
        Task { await refreshRecoveries() }
    }

    package func showRecovery(_ recovery: DocumentRecoveryRecord) {
        let before = recoveryBefore
        Task {
            do {
                let text = try await persistence.recoveryText(id: recovery.id)
                if recoveryOpen, recoveryBefore == before { fullRecovery = (recovery.id, text) }
            } catch { self.error = L10n.documentSaveFailed }
        }
    }

    package func restore(_ recovery: DocumentRecoveryRecord) {
        guard let meetingID else { return }
        Task {
            do {
                let text = try await persistence.recoveryText(id: recovery.id)
                try await persistence.insertRecoveredText(meetingID: meetingID, text: text)
                try await refreshBody(meetingID: meetingID)
            } catch { self.error = L10n.documentSaveFailed }
        }
    }
}
