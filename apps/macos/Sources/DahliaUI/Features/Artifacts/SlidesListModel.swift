import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

/// The open Workspace's slides, newest first, or only those linked to one meeting. Reads off MainActor; only the latest read is applied.
@MainActor
@Observable
package final class SlidesListModel {
    package init() {}

    package typealias Item = ArtifactPresentationStore.Item

    package private(set) var items: [Item] = []
    private var workspaceID: UUID?
    private var meetingID: UUID?
    private var store: ArtifactPresentationStore?
    private var observer: NSObjectProtocol?
    private var localChanges: Task<Void, Never>?
    private var generation = 0
    package private(set) var loading: Task<Void, Never>?

    package func show(workspaceID: UUID?, meetingID: UUID? = nil, store: ArtifactPresentationStore?) {
        guard workspaceID != self.workspaceID || meetingID != self.meetingID || (store == nil) != (self.store == nil) else { return }
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
        observer = nil
        localChanges?.cancel()
        self.workspaceID = workspaceID
        self.meetingID = meetingID
        self.store = store
        items = []
        generation += 1
        guard let workspaceID, let store else { return }
        // `dahlia-mcp` writes in another process, so its notification covers what local observation cannot see.
        observer = DistributedNotificationCenter.default().addObserver(
            forName: DahliaArtifactChangeNotification.name(workspaceID: workspaceID), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
        localChanges = Task { [weak self] in
            do {
                for try await _ in store.listChanges(workspaceID: workspaceID, meetingID: meetingID) {
                    guard !Task.isCancelled, self?.workspaceID == workspaceID else { return }
                    self?.reload()
                }
            } catch {
                // Helper-triggered reads still work if local observation stops.
            }
        }
        reload()
    }

    package func reload() {
        guard let workspaceID, let store else { return }
        let meetingID = meetingID
        loading?.cancel()
        generation += 1
        let generation = generation
        loading = Task {
            let items = try? await store.list(workspaceID: workspaceID, meetingID: meetingID)
            guard generation == self.generation else { return }
            self.items = items ?? []
        }
    }

    /// Deletes the artifact, its pages, and its meeting links. Images in `files` stay, as other slides may use them.
    package func delete(_ id: UUID) async throws {
        guard let store else { return }
        try await store.delete(id)
        reload()
        await loading?.value
    }

    isolated deinit {
        localChanges?.cancel()
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
    }
}
