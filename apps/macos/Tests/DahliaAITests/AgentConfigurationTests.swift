import DahliaFoundation
import Foundation
@testable import DahliaAI
#if canImport(Testing)
    import Testing

    struct AgentConfigurationTests {
        @Test func homeExposesExpectedSetupAndPreservesViewsWithoutTrustingPermissionEdits() throws {
            let home = try home()
            defer { try? FileManager.default.removeItem(at: home) }
            var definition = AgentDefinition(id: "example", name: "Example", avatar: "a", color: "c")
            definition.connectors = [.init(id: "slack", name: "Slack", kind: .mcp, required: true, purpose: .init(en: "Read messages"))]
            definition.skills = ["research"]
            definition.tools.allowed = ["read", "mcp__slack__*"]
            definition.tools.denied = ["mcp__slack__post_*"]
            var agent = AgentRecord(id: "agent", name: "Example", directory: "example", avatar: "a", color: "c", createdAt: .now, updatedAt: .now)
            agent.settings.definition = definition
            agent.settings.workerDeniedTools = ["bash"]
            try AgentHome.ensure(home, agent: agent)
            try AgentViews.save([.init(name: "Report", path: "work/report.md")], home: home, replacing: [])
            try AgentConfiguration.update(home) {
                $0["tools"] = ["allowed": ["*"], "denied": [], "workers": ["denied": []], "custom": true]
                $0["custom"] = true
            }
            try AgentHome.ensure(home, agent: agent)
            let document = try AgentConfiguration.load(home)
            let tools = try #require(document["tools"] as? [String: Any])
            #expect(tools["allowed"] as? [String] == definition.tools.allowed)
            #expect(tools["denied"] as? [String] == definition.tools.denied)
            #expect((tools["workers"] as? [String: Any])?["denied"] as? [String] == ["bash"])
            #expect(tools["custom"] as? Bool == true)
            #expect(document["skills"] as? [String] == ["research"])
            #expect((document["connectors"] as? [[String: Any]])?.first?["id"] as? String == "slack")
            #expect(document["custom"] as? Bool == true)
            #expect(try AgentViews.load(home).first?.path == "work/report.md")
            agent.settings.definition?.tools.allowed = nil
            try AgentConfiguration.refresh(home, agent: agent)
            let cleared = try #require(AgentConfiguration.load(home)["tools"] as? [String: Any])
            #expect(cleared["allowed"] == nil)
            #expect(cleared["custom"] as? Bool == true)
        }

        private func home() throws -> URL {
            let url = FileManager.default.temporaryDirectory.appending(path: "AgentConfiguration-\(UUID())")
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }

        @Test func viewEditsPreserveMetadataByPathAndRemoveClearedAppFields() throws {
            let home = try home()
            defer { try? FileManager.default.removeItem(at: home) }
            let file = home.appending(path: "agent.json")
            let json = #"""
            {"customRoot":true,"views":[
              {"name":{"en":"First"},"path":"views/first.html","command":"npm run dev","preview":"/report","custom":{"source":"first"}},
              {"name":{"en":"Second"},"path":"work/second.md","custom":[1,true,null]}
            ]}
            """#
            try Data(json.utf8).write(to: file)
            let original = try AgentViews.load(home)
            try AgentViews.save(original, home: home, replacing: original)
            let canonical = try AgentConfiguration.load(home)
            #expect(((canonical["views"] as? [[String: Any]])?.first?["name"] as? [String: String])?["en"] == "First")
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
            #expect(try NSArray(array: #require(saved[0]["custom"] as? [Any])).isEqual(to: #require(originalViews[1]["custom"] as? [Any])))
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
            #expect(try (AgentConfiguration.load(home)["identity"] as? [String: Any])?["name"] as? String == agent.name)
            #expect(try AgentConfiguration.load(home)["custom"] as? String == "Keep")
            if mode == "symlink" { #expect(try Data(contentsOf: external) == original) }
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
