import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

/// The displayed meeting's Canvas. `dahlia-mcp` writes it in another process, so this follows the helper's notification.
///
/// The Canvas is a projection of its SQLite row: each notification reads the row again off MainActor, and only the
/// latest read for the meeting still shown is applied.
@MainActor
@Observable
package final class MeetingCanvasModel {
    package init() {}

    private var display: MeetingCanvasPresentationStore.Display?
    package private(set) var isLoaded = false
    package var canvas: MeetingCanvas? { display?.canvas }
    package var meetingName: String? { display?.meetingName }
    package var hasCanvas: Bool { display?.hasCanvas == true }
    package var readFailed: Bool { isLoaded && (display == nil || (hasCanvas && canvas == nil)) }
    package private(set) var meetingID: UUID?
    private var store: MeetingCanvasPresentationStore?
    private var observer: NSObjectProtocol?
    private var localChanges: Task<Void, Never>?
    private var generation = 0
    /// The latest read, so tests can wait for it.
    package private(set) var loading: Task<Void, Never>?

    package func show(meetingID: UUID?, store: MeetingCanvasPresentationStore?) {
        guard meetingID != self.meetingID || (store == nil) != (self.store == nil) else { return }
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
        observer = nil
        localChanges?.cancel()
        loading?.cancel()
        self.meetingID = meetingID
        self.store = store
        display = nil
        isLoaded = false
        generation += 1
        guard let meetingID, let store else { return }
        // Observe before the first read, so a Canvas written in between is not missed.
        observer = DistributedNotificationCenter.default().addObserver(
            forName: DahliaMeetingCanvasChangeNotification.name(meetingID: meetingID), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
        // Local writes include parent cascades and summary-driven renames. Observe their source rows rather than
        // requiring every mutation caller to know which Canvas windows are open. Ignore transcript-only columns.
        localChanges = Task { [weak self] in
            do {
                for try await _ in store.changes(meetingID: meetingID) {
                    guard !Task.isCancelled, self?.meetingID == meetingID else { return }
                    self?.reload()
                }
            } catch {
                // Explicit and helper-triggered reads still work if local observation stops.
            }
        }
        reload()
    }

    package func reload() {
        guard let meetingID, let store else { return }
        loading?.cancel()
        generation += 1
        let generation = generation
        loading = Task {
            let result = try? await store.display(meetingID: meetingID)
            guard generation == self.generation else { return }
            display = result
            isLoaded = true
        }
    }

    /// Deletes the Canvas. An agent that updates it afterwards starts a new one.
    package func delete() async throws {
        guard let meetingID, let store else { return }
        try await store.delete(meetingID: meetingID)
        guard meetingID == self.meetingID else { return }
        reload()
        await loading?.value
    }

    isolated deinit {
        localChanges?.cancel()
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
    }
}
