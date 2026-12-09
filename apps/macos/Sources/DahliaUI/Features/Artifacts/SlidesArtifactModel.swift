import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

/// The displayed artifact. `dahlia-mcp` writes it in another process, so this follows the helper's notification.
///
/// Each notification or local change reads the rows again off MainActor, and only the latest read is applied.
@MainActor
@Observable
package final class SlidesArtifactModel {
    package init() {}

    package private(set) var deck: SlidesDeck?
    package private(set) var isLoaded = false
    package private(set) var artifactID: UUID?
    private var store: ArtifactPresentationStore?
    private var observer: NSObjectProtocol?
    private var localChanges: Task<Void, Never>?
    private var generation = 0
    /// The latest read, so tests can wait for it.
    package private(set) var loading: Task<Void, Never>?

    package func show(artifactID: UUID, store: ArtifactPresentationStore?) {
        guard artifactID != self.artifactID || (store == nil) != (self.store == nil) else { return }
        stopObserving()
        self.artifactID = artifactID
        self.store = store
        deck = nil
        isLoaded = false
        generation += 1
        guard let store else { return }
        // Observe before the first read, so an update written in between is not missed.
        observer = DistributedNotificationCenter.default().addObserver(
            forName: DahliaArtifactChangeNotification.name(artifactID: artifactID), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
        // Local writes include the Workspace's cascade and the user's deletion.
        localChanges = Task { [weak self] in
            do {
                for try await _ in store.deckChanges(artifactID: artifactID) {
                    guard !Task.isCancelled, self?.artifactID == artifactID else { return }
                    self?.reload()
                }
            } catch {
                // Helper-triggered reads still work if local observation stops.
            }
        }
        reload()
    }

    package func reload() {
        guard let artifactID, let store else { return }
        loading?.cancel()
        generation += 1
        let generation = generation
        loading = Task {
            let deck = try? await store.deck(artifactID: artifactID)
            guard generation == self.generation else { return }
            self.deck = deck
            isLoaded = true
        }
    }

    private func stopObserving() {
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
        observer = nil
        localChanges?.cancel()
        loading?.cancel()
    }

    isolated deinit {
        localChanges?.cancel()
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
    }
}
