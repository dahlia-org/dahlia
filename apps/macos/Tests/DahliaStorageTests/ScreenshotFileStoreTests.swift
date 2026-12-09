#if canImport(Testing)
    import DahliaFoundation
    import DahliaStorage
    import Foundation
    import GRDB
    import Testing

    struct ScreenshotFileStoreTests {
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
            try database.write { try $0.execute(sql: "DROP TRIGGER reject_delete") }
            try files.remove(source)
            #expect(try files.read(source, variant: .original) == nil)
            #expect(!FileManager.default.fileExists(atPath: directory.appending(path: source.cacheKey(variant: .original)).path))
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
