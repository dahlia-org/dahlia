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
    @Published private(set) var isLoaded = false
    @Published private(set) var meetingName: String?
    private(set) var meetingID: UUID?
    private var dbQueue: (any DatabaseWriter)?
    private var observer: NSObjectProtocol?
    private var localChanges: Task<Void, Never>?
    private var generation = 0
    /// The latest read, so tests can wait for it.
    private(set) var loading: Task<Void, Never>?

    func show(meetingID: UUID?, dbQueue: (any DatabaseWriter)?) {
        guard meetingID != self.meetingID || (dbQueue == nil) != (self.dbQueue == nil) else { return }
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
        observer = nil
        localChanges?.cancel()
        loading?.cancel()
        self.meetingID = meetingID
        self.dbQueue = dbQueue
        canvas = nil
        isLoaded = false
        meetingName = nil
        generation += 1
        guard let meetingID, let dbQueue else { return }
        // Observe before the first read, so a Canvas written in between is not missed.
        observer = DistributedNotificationCenter.default().addObserver(
            forName: DahliaMeetingCanvasChangeNotification.name(meetingID: meetingID), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
        // Local writes include parent cascades and summary-driven renames. Observe their source rows rather than
        // requiring every mutation caller to know which Canvas windows are open. Ignore transcript-only columns.
        localChanges = Task { [weak self] in
            let changes = ValueObservation.tracking(
                region: MeetingCanvasRecord.filter(key: meetingID),
                MeetingRecord.select(Column("name")).filter(key: meetingID),
                fetch: { _ in () }
            )
            do {
                for try await _ in changes.values(in: dbQueue, bufferingPolicy: .bufferingNewest(1)) {
                    guard !Task.isCancelled, self?.meetingID == meetingID else { return }
                    self?.reload()
                }
            } catch {
                // Explicit and helper-triggered reads still work if local observation stops.
            }
        }
        reload()
    }

    func reload() {
        guard let meetingID, let dbQueue else { return }
        loading?.cancel()
        generation += 1
        let generation = generation
        loading = Task {
            let result = try? await dbQueue.read { db in
                let canvas = try MeetingCanvasRecord.fetchOne(db, key: meetingID).map { try MeetingCanvas(data: Data($0.body.utf8)) }
                return try (canvas, MeetingRecord.fetchOne(db, key: meetingID)?.name)
            }
            guard generation == self.generation else { return }
            canvas = result?.0
            meetingName = result?.1
            isLoaded = true
        }
    }

    /// Deletes the Canvas. An agent that updates it afterwards starts a new one.
    func delete() async throws {
        guard let meetingID, let dbQueue else { return }
        _ = try await dbQueue.write { db in try MeetingCanvasRecord.deleteOne(db, key: meetingID) }
        guard meetingID == self.meetingID else { return }
        reload()
        await loading?.value
    }

    isolated deinit {
        localChanges?.cancel()
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
    }
}
