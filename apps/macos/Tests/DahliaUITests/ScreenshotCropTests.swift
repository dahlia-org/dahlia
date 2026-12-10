import AppKit
import CoreGraphics
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB
import SwiftUI
import Testing
@testable import DahliaDomain
@testable import DahliaUI

struct ScreenshotCropTests {
    @Test
    func resizingAndMovingStayInsideTheOriginal() throws {
        let initial = CGRect(x: 0.2, y: 0.3, width: 0.6, height: 0.5)
        let minimum = CGSize(width: 0.01, height: 0.02)
        let moved = ScreenshotCropGeometry.adjusted(initial, by: CGSize(width: 2, height: -2), handle: .move, minimum: minimum)
        #expect(abs(moved.minX - 0.4) < 0.000001)
        #expect(moved.minY == 0)
        #expect(moved.size == initial.size)
        for handle in ScreenshotCropGeometry.Handle.allCases where handle != .move {
            for delta in [CGSize(width: -2, height: -2), CGSize(width: 2, height: 2)] {
                let rect = ScreenshotCropGeometry.adjusted(initial, by: delta, handle: handle, minimum: minimum)
                #expect(rect.minX >= 0 && rect.minY >= 0 && rect.maxX <= 1 && rect.maxY <= 1)
                #expect(rect.width + 1e-6 >= minimum.width && rect.height + 1e-6 >= minimum.height)
            }
        }
        let crop = try #require(ScreenshotCropRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4))
        #expect(ScreenshotCropGeometry.rect(for: crop) == CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4))
        #expect(ScreenshotCropGeometry.rect(for: nil) == ScreenshotCropGeometry.fullFrame)
    }

    @MainActor
    @Test
    func canvasShowsOriginalWithOnlyTheOutsideDimmed() throws {
        let context = try #require(CGContext(
            data: nil, width: 800, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 800, height: 400))
        let original = try #require(context.makeImage())
        let canvas = ScreenshotCropCanvas(
            image: original, size: CGSize(width: 800, height: 400),
            selection: .constant(CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)), isSaving: false
        )
        let rendered = try #require(ImageRenderer(content: canvas).cgImage)
        let bitmap = NSBitmapImageRep(cgImage: rendered)
        let inside = try #require(bitmap.colorAt(x: 400, y: 200)?.usingColorSpace(.deviceRGB))
        let outside = try #require(bitmap.colorAt(x: 40, y: 40)?.usingColorSpace(.deviceRGB))
        #expect(inside.redComponent > 0.9)
        #expect(outside.redComponent < 0.5)
        #expect(rendered.width == 800 && rendered.height == 400)
        if let path = ProcessInfo.processInfo.environment["DAHLIA_CROP_RENDER_PATH"] {
            try bitmap.representation(using: .png, properties: [:])?.write(to: URL(filePath: path))
        }
    }

    @Test
    func savedCropPreservesOriginalAndRejectsStaleAnalysisAndEdits() async throws {
        let database = try AppDatabaseManager(path: ":memory:")
        let directory = FileManager.default.temporaryDirectory.appending(path: "crop-test-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let files = try ScreenshotFileStore(directory: directory)
        let provider = ScreenshotContentProvider(database: database.dbQueue, cache: files)
        let workspaceID = UUID.v7(), meetingID = UUID.v7(), screenshotID = UUID.v7()
        try await database.dbQueue.write { db in
            try WorkspaceRecord(id: workspaceID, path: nil, name: "W", createdAt: .now, lastOpenedAt: .now).insert(db)
            try MeetingRecord(id: meetingID, workspaceId: workspaceID, name: "M", createdAt: .now, updatedAt: .now).insert(db)
            try db.execute(sql: "UPDATE search_index_state SET phase = 'ready' WHERE indexKind = 'fts'")
        }
        let context = try #require(CGContext(
            data: nil, width: 400, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let image = try #require(context.makeImage())
        let bytes = try #require(ImageEncoder.encodeJPEG(image))
        try await provider.persistCapture(.init(
            id: screenshotID, meetingId: meetingID, capturedAt: .now, imageData: bytes,
            mimeType: "image/jpeg", contentHash: ScreenshotRemoteReference.digest(bytes), contentLength: bytes.count,
            pixelWidth: 400, pixelHeight: 200
        ), dbQueue: database.dbQueue)
        try await database.dbQueue.write { db in
            try db.execute(sql: "DELETE FROM jobs_background WHERE targetKind != 'screenshotAnalysis'")
        }
        let search = SearchIndexStore(database: database.dbQueue)
        let jobs = try #require(try await search.claimNextJobs())
        let oldJob = try #require(jobs.first { $0.targetID == screenshotID })
        let record = try #require(try await database.dbQueue.read { try MeetingScreenshotRecord.fetchOne($0, key: screenshotID) })
        let store = ScreenshotWriteStore(database: database.dbQueue)
        let crop = try #require(ScreenshotCropRect(x: 0.5, y: 0, width: 0.5, height: 0.5))
        let updated = try await store.updateCrop(of: record, to: crop)
        #expect(updated.cropRect == crop)
        let display = try await provider.content(id: screenshotID)
        let size = try #require(ImageEncoder.pixelSize(of: display.data))
        #expect(size.width == 200 && size.height == 100)
        #expect(try await provider.content(id: screenshotID, applyingCrop: false).data == bytes)
        // An old analysis that finishes after saving cannot repopulate text or consume the replacement job.
        try await search.storeScreenshotAnalyses([
            .init(screenshotID: screenshotID, ocrText: "Old text", caption: "Old caption"),
        ], generation: 1, job: oldJob)
        try await search.complete([oldJob])
        let (ocr, remainingJobs) = try await database.dbQueue.read { db in
            try (
                MeetingScreenshotRecord.fetchOne(db, key: screenshotID)?.ocrText,
                Int.fetchOne(
                    db,
                    sql: "SELECT COUNT(*) FROM jobs_background WHERE targetKind = 'screenshotAnalysis' AND targetKey = ?",
                    arguments: [screenshotID]
                )
            )
        }
        #expect(ocr == nil)
        #expect(remainingJobs == 1)
        await #expect(throws: (any Error).self) { try await store.updateCrop(of: record, to: nil) }
        let reset = try await store.updateCrop(of: updated, to: nil)
        #expect(reset.cropRect == nil)
        #expect(try await provider.content(id: screenshotID).data == bytes)
        try await database.dbQueue.write { db in
            try db.execute(sql: "DELETE FROM meeting_attachments WHERE id = ?", arguments: [screenshotID])
        }
        await #expect(throws: (any Error).self) { try await store.updateCrop(of: reset, to: crop) }
    }
}
