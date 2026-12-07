import DahliaRuntimeSupport
import Foundation
import GRDB

/// One slides artifact as the window shows it: a projection of its SQLite rows.
struct SlidesDeck: Equatable {
    struct Page: Equatable {
        let id: UUID
        /// Changes only with the body, so the view redraws just the pages whose revision changed.
        let revision: Int
        let body: JSONValue
    }

    let title: String
    /// `theme` and `authorNotes`.
    let header: JSONValue
    let pages: [Page]
}

/// The displayed artifact. `dahlia-mcp` writes it in another process, so this follows the helper's notification.
///
/// Each notification or local change reads the rows again off MainActor, and only the latest read is applied.
@MainActor
final class SlidesArtifactModel: ObservableObject {
    @Published private(set) var deck: SlidesDeck?
    @Published private(set) var isLoaded = false
    private(set) var artifactID: UUID?
    private var dbQueue: (any DatabaseWriter)?
    private var observer: NSObjectProtocol?
    private var localChanges: Task<Void, Never>?
    private var generation = 0
    /// The latest read, so tests can wait for it.
    private(set) var loading: Task<Void, Never>?

    func show(artifactID: UUID, dbQueue: (any DatabaseWriter)?) {
        guard artifactID != self.artifactID || (dbQueue == nil) != (self.dbQueue == nil) else { return }
        stopObserving()
        self.artifactID = artifactID
        self.dbQueue = dbQueue
        deck = nil
        isLoaded = false
        generation += 1
        guard let dbQueue else { return }
        // Observe before the first read, so an update written in between is not missed.
        observer = DistributedNotificationCenter.default().addObserver(
            forName: DahliaArtifactChangeNotification.name(artifactID: artifactID), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
        // Local writes include the Workspace's cascade and the user's deletion.
        localChanges = Task { [weak self] in
            let changes = ValueObservation.tracking(
                region: ArtifactRecord.filter(key: artifactID), ArtifactPageRecord.filter(Column("artifactId") == artifactID),
                fetch: { _ in () }
            )
            do {
                for try await _ in changes.values(in: dbQueue, bufferingPolicy: .bufferingNewest(1)) {
                    guard !Task.isCancelled, self?.artifactID == artifactID else { return }
                    self?.reload()
                }
            } catch {
                // Helper-triggered reads still work if local observation stops.
            }
        }
        reload()
    }

    func reload() {
        guard let artifactID, let dbQueue else { return }
        loading?.cancel()
        generation += 1
        let generation = generation
        loading = Task {
            let deck = try? await dbQueue.read { db in try Self.read(artifactID: artifactID, in: db) }
            guard generation == self.generation else { return }
            self.deck = deck
            isLoaded = true
        }
    }

    nonisolated static func read(artifactID: UUID, in db: Database) throws -> SlidesDeck? {
        guard let artifact = try ArtifactRecord.fetchOne(db, key: artifactID) else { return nil }
        let decoder = JSONDecoder()
        let header = try decoder.decode(JSONValue.self, from: Data(artifact.header.utf8))
        let pages = try ArtifactPageRecord.filter(Column("artifactId") == artifactID)
            .order(Column("position"), Column("id")).fetchAll(db)
            .map { try SlidesDeck.Page(id: $0.id, revision: $0.revision, body: decoder.decode(JSONValue.self, from: Data($0.body.utf8))) }
        return SlidesDeck(title: artifact.title, header: header, pages: pages)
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
