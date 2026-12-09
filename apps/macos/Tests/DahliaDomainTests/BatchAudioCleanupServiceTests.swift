import DahliaFoundation
import Foundation
@testable import DahliaDomain
#if canImport(Testing)
    import Testing

    struct BatchAudioCleanupServiceTests {
        @Test
        func cleanupSurfacesFailureAndAttemptsEveryPlannedFile() throws {
            let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            for name in ["first.caf", "second.caf"] {
                try Data([1]).write(to: root.appending(path: name))
            }
            let files = try BatchAudioCleanupService.planFiles([
                .init(baseURL: root, relativePath: "first.caf"),
                .init(baseURL: root, relativePath: "second.caf"),
            ])
            var attempted: [URL] = []
            #expect(throws: CocoaError(.fileWriteNoPermission)) {
                try BatchAudioCleanupService.discardFiles(files) { url in
                    attempted.append(url)
                    if attempted.count == 1 { throw CocoaError(.fileWriteNoPermission) }
                    try FileManager.default.removeItem(at: url)
                }
            }
            #expect(attempted == files.map(\.url))
            try BatchAudioCleanupService.discardFiles(files)
            #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
        }

        @Test
        func planningPreservesOriginalsAndNestedCleanupIsIdempotent() throws {
            let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let archive = root.appending(path: "archive")
            try FileManager.default.createDirectory(at: archive, withIntermediateDirectories: true)
            let nested = archive.appending(path: "sources")
            try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
            let file = nested.appending(path: "audio.caf")
            let bytes = Data([1, 2, 3])
            try bytes.write(to: file)
            let files = try BatchAudioCleanupService.planFiles([.init(baseURL: root, relativePath: "archive")])
            #expect(files.map(\.url.lastPathComponent) == ["audio.caf", "sources", "archive"])
            #expect(try Data(contentsOf: file) == bytes)
            #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["archive"])
            try BatchAudioCleanupService.discardFiles(files)
            try BatchAudioCleanupService.discardFiles(files)
            #expect(!FileManager.default.fileExists(atPath: archive.path))
        }

        @Test
        func unlinkNeverRecursivelyDeletesADirectorySwappedInAfterValidation() throws {
            let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let file = root.appending(path: "audio.caf")
            let bytes = Data([1, 2, 3])
            try bytes.write(to: file)
            let files = try BatchAudioCleanupService.planFiles([.init(baseURL: root, relativePath: "audio.caf")])
            let added = file.appending(path: "keep.caf")
            #expect(throws: (any Error).self) {
                try BatchAudioCleanupService.discardFiles(files) { url in
                    try FileManager.default.removeItem(at: url)
                    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                    try bytes.write(to: added)
                    try BatchAudioCleanupService.unlinkFile(url)
                }
            }
            #expect(try Data(contentsOf: added) == bytes)
        }

        @Test
        func archiveCleanupDoesNotFollowSymbolicLinks() throws {
            let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let archive = root.appending(path: "archive")
            let retained = root.appending(path: "retained")
            try FileManager.default.createDirectory(at: archive, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: retained, withIntermediateDirectories: true)
            let bytes = Data([1, 2, 3])
            let original = retained.appending(path: "keep.m4a")
            try bytes.write(to: original)
            let link = archive.appending(path: "link")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: retained)
            let files = try BatchAudioCleanupService.planFiles([.init(baseURL: root, relativePath: "archive")])
            #expect(files.map(\.url.lastPathComponent) == ["link", "archive"])
            try BatchAudioCleanupService.discardFiles(files)
            #expect(try Data(contentsOf: original) == bytes)
            #expect(!FileManager.default.fileExists(atPath: archive.path))
        }

    }
#endif
