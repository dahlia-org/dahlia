import DahliaStorage
import Foundation
import GRDB
import os
@testable import DahliaDomain
@testable import DahliaFoundation

#if canImport(Testing)
    import Testing

    @MainActor
    struct ScreenshotCropExportTests {
        @Test
        func cropChangedDuringExportRejectsStaleSnapshotAndCanRetry() async throws {
            let fixture = try Fixture()
            let relativePath = "Acme/crop-race.md"
            let markdownURL = fixture.primaryWorkspaceURL.appending(path: relativePath)
            let previous = Data("previous export".utf8)
            try previous.write(to: markdownURL)
            try fixture.insertWorkspaceExport(meetingID: fixture.firstMeetingID, relativePath: relativePath)
            let document = try SummaryDocument.decode(databaseJSON: fixture.storedDocument(meetingID: fixture.firstMeetingID))
            #expect(document.referencedScreenshotIds.contains(fixture.firstScreenshotID))
            let base = fixture.manager.dbQueue
            let screenshot = try #require(await base.read { try MeetingScreenshotRecord.fetchOne($0, key: fixture.firstScreenshotID) })
            let crop = try #require(ScreenshotCropRect(x: 0, y: 0, width: 0.5, height: 1))
            let database = CropSnapshotDatabase(base: base) {
                _ = try await ScreenshotWriteStore(database: base).updateCrop(of: screenshot, to: crop)
            }
            let request = WorkspaceSummaryExportService.LockedSummaryExportRequest(
                workspaceURL: fixture.primaryWorkspaceURL, workspaceID: fixture.primaryWorkspaceID,
                meetingID: fixture.firstMeetingID, dbQueue: database, document: document,
                summaryFileName: "crop-race.md", isAlreadyPersisted: true
            )
            await #expect(throws: TextContentError.changed) {
                try await WorkspaceSummaryExportService.exportSummary(request)
            }
            #expect(try Data(contentsOf: markdownURL) == previous)
            #expect(try fixture.storedDocument(meetingID: fixture.firstMeetingID) == document.databaseJSONString())
            let updated = try #require(await base.read { try MeetingScreenshotRecord.fetchOne($0, key: fixture.firstScreenshotID) })
            _ = try await ScreenshotWriteStore(database: base).updateCrop(of: updated, to: nil)
            #expect(try await WorkspaceSummaryExportService.exportSummary(request)?.fileURL == markdownURL)
            #expect(try Data(contentsOf: markdownURL) != previous)
        }
    }

    /// Places a real crop commit immediately after export captures its metadata, without sleeps.
    private final class CropSnapshotDatabase: WriteDatabase {
        let base: any WriteDatabase
        let afterRead: OSAllocatedUnfairLock<(@Sendable () async throws -> Void)?>
        var writer: any DatabaseWriter { base.writer }

        init(base: any WriteDatabase, afterRead: @escaping @Sendable () async throws -> Void) {
            self.base = base
            self.afterRead = OSAllocatedUnfairLock(initialState: afterRead)
        }

        func read<Value>(_ operation: (Database) throws -> Value) throws -> Value { try base.read(operation) }
        func read<Value: Sendable>(_ operation: @Sendable (Database) throws -> Value) async throws -> Value {
            let value = try await base.read(operation)
            let action = afterRead.withLock { action in
                defer { action = nil }
                return action
            }
            try await action?()
            return value
        }

        func write<Value>(_ operation: (Database) throws -> Value) throws -> Value { try base.write(operation) }
        func write<Value: Sendable>(_ operation: @Sendable (Database) throws -> Value) async throws -> Value { try await base.write(operation) }
    }
#endif
