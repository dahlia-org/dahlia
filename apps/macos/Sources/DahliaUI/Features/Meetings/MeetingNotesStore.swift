import DahliaFoundation
import Foundation
import Observation

/// Holds one meeting's note projection. Navigation accepts the latest edit before replacing this state.
@MainActor
@Observable
package final class MeetingNotesStore {
    package var text = "" {
        didSet {
            guard text != oldValue, autoSaveEnabled else { return }
            autoSaveTask?.cancel()
            let snapshot = text
            autoSaveTask = Task { [weak self] in
                do { try await self?.waitForAutoSave() } catch { return }
                guard !Task.isCancelled else { return }
                self?.accept(snapshot)
            }
        }
    }

    private var hasNote = false
    private var createdAt: Date?
    private var lastSavedText: String?
    @ObservationIgnored private var autoSaveTask: Task<Void, Never>?
    @ObservationIgnored private var autoSaveEnabled = false
    private let accept: @MainActor (String) -> Void
    private let waitForAutoSave: @Sendable () async throws -> Void

    package init(
        waitForAutoSave: @escaping @Sendable () async throws -> Void = { try await Task.sleep(for: .seconds(1)) },
        accept: @escaping @MainActor (String) -> Void
    ) {
        self.waitForAutoSave = waitForAutoSave
        self.accept = accept
    }

    package func beginAutoSave() {
        autoSaveTask?.cancel()
        autoSaveTask = nil
        autoSaveEnabled = true
    }

    package func pauseAutoSave() {
        autoSaveEnabled = false
        autoSaveTask?.cancel()
        autoSaveTask = nil
    }

    package func reset() {
        pauseAutoSave()
        text = ""
        hasNote = false
        createdAt = nil
        lastSavedText = nil
    }

    package func load(visible: MeetingNoteRecord?, saved: MeetingNoteRecord?) {
        autoSaveEnabled = false
        autoSaveTask?.cancel()
        text = visible?.text ?? ""
        hasNote = visible != nil
        createdAt = visible?.createdAt
        lastSavedText = saved?.text
        beginAutoSave()
    }

    package func note(meetingID: UUID, text: String, hasAcceptedNote: Bool, now: Date) -> MeetingNoteRecord? {
        guard hasNote || !text.isEmpty || hasAcceptedNote else { return nil }
        return MeetingNoteRecord(meetingId: meetingID, text: text, createdAt: createdAt ?? now, updatedAt: now)
    }

    package func didSave(_ note: MeetingNoteRecord) {
        hasNote = true
        createdAt = note.createdAt
        lastSavedText = note.text
    }

    package func flush(accepted: MeetingNoteRecord?) {
        autoSaveTask?.cancel()
        autoSaveTask = nil
        guard hasNote || !text.isEmpty || accepted != nil,
              text != (accepted?.text ?? lastSavedText) else { return }
        accept(text)
    }

    isolated deinit { autoSaveTask?.cancel() }
}
