#if canImport(Testing)
    import DahliaFoundation
    import Foundation
    import Testing
    @testable import DahliaAI
    @testable import DahliaDomain

    struct AgentPackageTests {
        @Test func bundledDefinitionsValidateAndRoundTripWithoutExecuting() throws {
            let packages = try AgentPackage.bundled()
            #expect(packages.count == 5)
            let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            for package in packages {
                let file = folder.appending(path: package.definition.id + ".tar.gz")
                try package.validate()
                try package.write(to: file)
                #expect(try AgentPackage.read(file) == package)
                #expect(throws: (any Error).self) { try package.write(to: file) }
            }
        }

        @Test func conciseConnectorsAndToolPoliciesRoundTripAndValidate() throws {
            var package = try #require(try AgentPackage.bundled().first)
            var fields = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(package.definition)) as? [String: Any])
            fields["connectors"] = ["slack", "gmail"]
            fields["automation"] = ["sources": [], "schedules": []]
            fields["tools"] = ["allowed": ["read", "mcp__slack__*"], "denied": ["mcp__slack__post_*"], "workers": ["denied": []]]
            package.definition = try JSONDecoder().decode(AgentDefinition.self, from: JSONSerialization.data(withJSONObject: fields))
            #expect(package.definition.connectors.map(\.id) == ["slack", "gmail"])
            #expect(package.definition.connectors.allSatisfy { $0.kind == .mcp && $0.required })
            try package.validate()
            #expect(try JSONDecoder().decode(AgentDefinition.self, from: package.encodedDefinition()) == package.definition)
            package.definition.tools.allowed = [""]
            #expect(throws: Error.self) { try package.validate() }
            package.definition.tools.allowed = []
            try package.validate()
            package.definition.tools.denied = ["read\nwrite"]
            #expect(throws: Error.self) { try package.validate() }
        }

        @Test func invalidAndPrivatePackagePathsAreRejected() throws {
            let original = try #require(try AgentPackage.bundled().first { $0.definition.id == "account-analyst" })
            for path in [
                "../outside",
                "/outside",
                "skills/account-analysis/../../outside",
                "work/secret.md",
                "memory/secret.md",
                "views/.env",
                "views/app/node_modules/x",
                "views/__MACOSX/resource",
                "skills/account-analysis/__MACOSX/resource",
            ] {
                var package = original
                package.files[path] = Data("private".utf8)
                #expect(throws: (any Error).self) { try package.validate() }
            }
            var newer = original
            newer.definition.schemaVersion = 3
            #expect(throws: (any Error).self) { try newer.validate() }
            var missing = original
            missing.files["skills/account-analysis/SKILL.md"] = nil
            #expect(throws: (any Error).self) { try missing.validate() }
            var mismatched = original
            mismatched.files["skills/account-analysis/SKILL.md"] = Data("---\nname: different\ndescription: Wrong skill\n---\n".utf8)
            #expect(throws: (any Error).self) { try mismatched.validate() }
        }

        @Test func directoryPackageReadsAndPreviewsAgentJSON() async throws {
            let package = try #require(try AgentPackage.bundled().first)
            let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            try JSONEncoder().encode(package.definition).write(to: folder.appending(path: "agent.json"))
            for (path, data) in package.files {
                let url = folder.appending(path: path)
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: url)
            }
            try Data("Finder metadata".utf8).write(to: folder.appending(path: ".DS_Store"))
            try Data("Finder metadata".utf8).write(to: folder.appending(path: "._SOUL.md"))
            try FileManager.default.createDirectory(at: folder.appending(path: "__MACOSX"), withIntermediateDirectories: false)
            try Data("Finder metadata".utf8).write(to: folder.appending(path: "__MACOSX/._SOUL.md"))
            let imported = try AgentPackage.read(folder)
            #expect(imported == package)
            #expect(imported.files["agent.json"] == nil)
            let preview = await imported.preview("agent.json")
            #expect(try JSONDecoder().decode(AgentDefinition.self, from: Data(preview.utf8)) == package.definition)
        }

        @Test(arguments: ["SOUL.md", ".DS_Store", "._SOUL.md", "__MACOSX"])
        func directoryPackageRefusesLinkedFiles(path: String) throws {
            let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            let target = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer {
                try? FileManager.default.removeItem(at: folder)
                try? FileManager.default.removeItem(at: target)
            }
            try Data("Owned fixture".utf8).write(to: target)
            let package = try #require(try AgentPackage.bundled().first)
            try JSONEncoder().encode(package.definition).write(to: folder.appending(path: "agent.json"))
            if path != "SOUL.md" { try package.files["SOUL.md"]?.write(to: folder.appending(path: "SOUL.md")) }
            try FileManager.default.createSymbolicLink(at: folder.appending(path: path), withDestinationURL: target)
            #expect(throws: (any Error).self) { try AgentPackage.read(folder) }
        }

        @Test func replacingAnExportRequiresConsentAndPreservesItOnValidationFailure() throws {
            let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".tar.gz")
            defer { try? FileManager.default.removeItem(at: file) }
            let original = try #require(try AgentPackage.bundled().first)
            try original.write(to: file)
            var replacement = original
            replacement.definition.identity.name = "Updated agent"
            #expect(throws: (any Error).self) { try replacement.write(to: file) }
            #expect(try AgentPackage.read(file) == original)
            try replacement.write(to: file, replacingExisting: true)
            #expect(try AgentPackage.read(file) == replacement)
            let saved = try Data(contentsOf: file)
            replacement.files["../outside"] = Data("Rejected".utf8)
            #expect(throws: (any Error).self) { try replacement.write(to: file, replacingExisting: true) }
            #expect(try Data(contentsOf: file) == saved)
        }

        @Test(arguments: ["x", "/"])
        func manifestSizeUsesTheExportedRepresentation(character: String) async throws {
            let limit = 262_144
            var package = try #require(try AgentPackage.bundled().first)
            package.definition.identity.summary.en = ""
            let overhead = await package.preview("agent.json").utf8.count
            package.definition.identity.summary.en = String(repeating: character, count: limit - overhead)
            #expect(await package.preview("agent.json").utf8.count == limit)
            try package.validate()
            let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".tar.gz")
            defer { try? FileManager.default.removeItem(at: file) }
            try package.write(to: file)
            #expect(try AgentPackage.read(file) == package)
            let saved = try Data(contentsOf: file)
            package.definition.identity.summary.en += character
            let compactBytes = try JSONEncoder().encode(package.definition).count
            #expect(character == "/" ? compactBytes > limit : compactBytes < limit)
            #expect(throws: (any Error).self) { try package.validate() }
            #expect(throws: (any Error).self) { try package.write(to: file, replacingExisting: true) }
            #expect(try Data(contentsOf: file) == saved)
        }

    }
#endif
