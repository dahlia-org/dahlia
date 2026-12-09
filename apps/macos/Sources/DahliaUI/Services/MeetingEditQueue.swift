import DahliaDomain
import DahliaFoundation
import Foundation

/// Owns accepted edits across navigation. Failed snapshots remain retryable until shutdown succeeds.
@MainActor
package final class MeetingEditQueue {
    package struct Edit {
        package let id: UUID
        package let database: any WriteDatabase
        package let draft: MeetingWriteStore.Draft?
        package let note: MeetingNoteRecord?
        package let completion: @MainActor (MeetingWriteStore.EditResult) -> Void
        package var onFailure: (@MainActor (String) -> Void)?

        package init(
            id: UUID,
            database: any WriteDatabase,
            draft: MeetingWriteStore.Draft? = nil,
            note: MeetingNoteRecord? = nil,
            completion: @escaping @MainActor (MeetingWriteStore.EditResult) -> Void,
            onFailure: (@MainActor (String) -> Void)? = nil
        ) {
            self.id = id
            self.database = database
            self.draft = draft
            self.note = note
            self.completion = completion
            self.onFailure = onFailure
        }
    }

    private let reporter: any ErrorReporting

    package init(reporter: any ErrorReporting = FeatureErrorReporter()) {
        self.reporter = reporter
    }

    private var tail: Task<MeetingWriteStore.EditResult?, Never>?
    private struct FailedEdit {
        package let edit: Edit
        package let revision: Int

        package init(edit: Edit, revision: Int) {
            self.edit = edit
            self.revision = revision
        }
    }

    private var failed: [UUID: FailedEdit] = [:]
    private var latestRevision: [UUID: Int] = [:]
    private var acceptedNotes: [UUID: MeetingNoteRecord] = [:]
    private var revision = 0
    package private(set) var failure: String?

    @discardableResult
    package func submit(_ edit: Edit) -> Task<MeetingWriteStore.EditResult?, Never> {
        revision += 1
        let submittedRevision = revision
        latestRevision[edit.id] = submittedRevision
        acceptedNotes[edit.id] = edit.note
        let previous = tail
        let task = Task<MeetingWriteStore.EditResult?, Never> {
            _ = await previous?.value
            do {
                let result = try await MeetingWriteStore(database: edit.database).saveMeetingEdit(
                    id: edit.id, draft: edit.draft ?? failed[edit.id]?.edit.draft, note: edit.note
                )
                failed[edit.id] = nil
                if latestRevision[edit.id] == submittedRevision {
                    latestRevision[edit.id] = nil
                    acceptedNotes[edit.id] = nil
                }
                if failed.isEmpty { failure = nil }
                edit.completion(result)
                return result
            } catch {
                // Keep the creation snapshot when a later edit of the same draft failed too.
                failed[edit.id] = FailedEdit(edit: Edit(
                    id: edit.id, database: edit.database,
                    draft: edit.draft ?? failed[edit.id]?.edit.draft,
                    note: edit.note, completion: edit.completion, onFailure: edit.onFailure
                ), revision: submittedRevision)
                failure = error.localizedDescription
                edit.onFailure?(error.localizedDescription)
                reporter.capture(error, source: "materializeDraftMeeting")
                return nil
            }
        }
        tail = task
        return task
    }

    package func acceptedNote(for id: UUID) -> MeetingNoteRecord? { acceptedNotes[id] }

    package func retainedNote(for id: UUID) -> MeetingNoteRecord? { failed[id]?.edit.note }

    package func waitForAcceptedEdits() async {
        var observed: Int
        repeat {
            observed = revision
            _ = await tail?.value
        } while observed != revision
    }

    package func drain() async -> String? {
        await waitForAcceptedEdits()
        let retries = failed.values.sorted { $0.revision < $1.revision }
        for retry in retries {
            // A newer accepted edit supersedes this snapshot even while another retry is suspended.
            guard latestRevision[retry.edit.id] == retry.revision else { continue }
            _ = await submit(retry.edit).value
        }
        await waitForAcceptedEdits()
        return failure
    }
}
