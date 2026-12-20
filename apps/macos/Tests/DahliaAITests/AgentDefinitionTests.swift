#if canImport(Testing)
    import DahliaFoundation
    import Foundation
    import Testing
    @testable import DahliaAI

    struct AgentDefinitionTests {
        @Test(arguments: [1, 3])
        func unsupportedSchemasAreRejected(schema: Int) throws {
            let definition = AgentDefinition(id: "example", name: "Example", avatar: "a", color: "c")
            var fields = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(definition)) as? [String: Any])
            fields["schemaVersion"] = schema
            #expect(throws: Error.self) {
                try JSONDecoder().decode(AgentDefinition.self, from: JSONSerialization.data(withJSONObject: fields))
            }
        }

        @Test func homeKeepsCustomFieldsAndRejectsAReplacementWithTheSameDefinition() throws {
            let root = FileManager.default.temporaryDirectory.appending(path: "AgentSchema-\(UUID())")
            defer { try? FileManager.default.removeItem(at: root) }
            let locator = PiAgentDirectoryLocator(applicationSupportURL: root)
            let home = locator.agentHomeURL("research")
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            var agent = AgentRecord(
                id: "instance",
                name: "Research",
                directory: "research",
                avatar: "a",
                color: "c",
                createdAt: .now,
                updatedAt: .now
            )
            agent.settings.definition = AgentDefinition(id: "portable", name: "Research", avatar: "a", color: "c")
            try AgentHome.ensure(home, agent: agent)
            try AgentConfiguration.update(home) {
                $0["custom"] = true
                $0["views"] = [["name": ["en": "Report"], "path": "work/report.md", "custom": 7]]
            }
            let originalData = try Data(contentsOf: home.appending(path: "agent.json"))
            var recorded: String?
            try AgentHome.ensure(home, agent: agent) { identity in
                // Ownership is recorded before updating the shared configuration.
                let before = try Data(contentsOf: home.appending(path: "agent.json"))
                #expect(before == originalData)
                recorded = identity
            }
            agent.settings.homeIdentity = try #require(recorded)
            let data = try Data(contentsOf: home.appending(path: "agent.json"))
            let definition = try JSONDecoder().decode(AgentDefinition.self, from: data)
            #expect(definition.id == "portable")
            #expect(definition.views.first?.name.en == "Report")
            let fields = try AgentConfiguration.load(home)
            #expect(fields["custom"] as? Bool == true)
            #expect((fields["views"] as? [[String: Any]])?.first?["custom"] as? Int == 7)
            #expect(fields["name"] == nil)
            #expect(try AgentHome.deletionURL(agent: agent, locator: locator) == home)
            let original = root.appending(path: "original")
            try FileManager.default.moveItem(at: home, to: original)
            try FileManager.default.copyItem(at: original, to: home)
            #expect(throws: Error.self) { try AgentHome.deletionURL(agent: agent, locator: locator) }
            #expect(throws: Error.self) { try AgentHome.ensure(home, agent: agent) }
            #expect(try Data(contentsOf: home.appending(path: "agent.json")) == data)
        }

        @Test func viewEditsPreserveTranslationsAndEncodeThePortableViewShape() throws {
            let home = FileManager.default.temporaryDirectory.appending(path: "AgentViewsSchema-\(UUID())")
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: home) }
            try AgentConfiguration.update(home) {
                $0["views"] = [["name": ["en": "Report", "ja": "レポート"], "path": "work/report.md"]]
            }
            let views = try AgentViews.load(home)
            try AgentViews.save(views, home: home, replacing: views)
            let fields = try AgentConfiguration.load(home)
            let stored = try #require(fields["views"] as? [[String: Any]])
            let decoded = try JSONDecoder().decode([AgentDefinition.View].self, from: JSONSerialization.data(withJSONObject: stored))
            #expect(decoded.first?.name.en == "Report" && decoded.first?.name.ja == "レポート")
            var renamed = views
            renamed[0].name = "Changed"
            try AgentViews.save(renamed, home: home, replacing: views)
            #expect(try AgentViews.load(home).first?.name == "Changed")
        }
    }
#endif
