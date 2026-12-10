import DahliaStorage
@testable import DahliaAI
#if canImport(Testing)
    import CoreGraphics
    import DahliaFoundation
    import Foundation
    import GRDB
    import Synchronization
    import Testing
    @testable import DahliaDomain

    @MainActor
    struct ScreenshotContentTests {

        @Test(arguments: [nil, "", " \n\t"] as [String?])
        func absentRemoteAnalysisIsTerminalWithoutDiscardingText(caption: String?) {
            let pending = ScreenshotOCRState.remote(ocrText: "OCR", caption: caption, state: .ready)
            #expect(pending.isTerminal)
            #expect(pending.limitingRemoteWait(to: .seconds(299)) == pending)
            let timedOut = pending.limitingRemoteWait(to: .seconds(300))
            #expect(timedOut == pending)
            #expect(timedOut.isTerminal)
            let complete = ScreenshotOCRState.remote(ocrText: "", caption: "Caption", state: .ready)
            #expect(complete.isTerminal)
            #expect(complete.limitingRemoteWait(to: .seconds(300)) == complete)
            #expect(ScreenshotOCRState.processing.limitingRemoteWait(to: .seconds(300)) == .processing)
        }

        @Test(arguments: [false, true])
        func cachedThumbnailsFollowTheOriginalChecksum(readOnly: Bool) throws {
            let fixture = try ScreenshotContentFixture()
            let root = temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: root) }
            let cache = try ScreenshotFileStore(directory: root)
            let replacement = ScreenshotRemoteReference(
                origin: fixture.source.origin,
                accountConnectionId: nil,
                fileId: fixture.screenshotId,
                contentHash: ScreenshotRemoteReference.digest(Data([2]))
            )
            try cache.write(ScreenshotContent(data: fixture.bytes, mimeType: "image/png", variant: .original), source: fixture.source)
            try cache.write(ScreenshotContent(data: Data([1]), mimeType: "image/webp", variant: .thumbnail), source: fixture.source)
            let reopened = try ScreenshotFileStore(directory: root, readOnly: readOnly)
            #expect(try reopened.read(replacement, variant: .thumbnail) == nil)
            #expect(try reopened.read(fixture.source, variant: .thumbnail)?.data == Data([1]))
            try cache.write(ScreenshotContent(data: Data([3]), mimeType: "image/webp", variant: .thumbnail), source: replacement)
            #expect(try reopened.read(fixture.source, variant: .thumbnail)?.data == Data([1]))
            #expect(try reopened.read(replacement, variant: .thumbnail)?.data == Data([3]))
            #expect(try reopened.read(fixture.source, variant: .original)?.data == fixture.bytes)
        }

        @Test
        func cacheIndexUpgradePreservesOriginalsAndRefetchesUnboundThumbnails() throws {
            let fixture = try ScreenshotContentFixture()
            let root = temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: root) }
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let index = try DatabaseQueue(path: root.appending(path: "index.sqlite").path)
            try index.write { db in
                try db
                    .execute(
                        sql: "CREATE TABLE images (key TEXT PRIMARY KEY, mimeType TEXT NOT NULL, variant TEXT NOT NULL, byteCount INTEGER NOT NULL, digest TEXT NOT NULL, accessedAt REAL NOT NULL)"
                    )
                for variant in [ScreenshotVariant.original, .thumbnail] {
                    let key = fixture.source.cacheKey(variant: variant)
                    let file = root.appending(path: key)
                    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try fixture.bytes.write(to: file)
                    try db.execute(
                        sql: "INSERT INTO images VALUES (?, 'image/png', ?, ?, ?, 0)",
                        arguments: [key, variant.rawValue, fixture.bytes.count, fixture.source.contentHash]
                    )
                }
            }
            try index.close()
            let helper = try ScreenshotFileStore(directory: root, readOnly: true)
            #expect(try helper.read(fixture.source, variant: .original)?.data == fixture.bytes)
            #expect(try helper.read(fixture.source, variant: .thumbnail) == nil)
            let upgraded = try ScreenshotFileStore(directory: root)
            #expect(try upgraded.read(fixture.source, variant: .original)?.data == fixture.bytes)
            #expect(try upgraded.read(fixture.source, variant: .thumbnail) == nil)
            try upgraded.write(ScreenshotContent(data: fixture.bytes, mimeType: "image/png", variant: .thumbnail), source: fixture.source)
            #expect(try upgraded.read(fixture.source, variant: .thumbnail)?.data == fixture.bytes)
        }

        @Test
        func preservesOriginalOnDiskWhileTransparentlyCroppingAndInvalidatingOnCropUpdate() async throws {
            let root = temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: root) }
            let database = try AppDatabaseManager(path: ":memory:")
            let files = try ScreenshotFileStore(directory: root)
            let provider = ScreenshotContentProvider(database: database.dbQueue, cache: files)
            let workspaceID = UUID.v7()
            let meetingID = UUID.v7()
            let screenshotID = UUID.v7()
            let now = Date.now
            try await database.dbQueue.write { db in
                try WorkspaceRecord(id: workspaceID, path: nil, name: "W", createdAt: now, lastOpenedAt: now).insert(db)
                try MeetingRecord(id: meetingID, workspaceId: workspaceID, name: "M", createdAt: now, updatedAt: now).insert(db)
            }

            let originalBytes = try makeQuadrantImageBytes(width: 400, height: 200)
            // Top-right quadrant: x in [0.5, 1.0), y in [0.0, 0.5) -> pure green in top-left origin.
            let initialCrop = try #require(ScreenshotCropRect(x: 0.5, y: 0.0, width: 0.5, height: 0.5))
            let record = MeetingScreenshotRecord(
                id: screenshotID,
                meetingId: meetingID,
                capturedAt: now,
                imageData: originalBytes,
                mimeType: "image/webp",
                contentHash: ScreenshotRemoteReference.digest(originalBytes),
                contentLength: originalBytes.count,
                pixelWidth: 400,
                pixelHeight: 200,
                cropRect: initialCrop
            )
            try await provider.persistCapture(record, dbQueue: database.dbQueue)

            // Stored original on disk and raw fileContent remain uncropped.
            let rawOriginal = try await provider.fileContent(id: screenshotID, dbQueue: database.dbQueue, recordAccess: false)
            #expect(rawOriginal.data == originalBytes)
            let rawSize = try #require(ImageEncoder.pixelSize(of: rawOriginal.data))
            #expect(rawSize.width == 400 && rawSize.height == 200)

            // Transparent usage APIs return the cropped top-right (green) quadrant.
            let cropped = try await provider.content(id: screenshotID, variant: .original, dbQueue: database.dbQueue)
            let croppedSize = try #require(ImageEncoder.pixelSize(of: cropped.data))
            #expect(croppedSize.width == 200 && croppedSize.height == 100)
            let croppedCenter = try centerRGB(of: cropped.data)
            #expect(croppedCenter.green > 200 && croppedCenter.red < 50 && croppedCenter.blue < 50)

            let thumbnail = try await provider.content(id: screenshotID, variant: .thumbnail, dbQueue: database.dbQueue)
            let thumbnailSize = try #require(ImageEncoder.pixelSize(of: thumbnail.data))
            #expect(thumbnailSize.width == 200 && thumbnailSize.height == 100)
            let thumbCenter = try centerRGB(of: thumbnail.data)
            #expect(thumbCenter.green > 200 && thumbCenter.red < 50 && thumbCenter.blue < 50)

            let storedRecord = try #require(await database.dbQueue.read { try MeetingScreenshotRecord.fetchOne($0, key: screenshotID) })
            let resolved = try await provider.resolved(storedRecord, dbQueue: database.dbQueue)
            let resolvedData = try #require(resolved.imageData)
            let resolvedSize = try #require(ImageEncoder.pixelSize(of: resolvedData))
            #expect(resolvedSize.width == 200 && resolvedSize.height == 100)

            // Updating crop coordinates to bottom-left (blue) invalidates cached variants and re-crops from original.
            let updatedCrop = try #require(ScreenshotCropRect(x: 0.0, y: 0.5, width: 0.5, height: 0.5))
            try await database.dbQueue.write { db in
                var file = try #require(try FileRecord.fetchOne(db, key: screenshotID))
                file.metadata.cropRect = updatedCrop
                try file.update(db)
            }
            let recropped = try await provider.content(id: screenshotID, variant: .original, dbQueue: database.dbQueue)
            let recroppedSize = try #require(ImageEncoder.pixelSize(of: recropped.data))
            #expect(recroppedSize.width == 200 && recroppedSize.height == 100)
            let recroppedCenter = try centerRGB(of: recropped.data)
            #expect(recroppedCenter.blue > 200 && recroppedCenter.red < 50 && recroppedCenter.green < 50)

            let recroppedThumb = try await provider.content(id: screenshotID, variant: .thumbnail, dbQueue: database.dbQueue)
            let recroppedThumbCenter = try centerRGB(of: recroppedThumb.data)
            #expect(recroppedThumbCenter.blue > 200 && recroppedThumbCenter.red < 50 && recroppedThumbCenter.green < 50)

            // Clearing cropRect restores the uncropped original.
            try await database.dbQueue.write { db in
                var file = try #require(try FileRecord.fetchOne(db, key: screenshotID))
                file.metadata.cropRect = nil
                try file.update(db)
            }
            let uncropped = try await provider.content(id: screenshotID, variant: .original, dbQueue: database.dbQueue)
            #expect(uncropped.data == originalBytes)

            // Deleting the file removes original, thumbnail, and cropped variants.
            let source = try #require(storedRecord.localSource)
            try files.remove(source)
            #expect(try files.read(source, variant: .original) == nil)
            #expect(try files.read(source, variant: .thumbnail) == nil)
            #expect(try files.read(source, variant: .cropped) == nil)
        }

        /// Draws 4 quadrants in visual (top-left origin) order: red top-left, green top-right, blue bottom-left, yellow bottom-right.
        private func makeQuadrantImageBytes(width: Int, height: Int) throws -> Data {
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            let context = try #require(CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            let halfW = width / 2
            let halfH = height / 2
            // CGContext origin is bottom-left.
            context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
            context.fill(CGRect(x: 0, y: halfH, width: halfW, height: halfH))
            context.setFillColor(red: 0, green: 1, blue: 0, alpha: 1)
            context.fill(CGRect(x: halfW, y: halfH, width: halfW, height: halfH))
            context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: halfW, height: halfH))
            context.setFillColor(red: 1, green: 1, blue: 0, alpha: 1)
            context.fill(CGRect(x: halfW, y: 0, width: halfW, height: halfH))
            let image = try #require(context.makeImage())
            return try #require(ImageEncoder.encode(image))
        }

        private func centerRGB(of data: Data) throws -> (red: UInt8, green: UInt8, blue: UInt8) {
            let image = try #require(CGImageDecoder.decode(data))
            var pixel = [UInt8](repeating: 0, count: 4)
            let context = try #require(CGContext(
                data: &pixel,
                width: 1,
                height: 1,
                bitsPerComponent: 8,
                bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.draw(image, in: CGRect(x: -image.width / 2, y: -image.height / 2, width: image.width, height: image.height))
            return (pixel[0], pixel[1], pixel[2])
        }

        private func temporaryDirectory() -> URL {
            FileManager.default.temporaryDirectory.appending(path: "screenshot-content-\(UUID().uuidString)")
        }

    }

    private enum ImageRequestContext {
        @TaskLocal static var kind = ""
    }

    private actor ImageRequestGate {
        nonisolated let events: AsyncStream<String>
        private let continuation: AsyncStream<String>.Continuation
        private var waiting: [CheckedContinuation<Void, Never>] = []

        init() {
            (events, continuation) = AsyncStream.makeStream(of: String.self)
        }

        func enter(_ kind: String) async {
            await withCheckedContinuation { waiter in
                waiting.append(waiter)
                continuation.yield(kind)
            }
        }

        func releaseAll() {
            let current = waiting
            waiting.removeAll()
            current.forEach { $0.resume() }
        }
    }

    private struct ScreenshotContentFixture: Sendable {
        let dbQueue: any WriteDatabase
        let workspaceId = UUID.v7()
        let meetingId = UUID.v7()
        let screenshotId = UUID.v7()
        let bytes = Data([1, 2, 3, 4, 5, 6])
        let source: ScreenshotRemoteReference

        init(dbQueue: (any WriteDatabase)? = nil) throws {
            self.dbQueue = try dbQueue ?? AppDatabaseManager(path: ":memory:").dbQueue
            source = ScreenshotRemoteReference(
                origin: "",
                accountConnectionId: nil,
                fileId: screenshotId,
                contentHash: ScreenshotRemoteReference.digest(bytes)
            )
            let workspace = WorkspaceRecord(id: workspaceId, path: nil, name: "Workspace", createdAt: .now, lastOpenedAt: .now)
            let meeting = MeetingRecord(id: meetingId, workspaceId: workspaceId, projectId: nil, name: "Meeting", createdAt: .now, updatedAt: .now)
            try self.dbQueue.write { db in
                try workspace.insert(db)
                try meeting.insert(db)
                try MeetingScreenshotRecord(
                    id: screenshotId,
                    meetingId: meetingId,
                    capturedAt: .now,
                    imageData: bytes,
                    mimeType: "image/png",
                    ocrText: "durable OCR",
                    caption: "durable caption",
                    remoteReference: source.jsonString()
                ).insertLegacyForTesting(db)
            }
        }

        func storedBytes() async throws -> Data? {
            try await dbQueue.read { try MeetingScreenshotRecord.fetchOne($0, key: screenshotId)?.imageData }
        }
    }

#endif
