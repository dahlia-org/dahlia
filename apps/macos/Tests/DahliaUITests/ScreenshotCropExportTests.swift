import CoreGraphics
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
        @Test(arguments: ["missing", "read-only", "regular-file"])
        func unavailableOutputDoesNotBlockLocalCropOrFolderChanges(condition: String) async throws {
            let fixture = try Fixture()
            let base = fixture.manager.dbQueue
            let folder = fixture.primaryWorkspaceURL
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }
            if condition == "read-only" {
                try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
                #expect(!FileManager.default.isWritableFile(atPath: folder.path))
            } else {
                try FileManager.default.removeItem(at: folder)
                if condition == "regular-file" { try Data("not a directory".utf8).write(to: folder) }
            }
            let current = try #require(await base.read { try MeetingScreenshotRecord.fetchOne($0, key: fixture.firstScreenshotID) })
            let provider = ScreenshotContentProvider(database: base)
            let original = try await provider.content(id: current.id, applyingCrop: false)
            let crop = try #require(ScreenshotCropRect(x: 0, y: 0, width: 0.5, height: 1))
            let store = ScreenshotWriteStore(database: base)
            let saved = try await store.updateCrop(of: current, to: crop)
            #expect(saved.cropRect == crop)
            let reset = try await store.updateCrop(of: saved, to: nil)
            #expect(reset.cropRect == nil)
            #expect(try await provider.content(id: current.id, applyingCrop: false).data == original.data)
            let workspace = try await WorkspaceStore(database: base).updateWorkspacePath(id: fixture.primaryWorkspaceID, path: nil)
            #expect(workspace?.path == nil)
        }

        @Test(.timeLimit(.minutes(1)), arguments: [ScreenshotVariant.original, .thumbnail])
        func delayedOldCropCannotOverwritePublishedCurrentCrop(variant: ScreenshotVariant) async throws {
            let fixture = try Fixture()
            let base = fixture.manager.dbQueue
            let context = try #require(CGContext(
                data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
            context.setFillColor(CGColor(red: 0, green: 1, blue: 0, alpha: 1))
            context.fill(CGRect(x: 20, y: 0, width: 20, height: 20))
            let image = try #require(context.makeImage())
            let bytes = try #require(ImageEncoder.encodeJPEG(image))
            let firstCrop = try #require(ScreenshotCropRect(x: 0, y: 0, width: 0.5, height: 1))
            let secondCrop = try #require(ScreenshotCropRect(x: 0.5, y: 0, width: 0.5, height: 1))
            var screenshot = try #require(await base.read { try MeetingScreenshotRecord.fetchOne($0, key: fixture.firstScreenshotID) })
            let source = ScreenshotRemoteReference(
                origin: "", accountConnectionId: nil, fileId: screenshot.originalFileId,
                contentHash: ScreenshotRemoteReference.digest(bytes)
            )
            let directory = fixture.databaseURL.deletingLastPathComponent().appending(path: "FileStore")
            let files = try ScreenshotFileStore(directory: directory)
            try files.write(.init(data: bytes, mimeType: "image/jpeg", variant: .original), source: source, required: true)
            screenshot.cropRect = firstCrop
            try await base.write { [screenshot] db in
                try db.execute(sql: "DELETE FROM file_migration_content WHERE fileId = ?", arguments: [screenshot.originalFileId])
                try screenshot.update(db)
                try db.execute(sql: "UPDATE files SET localReference = ?, checksum = ? WHERE id = ?", arguments: [
                    try source.jsonString(), "SHA-256:" + source.contentHash, screenshot.originalFileId,
                ])
            }
            let captured = AsyncStream<Void>.makeStream()
            let release = AsyncStream<Void>.makeStream()
            defer { captured.continuation.finish(); release.continuation.finish() }
            let database = CropSnapshotDatabase(base: base, afterRead: {
                captured.continuation.yield(())
                var events = release.stream.makeAsyncIterator()
                _ = await events.next()
            })
            let oldProvider = ScreenshotContentProvider(database: database, cache: files)
            let delayed = Task {
                defer { captured.continuation.finish() }
                return try await oldProvider.content(id: fixture.firstScreenshotID, variant: variant)
            }
            var events = captured.stream.makeAsyncIterator()
            try #require(await events.next() != nil)
            let current = try #require(await base.read { try MeetingScreenshotRecord.fetchOne($0, key: fixture.firstScreenshotID) })
            _ = try await ScreenshotWriteStore(database: base).updateCrop(of: current, to: secondCrop)
            let provider = ScreenshotContentProvider(database: base, cache: files)
            let currentContent = try await provider.content(id: fixture.firstScreenshotID, variant: variant)
            let document = try SummaryDocument.decode(databaseJSON: fixture.storedDocument(meetingID: fixture.firstMeetingID))
            let request = WorkspaceSummaryExportService.LockedSummaryExportRequest(
                workspaceURL: fixture.primaryWorkspaceURL, workspaceID: fixture.primaryWorkspaceID,
                meetingID: fixture.firstMeetingID, dbQueue: base, document: document,
                summaryFileName: "immutable-crop.md", isAlreadyPersisted: true
            )
            let exported = try #require(await WorkspaceSummaryExportService.exportSummary(request))
            let publishedURL = directory.appending(path: source.displayCacheKey(cropRect: secondCrop))
            let published = try Data(contentsOf: publishedURL)
            #expect(try String(contentsOf: exported.fileURL, encoding: .utf8).contains(source.displayCacheKey(cropRect: secondCrop)))
            release.continuation.yield(())
            await #expect(throws: ScreenshotContentError.deleted) { try await delayed.value }
            #expect(try Data(contentsOf: publishedURL) == published)
            let representation: ScreenshotVariant = variant == .thumbnail ? .thumbnail : .cropped
            #expect(try files.read(source, variant: representation, expectedSourceHash: secondCrop.sourceHash(for: source.contentHash))?.data == currentContent.data)
            let old = try #require(try files.read(source, variant: representation, expectedSourceHash: firstCrop.sourceHash(for: source.contentHash)))
            #expect(old.data != currentContent.data)
            // Publishing the old identity never changes the current identity or the retained original.
            #expect(try files.read(source, variant: .original)?.data == bytes)
        }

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
            let database = CropSnapshotDatabase(base: base, afterRead: {
                _ = try await ScreenshotWriteStore(database: base).updateCrop(of: screenshot, to: crop)
            })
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

        @Test(.timeLimit(.minutes(1)), arguments: [false, true], [false, true])
        func cropMutationCannotCommitBetweenFinalExportCheckAndPublication(resets: Bool, readOnlyRoot: Bool) async throws {
            let fixture = try Fixture()
            let base = fixture.manager.dbQueue
            let crop = try #require(ScreenshotCropRect(x: 0, y: 0, width: 0.5, height: 1))
            let directory = fixture.databaseURL.deletingLastPathComponent().appending(path: "FileStore")
            let files = try ScreenshotFileStore(directory: directory)
            var screenshot = try #require(await base.read { try MeetingScreenshotRecord.fetchOne($0, key: fixture.firstScreenshotID) })
            let source = ScreenshotRemoteReference(
                origin: "", accountConnectionId: nil, fileId: screenshot.originalFileId,
                contentHash: ScreenshotRemoteReference.digest(fixture.imageData)
            )
            try files.write(.init(data: fixture.imageData, mimeType: "image/png", variant: .original), source: source, required: true)
            screenshot.cropRect = resets ? crop : nil
            try await base.write { [screenshot] db in
                try db.execute(sql: "DELETE FROM file_migration_content WHERE fileId = ?", arguments: [screenshot.originalFileId])
                try screenshot.update(db)
                try db.execute(sql: "UPDATE files SET localReference = ?, checksum = ? WHERE id = ?", arguments: [
                    try source.jsonString(), "SHA-256:" + source.contentHash, screenshot.originalFileId,
                ])
            }
            let current = try #require(await base.read { try MeetingScreenshotRecord.fetchOne($0, key: fixture.firstScreenshotID) })
            let document = try SummaryDocument.decode(databaseJSON: fixture.storedDocument(meetingID: fixture.firstMeetingID))
            if readOnlyRoot {
                try DahliaWorkspaceMutationLock.withLock(workspaceURL: fixture.primaryWorkspaceURL, workspaceID: fixture.primaryWorkspaceID) {}
                try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: fixture.primaryWorkspaceURL.path)
                #expect(!FileManager.default.isWritableFile(atPath: fixture.primaryWorkspaceURL.path))
                #expect(FileManager.default.isWritableFile(atPath: fixture.primaryWorkspaceURL.appending(path: "Acme").path))
            }
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fixture.primaryWorkspaceURL.path) }
            let checked = AsyncStream<Void>.makeStream()
            let release = DispatchSemaphore(value: 0)
            defer { release.signal() }
            let database = CropSnapshotDatabase(base: base, afterExportCheck: {
                checked.continuation.yield(())
                #expect(release.wait(timeout: .now() + 10) == .success)
            })
            let request = WorkspaceSummaryExportService.LockedSummaryExportRequest(
                workspaceURL: fixture.primaryWorkspaceURL, workspaceID: fixture.primaryWorkspaceID,
                meetingID: fixture.firstMeetingID, dbQueue: database, document: document,
                summaryFileName: "publication-race.md", isAlreadyPersisted: true
            )
            let exporting = Task(executorPreference: CropExportExecutor()) {
                defer { checked.continuation.finish() }
                return try await WorkspaceSummaryExportService.exportSummary(request)
            }
            let workspaceID = fixture.primaryWorkspaceID
            @concurrent func verifyContention() async throws {
                defer { release.signal() }
                var events = checked.stream.makeAsyncIterator()
                try #require(await events.next() != nil)
                await #expect(throws: DahliaWorkspaceMutationLockError.self) {
                    try await ScreenshotWriteStore(database: base).updateCrop(of: current, to: resets ? nil : crop)
                }
                await #expect(throws: DahliaWorkspaceMutationLockError.self) {
                    try await WorkspaceStore(database: base).updateWorkspacePath(id: workspaceID, path: nil)
                }
                let duringExport = try #require(await base.read { try MeetingScreenshotRecord.fetchOne($0, key: current.id) })
                #expect(duringExport.cropRect == current.cropRect)
            }
            try await verifyContention()
            let result = try #require(await exporting.value)
            let markdown = try String(contentsOf: result.fileURL, encoding: .utf8)
            #expect(markdown.contains(source.displayCacheKey(cropRect: current.cropRect)))
            let saved = try await ScreenshotWriteStore(database: base).updateCrop(of: current, to: resets ? nil : crop)
            #expect(saved.cropRect == (resets ? nil : crop))
            let refreshed = try #require(await WorkspaceSummaryExportService.exportSummary(request))
            #expect(try String(contentsOf: refreshed.fileURL, encoding: .utf8).contains(source.displayCacheKey(cropRect: saved.cropRect)))
            #expect(try files.read(source, variant: .original)?.data == fixture.imageData)
            _ = try await WorkspaceStore(database: base).updateWorkspacePath(id: fixture.primaryWorkspaceID, path: nil)
            await #expect(throws: TextContentError.changed) {
                try await WorkspaceSummaryExportService.exportSummary(request)
            }
        }

        @Test
        func cropSaveRejectsWorkspaceDirectoryChangedAfterItsSnapshot() async throws {
            let fixture = try Fixture()
            let base = fixture.manager.dbQueue
            let workspaceID = fixture.primaryWorkspaceID
            let current = try #require(await base.read { try MeetingScreenshotRecord.fetchOne($0, key: fixture.firstScreenshotID) })
            let database = CropSnapshotDatabase(base: base, afterRead: {
                try await base.write { db in
                    try db.execute(sql: "UPDATE workspaces SET path = NULL WHERE id = ?", arguments: [workspaceID])
                }
            })
            let crop = try #require(ScreenshotCropRect(x: 0, y: 0, width: 0.5, height: 1))
            await #expect(throws: ScreenshotContentError.deleted) {
                try await ScreenshotWriteStore(database: database).updateCrop(of: current, to: crop)
            }
            let unchanged = try #require(await base.read { try MeetingScreenshotRecord.fetchOne($0, key: fixture.firstScreenshotID) })
            #expect(unchanged.cropRect == nil)
            let saved = try await ScreenshotWriteStore(database: base).updateCrop(of: current, to: crop)
            #expect(saved.cropRect == crop)
        }
    }

    /// The blocking test gate must not occupy a cooperative worker needed by the contender.
    private final class CropExportExecutor: TaskExecutor {
        private let queue = DispatchQueue(label: "ScreenshotCropExportTests.export")

        func enqueue(_ job: UnownedJob) {
            let executor = asUnownedTaskExecutor()
            queue.async { job.runSynchronously(on: executor) }
        }
    }

    /// Places a real crop commit immediately after export captures its metadata, without sleeps.
    private final class CropSnapshotDatabase: WriteDatabase {
        let base: any WriteDatabase
        let afterRead: OSAllocatedUnfairLock<(@Sendable () async throws -> Void)?>
        let afterExportCheck: OSAllocatedUnfairLock<(reads: Int, action: (@Sendable () -> Void)?)>
        var writer: any DatabaseWriter { base.writer }

        init(
            base: any WriteDatabase,
            afterRead: (@Sendable () async throws -> Void)? = nil,
            afterExportCheck: (@Sendable () -> Void)? = nil
        ) {
            self.base = base
            self.afterRead = OSAllocatedUnfairLock(initialState: afterRead)
            self.afterExportCheck = OSAllocatedUnfairLock(initialState: (0, afterExportCheck))
        }

        func read<Value>(_ operation: (Database) throws -> Value) throws -> Value {
            let value = try base.read(operation)
            let action = afterExportCheck.withLock { state in
                state.reads += 1
                guard state.reads == 2 else { return Optional<@Sendable () -> Void>.none }
                defer { state.action = nil }
                return state.action
            }
            action?()
            return value
        }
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
