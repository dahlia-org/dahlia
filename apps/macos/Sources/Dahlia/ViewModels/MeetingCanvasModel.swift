import DahliaRuntimeSupport
import Foundation
import GRDB

/// The displayed meeting's Canvas. `dahlia-mcp` writes it in another process, so this follows the helper's notification.
///
/// The Canvas is a projection of its SQLite row: each notification reads the row again off MainActor, and only the
/// latest read for the meeting still shown is applied.
@MainActor
final class MeetingCanvasModel: ObservableObject {
    @Published private(set) var canvas: MeetingCanvas?
    private(set) var meetingID: UUID?
    private var dbQueue: (any DatabaseWriter)?
    private var observer: NSObjectProtocol?
    private var generation = 0
    /// The latest read, so tests can wait for it.
    private(set) var loading: Task<Void, Never>?

    func show(meetingID: UUID?, dbQueue: (any DatabaseWriter)?) {
        guard meetingID != self.meetingID || (dbQueue == nil) != (self.dbQueue == nil) else { return }
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
        observer = nil
        self.meetingID = meetingID
        self.dbQueue = dbQueue
        canvas = nil
        generation += 1
        guard let meetingID, dbQueue != nil else { return }
        // Observe before the first read, so a Canvas written in between is not missed.
        observer = DistributedNotificationCenter.default().addObserver(
            forName: DahliaMeetingCanvasChangeNotification.name(meetingID: meetingID), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
        reload()
    }

    func reload() {
        guard let meetingID, let dbQueue else { return }
        generation += 1
        let generation = generation
        loading = Task {
            let canvas = try? await dbQueue.read { db in
                try MeetingCanvasRecord.fetchOne(db, key: meetingID).map { try MeetingCanvas(data: Data($0.body.utf8)) }
            }
            guard generation == self.generation else { return }
            self.canvas = canvas
        }
    }

    /// Deletes the Canvas. An agent that updates it afterwards starts a new one.
    func delete() async throws {
        guard let meetingID, let dbQueue else { return }
        _ = try await dbQueue.write { db in try MeetingCanvasRecord.deleteOne(db, key: meetingID) }
        guard meetingID == self.meetingID else { return }
        generation += 1
        canvas = nil
    }

    isolated deinit {
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
    }
}
