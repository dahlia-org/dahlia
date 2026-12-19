#if canImport(Testing)
    @testable import DahliaAI
    import DahliaFoundation
    import Foundation
    import Testing

    struct AgentDreamTests {
        @Test func memoryToolArgumentsStayOutOfHistoryAndActivity() throws {
            let args = JSONValue.object(["text": .string("private snapshot")])
            let items = try ChatHistoryCodec.assistantItems(["content": .array(["memory", "read"].map {
                .object(["type": .string("toolCall"), "name": .string($0), "arguments": args])
            })])
            #expect(items[1].objectValue?["arguments"] == .null)
            #expect(items[2].objectValue?["arguments"] == args)
            let activity = ChatToolActivity.fromEvent([
                "type": .string("tool_execution_start"), "toolName": .string("memory"), "args": args,
            ])
            #expect(activity?.input == nil)
            let error: [String: JSONValue] = [
                "type": .string("tool_execution_end"), "toolName": .string("memory"), "isError": .bool(true),
                "content": args, "result": args,
            ]
            let result = try ChatHistoryCodec.toolResult(error).objectValue
            #expect(result?["result"] == .null)
            #expect(result?["status"] == .string("failed"))
            #expect(ChatToolActivity.fromEvent(error)?.output == nil)
        }

        @Test func editsPreserveOtherSectionsAndManualText() throws {
            let original = AgentNotes.template.replacingOccurrences(of: "## Facts", with: "## Facts\n- Keep\nManual note") + "\n- Pending"
            let changes = AgentNotes.Changes(edits: [
                .init(section: "Facts", before: "Keep", after: "Corrected"),
                .init(section: "Preferences", before: "", after: "日本語"),
                .init(section: "Preferences", before: "", after: "日本語"),
                .init(section: "Commitments", before: "Pending", after: ""),
            ])
            let expected = original.replacingOccurrences(of: "- Keep", with: "- Corrected")
                .replacingOccurrences(of: "## Preferences", with: "## Preferences\n- 日本語")
                .replacingOccurrences(of: "\n- Pending", with: "")
            #expect(try changes.applying(to: original) == expected)
            #expect(try AgentNotes.Changes(edits: []).applying(to: original) == original)
            #expect(throws: (any Error).self) { try changes.applying(to: expected) }
            #expect(throws: (any Error).self) { try changes.applying(to: original + "\n- Pending") }
            let injection = AgentNotes.Changes(edits: [.init(section: "Facts", before: "", after: "one\n## Preferences")])
            #expect(throws: (any Error).self) { try injection.applying(to: original) }
        }

        @Test func cutoffUsesLocalFourEvenAcrossDaylightSaving() throws {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
            for month in [3, 11] {
                let date = try #require(calendar.date(from: DateComponents(year: 2026, month: month, day: month == 3 ? 8 : 1, hour: 4)))
                #expect(AgentDream.cutoff(now: date.addingTimeInterval(-1), calendar: calendar) == nil)
                #expect(AgentDream.cutoff(now: date, calendar: calendar) == date)
                #expect(AgentDream.cutoff(now: date.addingTimeInterval(3600), calendar: calendar) == date)
            }
        }

        @Test func migrationPreservesEditsAndRejectsInvalidReplacements() throws {
            let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: home) }
            let file = home.appending(path: "MEMORY.md")
            #expect(throws: (any Error).self) { try AgentNotes.create(home: home, legacy: [String(repeating: "x", count: 8000)]) }
            #expect(!FileManager.default.fileExists(atPath: file.path))
            try AgentNotes.create(home: home, legacy: ["One\n## Extra\r\n- detail", "Two"])
            let initial = try AgentNotes.read(file)
            try AgentNotes.validate(initial)
            #expect(initial.contains("- One ## Extra - detail\n- Two"))
            let changed = initial + "\n- Open"
            try AgentNotes.save(changed, expected: initial, url: file)
            #expect(throws: (any Error).self) { try AgentNotes.create(home: home, legacy: []) }
            #expect(throws: (any Error).self) { try AgentNotes.save(initial, expected: initial, url: file) }
            #expect(throws: (any Error).self) { try AgentNotes.save("broken", expected: changed, url: file) }
            #expect(throws: (any Error).self) { try AgentNotes.save(initial + String(repeating: "x", count: 8000), expected: changed, url: file) }
            #expect(try AgentNotes.read(file) == changed)
            let link = home.appending(path: "other")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
            #expect(throws: (any Error).self) { try AgentNotes.read(link) }
        }
    }
#endif
