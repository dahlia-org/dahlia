#if canImport(Testing)
    import DahliaFoundation
    import DahliaStorage
    import Foundation
    import GRDB
    import Testing

    struct ScreenshotFileStoreTests {
        @Test
        func exactCropIdentityDistinguishesPixelBoundaries() throws {
            let firstCrop = try #require(ScreenshotCropRect(x: 0.1000499, y: 0, width: 0.2, height: 1))
            let secondCrop = try #require(ScreenshotCropRect(x: 0.1000501, y: 0, width: 0.2, height: 1))
            #expect(String(format: "%.6f", firstCrop.x) == String(format: "%.6f", secondCrop.x))
            #expect(firstCrop.pixelRect(in: CGSize(width: 10000, height: 100)) != secondCrop.pixelRect(in: CGSize(width: 10000, height: 100)))
            #expect(firstCrop.cacheKey != secondCrop.cacheKey)
            let source = ScreenshotRemoteReference(origin: "", accountConnectionId: nil, fileId: .v7(), contentHash: "original")
            #expect(source.displayCacheKey(cropRect: firstCrop) != source.displayCacheKey(cropRect: secondCrop))
            let zero = try #require(ScreenshotCropRect(x: 0, y: 0, width: 0.2, height: 1))
            let negativeZero = try #require(ScreenshotCropRect(x: -0.0, y: 0, width: 0.2, height: 1))
            #expect(zero.cacheKey == negativeZero.cacheKey)
        }

        @Test
        func concurrentDerivedWritersAdoptThePublishedBytes() async throws {
            let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let first = try ScreenshotFileStore(directory: directory)
            let second = try ScreenshotFileStore(directory: directory)
            let source = ScreenshotRemoteReference(origin: "", accountConnectionId: nil, fileId: .v7(), contentHash: "original")
            let candidates = [Data(repeating: 1, count: 8192), Data(repeating: 2, count: 16384)]
            try await withThrowingTaskGroup(of: Void.self) { group in
                for i in 0 ..< 20 {
                    group.addTask {
                        try (i.isMultiple(of: 2) ? first : second).write(
                            .init(data: candidates[i % 2], mimeType: "image/webp", variant: .cropped),
                            source: source, sourceHash: "same-input"
                        )
                    }
                }
                try await group.waitForAll()
            }
            let adopted = try #require(try first.read(source, variant: .cropped, expectedSourceHash: "same-input"))
            #expect(candidates.contains(adopted.data))
            #expect(try second.read(source, variant: .cropped, expectedSourceHash: "same-input")?.data == adopted.data)
            let folder = directory.appending(path: source.cacheKey(variant: .cropped, sourceHash: "same-input")).deletingLastPathComponent()
            #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["cropped.webp"])
        }

        @Test(arguments: [ScreenshotVariant.original, .thumbnail])
        func failedDeletionKeepsAllRepresentations(variant: ScreenshotVariant) throws {
            let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let files = try ScreenshotFileStore(directory: directory)
            let bytes = Data([1, 2, 3])
            let source = ScreenshotRemoteReference(
                origin: "",
                accountConnectionId: nil,
                fileId: .v7(),
                contentHash: ScreenshotRemoteReference.digest(bytes)
            )
            for representation in [ScreenshotVariant.original, .thumbnail] {
                try files.write(ScreenshotContent(data: bytes, mimeType: "image/png", variant: representation), source: source)
            }
            for hash in ["crop-a", "crop-b"] {
                for representation in [ScreenshotVariant.cropped, .thumbnail] {
                    try files.write(.init(data: bytes, mimeType: "image/webp", variant: representation), source: source, sourceHash: hash)
                }
            }
            let legacy = directory.appending(path: source.cacheDirectoryKey + "/variants/v1/cropped.webp")
            try FileManager.default.createDirectory(at: legacy.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: legacy)
            let database = try DatabaseQueue(path: directory.appending(path: "index.sqlite").path)
            try database.write { db in
                try db.execute(sql: """
                CREATE TRIGGER reject_delete BEFORE DELETE ON images WHEN OLD.variant = '\(variant.rawValue)'
                BEGIN SELECT RAISE(ABORT, 'injected'); END
                """)
            }
            #expect(throws: DatabaseError.self) { try files.remove(source) }
            for representation in [ScreenshotVariant.original, .thumbnail] {
                #expect(try files.read(source, variant: representation)?.data == bytes)
            }
            for hash in ["crop-a", "crop-b"] {
                for representation in [ScreenshotVariant.cropped, .thumbnail] {
                    #expect(try files.read(source, variant: representation, expectedSourceHash: hash)?.data == bytes)
                }
            }
            #expect(try Data(contentsOf: legacy) == bytes)
            try database.write { try $0.execute(sql: "DROP TRIGGER reject_delete") }
            try files.remove(source)
            #expect(try files.read(source, variant: .original) == nil)
            #expect(!FileManager.default.fileExists(atPath: directory.appending(path: source.cacheKey(variant: .original)).path))
            #expect(!FileManager.default.fileExists(atPath: legacy.path))
            #expect(try database.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM images") } == 0)
        }

        @Test
        func readOnlyHelperAndWriterShareAnExistingIndex() async throws {
            let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            // Start from the released DELETE-mode schema, including existing content.
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let path = directory.appending(path: "index.sqlite").path
            do {
                let database = try DatabaseQueue(path: path)
                try await database.write { db in
                    try db.execute(sql: """
                    CREATE TABLE images (
                        key TEXT PRIMARY KEY, mimeType TEXT NOT NULL, variant TEXT NOT NULL,
                        byteCount INTEGER NOT NULL, digest TEXT NOT NULL, accessedAt REAL NOT NULL, sourceHash TEXT
                    );
                    INSERT INTO images VALUES ('retained', 'image/png', 'original', 0, '', 0, NULL);
                    """)
                }
                #expect(try await database.read { try String.fetchOne($0, sql: "PRAGMA journal_mode") } == "delete")
            }
            let writer = try ScreenshotFileStore(directory: directory)
            let index = try DatabaseQueue(path: path)
            #expect(try await index.read { try String.fetchOne($0, sql: "PRAGMA journal_mode") } == "wal")
            #expect(try await index.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM images WHERE key = 'retained'") } == 1)
            let bytes = Data([1, 2, 3])
            let source = ScreenshotRemoteReference(
                origin: "",
                accountConnectionId: nil,
                fileId: .v7(),
                contentHash: ScreenshotRemoteReference.digest(bytes)
            )
            try writer.write(ScreenshotContent(data: bytes, mimeType: "image/png", variant: .original), source: source)
            let reader = try ScreenshotFileStore(directory: directory, readOnly: true)
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask {
                    for _ in 0 ..< 100 {
                        let content = try reader.read(source, variant: .original)
                        #expect(content?.data == bytes)
                    }
                }
                group.addTask {
                    for _ in 0 ..< 100 {
                        try writer.touch(source)
                    }
                }
                try await group.waitForAll()
            }
            let helper = Process()
            helper.executableURL = URL(filePath: "/usr/bin/sqlite3")
            helper.arguments = ["-readonly", path, "SELECT COUNT(*) FROM images"]
            let output = Pipe()
            helper.standardOutput = output
            try helper.run()
            helper.waitUntilExit()
            #expect(helper.terminationStatus == 0)
            #expect(String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) == "2")
        }

    }
#endif
