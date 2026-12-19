import DahliaFoundation
import Foundation
@testable import DahliaAI
#if canImport(Testing)
    import Testing

    struct AgentConfigurationTests {
        private func home() throws -> URL {
            let url = FileManager.default.temporaryDirectory.appending(path: "AgentConfiguration-\(UUID())")
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }

        @Test func legacyViewsMoveIntoAgentConfigurationAndSurviveIdentityAndViewEdits() throws {
            let home = try home()
            defer { try? FileManager.default.removeItem(at: home) }
            var agent = AgentRecord(id: "agent", name: "Before", directory: "agent", avatar: "a", color: "c", createdAt: .now, updatedAt: .now)
            try AgentHome.ensure(home, agent: agent)
            let id = UUID()
            let legacy = #"[{"id":"\#(id)","name":"Report","kind":"work","path":"Accounts/dashboard.html"}]"#
            try Data(legacy.utf8).write(to: home.appending(path: "views.json"))
            let views = try AgentViews.load(home)
            #expect(views.first?.id == "work/Accounts/dashboard.html")
            #expect(!FileManager.default.fileExists(atPath: home.appending(path: "views.json").path))
            let json = try String(contentsOf: home.appending(path: "agent.json"), encoding: .utf8)
            #expect(!json.contains("kind"))
            let storedViews = try #require(AgentConfiguration.load(home)["views"] as? [[String: Any]])
            #expect(storedViews.first?["id"] == nil)
            #expect(try AgentConfiguration.load(home)["name"] as? String == "Before")
            agent.name = "After"
            try AgentHome.ensure(home, agent: agent)
            #expect(try AgentViews.load(home) == views)
            var updated = views
            updated[0].name = "Edited"
            try AgentViews.save(updated, home: home, replacing: views)
            #expect(try AgentConfiguration.load(home)["name"] as? String == "After")
            #expect(try AgentViews.load(home) == updated)
            #expect(throws: Error.self) { try AgentViews.save([], home: home, replacing: views) }
            #expect(try AgentViews.load(home) == updated)
        }

        @Test func viewEditsPreserveMetadataByPathAndRemoveClearedAppFields() throws {
            let home = try home()
            defer { try? FileManager.default.removeItem(at: home) }
            let file = home.appending(path: "agent.json")
            let json = #"""
            {"customRoot":true,"views":[
              {"name":"First","path":"views/first.html","command":"npm run dev","preview":"/report","custom":{"source":"first"}},
              {"name":"Second","path":"work/second.md","custom":[1,true,null]}
            ]}
            """#
            try Data(json.utf8).write(to: file)
            let original = try AgentViews.load(home)
            try AgentViews.save(original, home: home, replacing: original)
            #expect(try Data(contentsOf: file) == Data(json.utf8))
            var renamed = original[0]
            renamed.name = "Renamed"
            renamed.command = nil
            renamed.preview = nil
            let added = AgentViewDefinition(name: "Added", path: "views/added.html")
            // An external metadata edit after the UI loaded must survive its later save.
            try AgentConfiguration.update(home) { document in
                var views = try #require(document["views"] as? [[String: Any]])
                views[1]["newMetadata"] = "Latest"
                document["views"] = views
            }
            let edited = [original[1], renamed, added]
            try AgentViews.save(edited, home: home, replacing: original)
            #expect(try AgentViews.load(home) == edited)
            let document = try AgentConfiguration.load(home)
            #expect(document["customRoot"] as? Bool == true)
            let saved = try #require(document["views"] as? [[String: Any]])
            #expect(saved.count == 3)
            let originalJSON = try #require(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
            let originalViews = try #require(originalJSON["views"] as? [[String: Any]])
            #expect(NSArray(array: try #require(saved[0]["custom"] as? [Any])).isEqual(to: try #require(originalViews[1]["custom"] as? [Any])))
            #expect(saved[0]["newMetadata"] as? String == "Latest")
            #expect(saved[1]["custom"] as? [String: String] == ["source": "first"])
            #expect(saved[1]["command"] == nil && saved[1]["preview"] == nil)
            #expect(saved[2]["custom"] == nil)

            let snapshot = try Data(contentsOf: file)
            #expect(throws: Error.self) { try AgentViews.save(original, home: home, replacing: original) }
            #expect(try Data(contentsOf: file) == snapshot)
            try AgentViews.save([renamed, added], home: home, replacing: edited)
            let remaining = try #require(AgentConfiguration.load(home)["views"] as? [[String: Any]])
            #expect(remaining.count == 2)
            #expect(remaining[0]["custom"] as? [String: String] == ["source": "first"])
            #expect(remaining.allSatisfy { $0["newMetadata"] == nil })

            var moved = renamed
            moved.path = "views/moved.html"
            try AgentViews.save([moved, added], home: home, replacing: [renamed, added])
            let movedViews = try #require(AgentConfiguration.load(home)["views"] as? [[String: Any]])
            #expect(movedViews[0]["custom"] == nil)
        }

        @Test(arguments: ["html", "work", "app"])
        func migrationPreservesEachOldMeaning(kind: String) throws {
            let home = try home()
            defer { try? FileManager.default.removeItem(at: home) }
            let command = kind == "app" ? "npm run dev" : "ignored-before"
            let path = kind == "app" ? "app" : "index.html"
            let legacy = #"[{"id":"\#(UUID())","name":"Page","kind":"\#(kind)","path":"\#(path)","command":"\#(command)"}]"#
            try Data(legacy.utf8).write(to: home.appending(path: "views.json"))
            let view = try #require(AgentViews.load(home).first)
            #expect(view.path == (kind == "work" ? "work/" : "views/") + path)
            #expect(view.isApp == (kind == "app"))
            #expect(view.command == (kind == "app" ? command : nil))
        }

        @Test func invalidLegacyViewsDoNotBlockAgentIdentityUpdates() throws {
            let home = try home()
            defer { try? FileManager.default.removeItem(at: home) }
            let legacy = home.appending(path: "views.json")
            let invalid = Data("not JSON".utf8)
            try invalid.write(to: legacy)
            let agent = AgentRecord(id: "agent", name: "Available", directory: "agent", avatar: "", color: "", createdAt: .now, updatedAt: .now)
            try AgentHome.ensure(home, agent: agent)
            #expect(throws: Error.self) { try AgentViews.load(home) }
            #expect(try Data(contentsOf: legacy) == invalid)
            let document = try JSONSerialization.jsonObject(with: Data(contentsOf: home.appending(path: "agent.json"))) as? [String: Any]
            #expect(document?["name"] as? String == agent.name)
        }

        @Test func migrationKeepsLiteralPercentFilenames() throws {
            let home = try home()
            defer { try? FileManager.default.removeItem(at: home) }
            let json = #"[{"id":"\#(UUID())","name":"Coverage","kind":"html","path":"100%-coverage.html"}]"#
            try Data(json.utf8).write(to: home.appending(path: "views.json"))
            let views = try AgentViews.load(home)
            #expect(views.first?.path == "views/100%-coverage.html")
            #expect(try AgentViews.load(home) == views)
        }

        @Test(arguments: ["invalid-json", "nonobject", "oversize", "symlink"])
        func damagedEditableConfigurationDoesNotBlockChatHomeAndRecoversAfterRepair(mode: String) throws {
            let home = try home()
            defer { try? FileManager.default.removeItem(at: home) }
            let file = home.appending(path: "agent.json")
            let original = Data((mode == "nonobject" ? "[]" : mode == "oversize" ? String(repeating: "x", count: 262_145) : "{").utf8)
            let external = home.appending(path: "external.json")
            if mode == "symlink" {
                try original.write(to: external)
                try FileManager.default.createSymbolicLink(at: file, withDestinationURL: external)
            } else {
                try original.write(to: file)
            }
            let agent = AgentRecord(id: "agent", name: "Available", directory: "agent", avatar: "", color: "", createdAt: .now, updatedAt: .now)
            try AgentHome.ensure(home, agent: agent)
            #expect(try Data(contentsOf: file) == original)
            #expect(throws: Error.self) { try AgentViews.load(home) }
            #expect(FileManager.default.fileExists(atPath: home.appending(path: "AGENTS.md").path))
            #expect(FileManager.default.fileExists(atPath: home.appending(path: "SOUL.md").path))
            if mode == "symlink" { try FileManager.default.removeItem(at: file) }
            try Data(#"{"custom":"Keep"}"#.utf8).write(to: file)
            try AgentHome.ensure(home, agent: agent)
            #expect(try AgentConfiguration.load(home)["name"] as? String == agent.name)
            #expect(try AgentConfiguration.load(home)["custom"] as? String == "Keep")
            if mode == "symlink" { #expect(try Data(contentsOf: external) == original) }
        }

        @Test func interruptedMigrationFinishesWithoutDuplicatingViews() throws {
            let home = try home()
            defer { try? FileManager.default.removeItem(at: home) }
            let id = UUID()
            let legacy = #"[{"id":"\#(id)","name":"Page","kind":"html","path":"index.html"}]"#
            let current = #"{"id":"agent","views":[{"id":"\#(id)","name":"Page","path":"views/index.html"}]}"#
            try Data(legacy.utf8).write(to: home.appending(path: "views.json"))
            try Data(current.utf8).write(to: home.appending(path: "agent.json"))
            #expect(try AgentViews.load(home).count == 1)
            #expect(try AgentViews.load(home).first?.path == "views/index.html")
            #expect(!FileManager.default.fileExists(atPath: home.appending(path: "views.json").path))
            #expect(try AgentConfiguration.load(home)["id"] as? String == "agent")
        }

        @Test func legacyCleanupKeepsCanonicalViewMetadataAndFormatting() throws {
            let home = try home()
            defer { try? FileManager.default.removeItem(at: home) }
            let file = home.appending(path: "agent.json")
            let original = Data(#"{"views":[{"name":"Page","path":"views/index.html","custom":{"keep":true}}]}"#.utf8)
            try original.write(to: file)
            let legacy = home.appending(path: "views.json")
            try Data(#"[{"id":"old","name":"Page","kind":"html","path":"index.html"}]"#.utf8).write(to: legacy)
            #expect(try AgentViews.load(home).first?.path == "views/index.html")
            #expect(try Data(contentsOf: file) == original)
            #expect(!FileManager.default.fileExists(atPath: legacy.path))
        }

        @Test(arguments: ["invalid-json", "symlink", "conflict"])
        func invalidOrConflictingMigrationPreservesBothSources(mode: String) throws {
            let home = try home()
            defer { try? FileManager.default.removeItem(at: home) }
            let current = Data(#"{"name":"Keep","views":[]}"#.utf8)
            try current.write(to: home.appending(path: "agent.json"))
            let legacy = home.appending(path: "views.json")
            if mode == "symlink" {
                try FileManager.default.createSymbolicLink(at: legacy, withDestinationURL: home.appending(path: "agent.json"))
            } else {
                let text = mode == "invalid-json" ? "{" : #"[{"id":"\#(UUID())","name":"Other","kind":"html","path":"index.html"}]"#
                try Data(text.utf8).write(to: legacy)
            }
            let before = try Data(contentsOf: legacy)
            #expect(throws: Error.self) { try AgentViews.load(home) }
            #expect(try Data(contentsOf: home.appending(path: "agent.json")) == current)
            #expect(try Data(contentsOf: legacy) == before)
        }

        @Test func concurrentAppWritersKeepEachOthersFields() async throws {
            let home = try home()
            defer { try? FileManager.default.removeItem(at: home) }
            try AgentConfiguration.update(home) { $0["name"] = "Keep" }
            try await withThrowingTaskGroup(of: Void.self) { group in
                for index in 0 ..< 8 {
                    group.addTask {
                        try AgentConfiguration.update(home) { $0["writer-\(index)"] = index }
                    }
                }
                try await group.waitForAll()
            }
            let document = try AgentConfiguration.load(home)
            for index in 0 ..< 8 {
                #expect(document["writer-\(index)"] as? Int == index)
            }
        }

        @Test func readsPreserveUnknownFieldsAndOriginalFormatting() throws {
            let home = try home()
            defer { try? FileManager.default.removeItem(at: home) }
            let original = Data(#"{"name":"Keep","custom":{"note":"keep"},"views":[]}"#.utf8)
            try original.write(to: home.appending(path: "agent.json"))
            #expect(try AgentViews.load(home).isEmpty)
            #expect(try Data(contentsOf: home.appending(path: "agent.json")) == original)
            try AgentViews.save([.init(name: "Evidence", path: "work/Accounts/evidence/meeting.md")], home: home, replacing: [])
            let document = try AgentConfiguration.load(home)
            #expect(document["name"] as? String == "Keep")
            #expect((document["custom"] as? [String: String])?["note"] == "keep")
        }

        @Test(arguments: ["null", #""invalid""#, "1", "true", "{}", "[1]", "[{},false]"])
        func malformedViewValuesThrowAndPreserveTheConfiguration(value: String) throws {
            let home = try home()
            defer { try? FileManager.default.removeItem(at: home) }
            let file = home.appending(path: "agent.json")
            let original = Data("{\"views\":\(value)}".utf8)
            try original.write(to: file)
            #expect(throws: Error.self) { try AgentViews.load(home) }
            #expect(throws: Error.self) { try AgentViews.save([], home: home, replacing: []) }
            let legacy = home.appending(path: "views.json")
            let old = Data(#"[{"name":"Page","kind":"html","path":"index.html"}]"#.utf8)
            try old.write(to: legacy)
            #expect(throws: Error.self) { try AgentViews.load(home) }
            #expect(try Data(contentsOf: legacy) == old)
            #expect(try Data(contentsOf: file) == original)
        }

        @Test func compactConfigurationReadsDoNotEnforceThePrettyPrintedWriteLimit() throws {
            let home = try home()
            defer { try? FileManager.default.removeItem(at: home) }
            let file = home.appending(path: "agent.json")
            let document: [String: Any] = ["views": [], "custom": Array(repeating: 0, count: 60000)]
            let original = try JSONSerialization.data(withJSONObject: document)
            #expect(original.count < 262_144)
            #expect(try JSONSerialization.data(withJSONObject: document, options: .prettyPrinted).count > 262_144)
            try original.write(to: file)
            #expect(try AgentViews.load(home).isEmpty)
            #expect(throws: Error.self) { try AgentConfiguration.update(home) { $0["name"] = "Changed" } }
            #expect(try Data(contentsOf: file) == original)
        }
    }
#endif
