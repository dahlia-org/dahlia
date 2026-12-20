#if canImport(Testing)
    import DahliaFoundation
    import Foundation
    import Testing
    @testable import DahliaAI

    struct AgentViewNameTests {
        @Test(arguments: ["en", "ja"])
        func everyPreservedTranslationMustHaveAValidName(language: String) throws {
            var package = try #require(try AgentPackage.bundled().first)
            for invalid in ["", "  ", String(repeating: "x", count: 81)] {
                var name = AgentDefinition.Text(en: "Report", ja: "レポート")
                if language == "en" { name.en = invalid } else { name.ja = invalid }
                let view = AgentDefinition.View(name: name, path: "work/report.md")
                package.definition.views = [view]
                #expect(throws: Error.self) { try package.validate() }
                let encoded = try JSONEncoder().encode(view)
                #expect(throws: Error.self) { try JSONDecoder().decode(AgentViewDefinition.self, from: encoded) }
                let fields = try JSONSerialization.jsonObject(with: JSONEncoder().encode([view]))
                #expect(throws: Error.self) { try AgentViews.decode(fields) }
            }
        }

        @Test func saveRejectsAnInvalidHiddenTranslationAddedAfterLoading() throws {
            let home = FileManager.default.temporaryDirectory.appending(path: "AgentViewNames-\(UUID())")
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: home) }
            let view = AgentDefinition.View(name: .init(en: "Report", ja: "レポート"), path: "work/report.md")
            try AgentConfiguration.update(home) {
                $0["views"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode([view]))
            }
            let original = try AgentViews.load(home)
            let hiddenLanguage = Locale.current.language.languageCode?.identifier == "ja" ? "en" : "ja"
            try AgentConfiguration.update(home) { document in
                var views = try #require(document["views"] as? [[String: Any]])
                var name = try #require(views[0]["name"] as? [String: String])
                name[hiddenLanguage] = ""
                views[0]["name"] = name
                document["views"] = views
            }
            let file = home.appending(path: "agent.json")
            let before = try Data(contentsOf: file)
            var edited = original
            edited[0].name += " changed"
            #expect(throws: Error.self) { try AgentViews.save(edited, home: home, replacing: original) }
            #expect(try Data(contentsOf: file) == before)
        }
    }
#endif
