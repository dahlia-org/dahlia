import DahliaFoundation
import Foundation

package extension ScreenshotContentProvider {
    func persistCapture(_ record: MeetingScreenshotRecord, dbQueue: AppDataStore) async throws {
        try await persistCapture(record, dbQueue: dbQueue.writer)
    }

    func stage(_ record: MeetingScreenshotRecord, dbQueue: AppDataStore) async throws -> MeetingScreenshotRecord {
        try await stage(record, dbQueue: dbQueue.writer)
    }

    func configure(dbQueue: AppDataStore, preferences: PreferencesStore) async {
        await configure(dbQueue: dbQueue.writer, preferences: preferences)
    }

    func isAvailable(id: UUID, workspaceID: UUID, contentHash: String, dbQueue: AppDataStore) async throws -> Bool {
        try await isAvailable(id: id, workspaceID: workspaceID, contentHash: contentHash, dbQueue: dbQueue.writer)
    }

    func content(id: UUID, variant: ScreenshotVariant = .original, dbQueue: AppDataStore?) async throws -> ScreenshotContent {
        try await content(id: id, variant: variant, dbQueue: dbQueue?.writer)
    }

    func touch(fileId: UUID, meetingId: UUID, workspaceId: UUID, dbQueue: AppDataStore) async throws {
        try await touch(fileId: fileId, meetingId: meetingId, workspaceId: workspaceId, dbQueue: dbQueue.writer)
    }

    func resolved(_ record: MeetingScreenshotRecord, dbQueue: AppDataStore?) async throws -> MeetingScreenshotRecord {
        try await resolved(record, dbQueue: dbQueue?.writer)
    }

    func resolved(_ records: [MeetingScreenshotRecord], dbQueue: AppDataStore?) async throws -> [MeetingScreenshotRecord] {
        try await resolved(records, dbQueue: dbQueue?.writer)
    }
}
