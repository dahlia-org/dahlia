import DahliaRuntimeSupport
import Foundation
import GRDB
import Observation

struct BackupRestoreSelection: Identifiable {
    let workspace: BackupWorkspace
    var mode: WorkspaceBackupRestoreRequest.Mode?
    var name: String
    var id: UUID { workspace.id }
}

@Observable
@MainActor
final class BackupSettingsViewModel {
    private(set) var generations: [BackupGeneration] = []
    private(set) var workspaces: [WorkspaceRecord] = []
    var selectedWorkspaceIds: Set<UUID> = []
    var restoreSelections: [BackupRestoreSelection] = []
    private(set) var restoreGeneration: BackupGeneration?
    private(set) var restoreRevision = UUID.v7()
    private var restoreTransferCopy: BackupGeneration?
    private(set) var allPreflightItems: [BackupPreflightItem] = []
    var preflightItems: [BackupPreflightItem] { allPreflightItems.filter { selectedWorkspaceIds.contains($0.workspaceId) } }
    private(set) var hasWorkInProgress = false

    func canOverwrite(workspaceId: UUID) -> Bool {
        workspaces.contains { $0.id == workspaceId }
            && !allPreflightItems.contains { $0.workspaceId == workspaceId }
    }

    private(set) var isBusy = false
    var statusMessage: String?
    var errorMessage: String?

    private let dbQueue: (any DatabaseWriter)?
    private let service: BackupService?

    init(dbQueue: (any DatabaseWriter)?, applicationSupportURL: URL = DahliaApplicationSupport.currentDirectoryURL) {
        self.dbQueue = dbQueue
        service = dbQueue.map { BackupService(dbQueue: $0, applicationSupportURL: applicationSupportURL) }
    }

    func refresh() async {
        guard let service else { return }
        if statusMessage == nil {
            switch AppDelegate.backupRestoreOutcome {
            case .none:
                break
            case let .completed(results):
                let successes = results.filter { $0.error == nil }.map(\.localizedMessage)
                let failures = results.filter { $0.error != nil }.map(\.localizedMessage)
                statusMessage = successes.isEmpty ? nil : successes.joined(separator: "\n")
                errorMessage = failures.isEmpty ? nil : failures.joined(separator: "\n")
            case let .failed(message):
                errorMessage = L10n.backupRestoreFailed(message)
            }
        }
        do {
            async let generations = service.listGenerations()
            async let preflightItems = service.preflightItems()
            self.generations = try await generations
            self.allPreflightItems = try await preflightItems
            hasWorkInProgress = try await service.hasProcessingAudio() || allPreflightItems.contains(where: \.isWorkInProgress)
            workspaces = try await service.listWorkspaces()
            selectedWorkspaceIds.formIntersection(workspaces.map(\.id))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Owns the local slot and the selected workspaces through creation and any cloud transfer.
    @discardableResult
    func createBackup(using storage: BackupStorageModel? = nil) async
        -> (generation: BackupGeneration?, outcome: BackupStorageModel.OperationOutcome) {
        let workspaceIds = selectedWorkspaceIds
        guard !isBusy, !workspaceIds.isEmpty, storage?.isBusy != true else { return (nil, .failed) }
        let isTransferCopy = storage?.destination != nil
        var created: BackupGeneration?
        var outcome = BackupStorageModel.OperationOutcome.failed
        await perform {
            let create: @MainActor () async -> BackupGeneration? = {
                do {
                    created = try await self.requireService().createGeneration(workspaceIds: workspaceIds, transferCopy: isTransferCopy)
                    if !isTransferCopy { self.statusMessage = L10n.backupCreated }
                    return created
                } catch {
                    self.errorMessage = error.localizedDescription
                    return nil
                }
            }
            if let storage {
                outcome = await storage.createBackup(create) { await self.discardTransferCopy($0) }
            } else {
                outcome = await create() != nil ? .succeeded : .failed
            }
        }
        return (created, outcome)
    }

    /// The imported generation, for the caller to restore from when backups live in a provider's storage.
    @discardableResult
    func importBackup(from url: URL, transferCopy: Bool = false) async -> BackupGeneration? {
        var imported: BackupGeneration?
        await perform {
            imported = try await requireService().importGeneration(from: url, transferCopy: transferCopy)
            statusMessage = L10n.backupImported
        }
        return imported
    }

    /// Removes a generation that only carried a backup between this Mac and the destination; the user never sees it.
    func discardTransferCopy(_ generation: BackupGeneration) async {
        try? await service?.discardTransferCopy(generation)
        generations.removeAll { $0 == generation }
    }

    /// The service the destination imports downloaded backups through.
    var backupService: BackupService? { service }

    func exportBackup(_ generation: BackupGeneration, to url: URL) async {
        await perform(refreshAfterward: false) {
            try await requireService().exportGeneration(generation, to: url)
            statusMessage = L10n.backupExported
        }
    }

    func deleteBackup(_ generation: BackupGeneration) async {
        await perform {
            try await requireService().deleteGeneration(generation)
            statusMessage = L10n.backupDeleted
        }
    }

    func discardAudio(_ item: BackupPreflightItem) async {
        guard let dbQueue else { return }
        await perform {
            let discarded = try await MeetingRepository(dbQueue: dbQueue)
                .discardUnprocessedBatchSessionSafely(
                    id: item.sessionId,
                    expectedWorkspaceId: item.workspaceId
                )
            guard discarded else { throw BackupServiceError.invalidBackup }
            statusMessage = L10n.unprocessedRecordingDiscarded
        }
    }

    /// Accepts a restore result only while the settings session that requested it is still current.
    func beginRestore(_ generation: BackupGeneration, transferCopy: Bool, revision: UUID) async {
        guard restoreRevision == revision, restoreGeneration == nil, let metadata = generation.metadata else {
            if transferCopy { await discardTransferCopy(generation) }
            return
        }
        restoreGeneration = generation
        restoreTransferCopy = transferCopy ? generation : nil
        beginRestore(metadata)
    }

    /// Invalidates outstanding downloads/imports as well as the visible restore dialog.
    @discardableResult
    func dismissRestore() -> Task<Void, Never> {
        restoreRevision = .v7()
        restoreGeneration = nil
        let copy = restoreTransferCopy
        restoreTransferCopy = nil
        return Task {
            if let copy { await discardTransferCopy(copy) }
        }
    }

    private func beginRestore(_ metadata: BackupMetadata) {
        restoreSelections = metadata.workspaces.map { BackupRestoreSelection(workspace: $0, mode: nil, name: L10n.restoredWorkspaceName($0.name)) }
        errorMessage = nil
    }

    var canRestore: Bool {
        !isBusy && !hasWorkInProgress
            && restoreSelections.contains { $0.mode != nil }
            && restoreSelections.allSatisfy { selection in
                switch selection.mode {
                case .none: true
                case .overwrite: canOverwrite(workspaceId: selection.id)
                case .newWorkspace: selection.name.nilIfBlank != nil
                }
            }
    }

    func prepareRestore(_ generation: BackupGeneration) async -> Bool {
        guard canRestore else { return false }
        let requests = restoreSelections.compactMap { selection -> WorkspaceBackupRestoreRequest? in
            guard let mode = selection.mode else { return nil }
            return WorkspaceBackupRestoreRequest(
                sourceWorkspaceId: selection.id,
                targetWorkspaceId: mode == .overwrite ? selection.id : .v7(),
                mode: mode, name: mode == .overwrite ? selection.workspace.name : selection.name
            )
        }
        guard AppDelegate.beginBackupRestorePreparation() else {
            errorMessage = BackupServiceError.restoreAlreadyPending.localizedDescription
            return false
        }
        var prepared = false
        defer {
            if !prepared {
                AppDelegate.cancelBackupRestorePreparation()
            }
        }
        await perform(refreshAfterward: false) {
            _ = try await requireService().prepareRestore(from: generation, requests: requests)
            prepared = true
        }
        return prepared
    }

    private func perform(
        refreshAfterward: Bool = true,
        operation: () async throws -> Void
    ) async {
        guard !isBusy else { return }
        isBusy = true
        errorMessage = nil
        statusMessage = nil
        defer { isBusy = false }
        do {
            try await operation()
            if refreshAfterward {
                await refresh()
            }
        } catch {
            errorMessage = error.localizedDescription
            await refresh()
        }
    }

    private func requireService() throws -> BackupService {
        guard let service else { throw BackupServiceError.invalidBackup }
        return service
    }
}
