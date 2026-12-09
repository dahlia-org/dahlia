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
        func planningLeavesOriginalFilesAndDirectoriesUntouched() throws {
            let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let archive = root.appending(path: "archive")
            try FileManager.default.createDirectory(at: archive, withIntermediateDirectories: true)
            let file = archive.appending(path: "audio.caf")
            let bytes = Data([1, 2, 3])
            try bytes.write(to: file)
            let files = try BatchAudioCleanupService.planFiles([.init(baseURL: root, relativePath: "archive")])
            #expect(files.map(\.url.path) == [archive.path])
            #expect(try Data(contentsOf: file) == bytes)
            #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["archive"])
        }
    }
#endif
