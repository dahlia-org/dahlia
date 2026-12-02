import DahliaRuntimeSupport
import Foundation
import GRDB

/// The open Workspace's slides, newest first, or only those linked to one meeting. Reads off MainActor; only the latest read is applied.
@MainActor
final class SlidesListModel: ObservableObject {
    struct Item: Equatable, Identifiable {
        let id: UUID
        let title: String
        let pageCount: Int
        let updatedAt: Date
    }

    @Published private(set) var items: [Item] = []
    private var workspaceID: UUID?
    private var meetingID: UUID?
    private var dbQueue: (any DatabaseWriter)?
    private var observer: NSObjectProtocol?
    private var localChanges: Task<Void, Never>?
    private var generation = 0
    private(set) var loading: Task<Void, Never>?

    func show(workspaceID: UUID?, meetingID: UUID? = nil, dbQueue: (any DatabaseWriter)?) {
        guard workspaceID != self.workspaceID || meetingID != self.meetingID || (dbQueue == nil) != (self.dbQueue == nil) else { return }
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
        observer = nil
        localChanges?.cancel()
        self.workspaceID = workspaceID
        self.meetingID = meetingID
        self.dbQueue = dbQueue
        items = []
        generation += 1
        guard let workspaceID, let dbQueue else { return }
        // `dahlia-mcp` writes in another process, so its notification covers what local observation cannot see.
        observer = DistributedNotificationCenter.default().addObserver(
            forName: DahliaArtifactChangeNotification.name(workspaceID: workspaceID), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
        localChanges = Task { [weak self] in
            let changes = ValueObservation.tracking(
                region: ArtifactRecord.filter(Column("workspace_id") == workspaceID), MeetingArtifactRecord.filter(Column("meetingId") == meetingID),
                fetch: { _ in () }
            )
            do {
                for try await _ in changes.values(in: dbQueue, bufferingPolicy: .bufferingNewest(1)) {
                    guard !Task.isCancelled, self?.workspaceID == workspaceID else { return }
                    self?.reload()
                }
            } catch {
                // Helper-triggered reads still work if local observation stops.
            }
        }
        reload()
    }

    func reload() {
        guard let workspaceID, let dbQueue else { return }
        let meetingID = meetingID
        loading?.cancel()
        generation += 1
        let generation = generation
        loading = Task {
            let items = try? await dbQueue.read { db in
                try Row.fetchAll(db, sql: """
                SELECT a.id, a.title, a.updatedAt, (SELECT COUNT(*) FROM artifact_pages p WHERE p.artifactId = a.id) AS pageCount
                FROM artifacts a WHERE a.workspace_id = ? AND a.kind = 'slides'
                    AND (? IS NULL OR EXISTS(SELECT 1 FROM meeting_artifacts m WHERE m.artifactId = a.id AND m.meetingId = ?))
                ORDER BY a.updatedAt DESC, a.id DESC
                """, arguments: [workspaceID, meetingID, meetingID]).map { row in
                    Item(id: row["id"], title: row["title"], pageCount: row["pageCount"], updatedAt: row["updatedAt"])
                }
            }
            guard generation == self.generation else { return }
            self.items = items ?? []
        }
    }

    /// Deletes the artifact, its pages, and its meeting links. Images in `files` stay, as other slides may use them.
    func delete(_ id: UUID) async throws {
        guard let dbQueue else { return }
        _ = try await dbQueue.write { db in try ArtifactRecord.deleteOne(db, key: id) }
        reload()
        await loading?.value
    }

    isolated deinit {
        localChanges?.cancel()
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
    }
}
