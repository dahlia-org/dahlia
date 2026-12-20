#if canImport(Testing)
    import DahliaFoundation
    import Foundation
    import Testing
    @testable import DahliaAI

    struct AgentPackageArchiveTests {
        @Test(arguments: ["pax", "ustar", "gnutar"])
        func standardTarToolsReadExportsAndCreateImportableArchives(format: String) throws {
            var package = try #require(try AgentPackage.bundled().first { $0.definition.id == "account-analyst" })
            package.files["views/" + String(repeating: "folder", count: 12) + "/sample.bin"] = Data([0, 255, 128])
            try withDirectory { root in
                let archive = root.appending(path: "export.tar.gz")
                try package.write(to: archive)
                let folder = root.appending(path: "Account Analyst")
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
                try runTar(["-xzf", archive.path, "-C", folder.path])
                #expect(FileManager.default.fileExists(atPath: folder.appending(path: "agent.json").path))
                #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "dahlia-agent.json").path))
                #expect(try AgentPackage.read(folder) == package)

                try Data("Finder metadata".utf8).write(to: folder.appending(path: ".DS_Store"))
                let wrapped = root.appending(path: "wrapped.tar.gz")
                try runTar(["--format", format, "-czf", wrapped.path, "-C", root.path, folder.lastPathComponent])
                #expect(try AgentPackage.read(wrapped) == package)
                let flat = root.appending(path: "flat.tar.gz")
                try runTar(["--format", format, "-czf", flat.path, "-C", folder.path, "."])
                #expect(try AgentPackage.read(flat) == package)
            }
        }

        @Test func longPathsAndBinaryFilesRoundTrip() throws {
            var package = try #require(try AgentPackage.bundled().first)
            let path = "views/" + (0 ..< 10).map { "long-folder-name-number-\($0)" }.joined(separator: "/") + "/sample.bin"
            package.files[path] = Data([0, 255, 128])
            package.files["views/agent.json"] = Data("{\"displayData\":true}".utf8)
            try withDirectory { root in
                let archive = root.appending(path: "long.tar.gz")
                try package.write(to: archive)
                #expect(try AgentPackage.read(archive) == package)
                let folder = root.appending(path: "extracted")
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
                try runTar(["-xzf", archive.path, "-C", folder.path])
                #expect(FileManager.default.fileExists(atPath: folder.appending(path: "agent.json").path))
                #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "dahlia-agent.json").path))
                #expect(try AgentPackage.read(folder) == package)
                let standard = root.appending(path: "standard.tar.gz")
                try runTar(["--format", "pax", "-czf", standard.path, "-C", folder.path, "."])
                #expect(try AgentPackage.read(standard) == package)
            }
        }

        @Test(arguments: ["../outside", "/outside", "views/../outside", "views/.env", "work/secret.md"])
        func unsafeArchivePathsAreRejected(_ path: String) throws {
            let package = try #require(try AgentPackage.bundled().first)
            try withArchive(entries(for: package) + [(path, Data("private".utf8))]) { url in
                #expect(throws: (any Error).self) { try AgentPackage.read(url) }
            }
        }

        @Test(arguments: [false, true])
        func oldManifestNameIsRejected(wrapped: Bool) throws {
            let package = try #require(try AgentPackage.bundled().first)
            let prefix = wrapped ? "Wrapped/" : ""
            let entries = try entries(for: package).map { (prefix + ($0.0 == "agent.json" ? "dahlia-agent.json" : $0.0), $0.1) }
            try withArchive(entries) { url in
                #expect(throws: Error.self) { try AgentPackage.read(url) }
            }
        }

        @Test func duplicateArchiveEntriesAreRejected() throws {
            let package = try #require(try AgentPackage.bundled().first)
            try withArchive(entries(for: package) + [("SOUL.md", Data("Second instruction".utf8))]) { url in
                #expect(throws: (any Error).self) { try AgentPackage.read(url) }
            }
        }

        @Test(arguments: [false, true])
        func symbolicAndHardLinksAreRejected(hardLink: Bool) throws {
            let package = try #require(try AgentPackage.bundled().first)
            try withDirectory { root in
                let source = root.appending(path: "source")
                try FileManager.default.createDirectory(at: source, withIntermediateDirectories: false)
                for (path, data) in try entries(for: package) {
                    let url = source.appending(path: path)
                    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try data.write(to: url)
                }
                let link = source.appending(path: "link")
                if hardLink {
                    try FileManager.default.linkItem(at: source.appending(path: "SOUL.md"), to: link)
                } else {
                    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: source.appending(path: "SOUL.md"))
                }
                let archive = root.appending(path: "links.tar.gz")
                try runTar(["-czf", archive.path, "-C", source.path, "."])
                #expect(throws: (any Error).self) { try AgentPackage.read(archive) }
            }
        }

        @Test func oversizedArchiveEntryIsRejectedBeforeImport() throws {
            let package = try #require(try AgentPackage.bundled().first)
            try withArchive(entries(for: package) + [("views/large.bin", Data(count: 4_194_305))]) { url in
                #expect(throws: (any Error).self) { try AgentPackage.read(url) }
            }
        }

        @Test(arguments: [0, 1, 8])
        func corruptedOrTruncatedGzipIsRejected(removed: Int) throws {
            let package = try #require(try AgentPackage.bundled().first)
            try withArchive(entries(for: package)) { url in
                var data = try Data(contentsOf: url)
                if removed == 0 { data[data.count - 8] ^= 1 } else { data.removeLast(removed) }
                try data.write(to: url)
                #expect(throws: (any Error).self) { try AgentPackage.read(url) }
            }
        }

        @Test func expandedArchiveTotalIsBoundedEvenWhenEachFileFits() throws {
            let package = try #require(try AgentPackage.bundled().first)
            let data = Data(count: 3_500_000)
            try withArchive(entries(for: package) + (0 ..< 5).map { ("views/\($0).bin", data) }) { url in
                #expect(throws: (any Error).self) { try AgentPackage.read(url) }
            }
        }

        @Test(arguments: [false, true])
        func finderResourceMetadataDoesNotBecomeAgentFiles(wrapped: Bool) throws {
            let package = try #require(try AgentPackage.bundled().first)
            let entries = try entries(for: package) + [
                ("__MACOSX/._SOUL.md", Data("Finder metadata".utf8)),
                ("__MACOSX/resource", Data("Finder metadata".utf8)),
                ("._SOUL.md", Data("Finder metadata".utf8)),
                (".DS_Store", Data("Finder metadata".utf8)),
            ]
            try withArchive(entries.map { (wrapped ? "Wrapped/" + $0.0 : $0.0, $0.1) }) { url in
                let imported = try AgentPackage.read(url)
                #expect(imported == package)
            }
        }

        private func entries(for package: AgentPackage) throws -> [(String, Data)] {
            try [("agent.json", JSONEncoder().encode(package.definition))] + package.files.map { ($0.key, $0.value) }
        }

        private func withArchive(_ entries: [(String, Data)], _ body: (URL) throws -> Void) throws {
            try withDirectory { root in
                let url = root.appending(path: "test.tar.gz")
                let archive = try TarGzipArchive(url: url, writing: true)
                for (path, data) in entries {
                    try archive.writeHeader(path: path, size: Int64(data.count))
                    try archive.writeBlob(data)
                }
                try archive.close()
                try body(url)
            }
        }

        private func withDirectory(_ body: (URL) throws -> Void) throws {
            let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: root) }
            try body(root)
        }

        private func runTar(_ arguments: [String]) throws {
            let process = Process()
            process.executableURL = URL(filePath: "/usr/bin/tar")
            process.arguments = arguments
            process.environment = ProcessInfo.processInfo.environment.merging(["COPYFILE_DISABLE": "1"]) { _, new in new }
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            try #require(process.terminationStatus == 0)
        }
    }
#endif
