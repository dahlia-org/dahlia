import DahliaFoundation
import DahliaStorage
@testable import DahliaAI
#if canImport(Testing)
    import Foundation
    import Testing

    struct AgentHomeTests {
        private func agent(_ name: String = "Super Agent") -> AgentRecord {
            AgentRecord(
                id: UUID.v7().uuidString, name: name, directory: "super-agent", avatar: "mascot:E1", color: "#b3dbf4",
                createdAt: .now, updatedAt: .now
            )
        }

        @Test func dahliaRestoresItsCopiesOfTheRowAndNeverOverwritesSoul() throws {
            let root = FileManager.default.temporaryDirectory.appending(path: "AgentHome-\(UUID())")
            defer { try? FileManager.default.removeItem(at: root) }
            let home = root.appending(path: "agents/super-agent")
            var agent = agent()

            try AgentHome.ensure(home, agent: agent)
            #expect(AgentHome.soulFile(home).isEmpty)
            let json = try String(contentsOf: home.appending(path: "agent.json"), encoding: .utf8)
            let decoded = try JSONDecoder().decode(AgentDefinition.self, from: Data(json.utf8))
            #expect(decoded.id == agent.portableDefinition.id)
            #expect(decoded.identity.name == "Super Agent")
            #expect(decoded.identity.avatar == "mascot:E1")
            #expect(decoded.identity.color == "#b3dbf4")
            #expect(decoded.tools.denied.isEmpty)

            try "tampered".write(to: home.appending(path: "AGENTS.md"), atomically: true, encoding: .utf8)
            try AgentHome.saveSoul(String(repeating: "あ", count: 8010), home: home)
            try AgentHome.ensure(home, agent: agent)
            #expect(try String(contentsOf: home.appending(path: "AGENTS.md"), encoding: .utf8)
                == AgentHome.agents(name: "Super Agent"))
            #expect(try String(contentsOf: home.appending(path: "agent.json"), encoding: .utf8) == json)
            // SOUL.md stays whole; the agent reads it from disk.
            #expect(AgentHome.soulFile(home).count == 8010)
            #expect(AgentHome.soulFile(home).count == 8010)

            // A rename reaches the copies; the folder stays.
            agent.name = "Secretary"
            try AgentHome.ensure(home, agent: agent)
            #expect(try String(contentsOf: home.appending(path: "agent.json"), encoding: .utf8).contains(#""name" : "Secretary""#))
            #expect(try String(contentsOf: home.appending(path: "AGENTS.md"), encoding: .utf8).hasPrefix("# Secretary"))
        }

        @Test(arguments: ["file", "directory", "symlink"])
        func creationNeverAdoptsOrDeletesAnExistingCandidate(kind: String) throws {
            let root = FileManager.default.temporaryDirectory.appending(path: "AgentHome-\(UUID())")
            defer { try? FileManager.default.removeItem(at: root) }
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let home = root.appending(path: "candidate")
            let preserved: URL
            switch kind {
            case "directory":
                try FileManager.default.createDirectory(at: home, withIntermediateDirectories: false)
                preserved = home.appending(path: "foreign.txt")
            case "symlink":
                preserved = root.appending(path: "foreign.txt")
                try FileManager.default.createSymbolicLink(at: home, withDestinationURL: preserved)
            default:
                preserved = home
            }
            try "FOREIGN".write(to: preserved, atomically: true, encoding: .utf8)

            #expect(throws: POSIXError.self) {
                try AgentHome.create(home, agent: agent(), soul: "new guidance")
            }

            #expect(try String(contentsOf: preserved, encoding: .utf8) == "FOREIGN")
            #expect(FileManager.default.fileExists(atPath: home.path))
            if kind == "symlink" {
                #expect(try FileManager.default.destinationOfSymbolicLink(atPath: home.path) == preserved.path)
            }
        }

        @Test func directoryNamesComeFromTheNameAndNeverCollide() {
            #expect(AgentHome.directoryName(for: "Replies you owe", taken: []) == "replies-you-owe")
            #expect(AgentHome.directoryName(for: "秘書 / 営業:A", taken: []) == "秘書--営業a")
            #expect(AgentHome.directoryName(for: "..hidden", taken: []) == "hidden")
            #expect(AgentHome.directoryName(for: "/", taken: []) == "agent")
            // Folders differing only in case are one folder on the volume.
            #expect(AgentHome.directoryName(for: "Super Agent", taken: ["Super-Agent", "super-agent-2"]) == "super-agent-3")
        }

        @Test func migrationKeepsGuidanceMemoryWorkAndViews() throws {
            let root = FileManager.default.temporaryDirectory.appending(path: "AgentHome-\(UUID())")
            defer { try? FileManager.default.removeItem(at: root) }
            let locator = PiAgentDirectoryLocator(applicationSupportURL: root)
            var record = agent()
            let legacy = locator.legacyAgentsURL.appending(path: record.directory)
            let home = locator.agentHomeURL(record.directory)
            #expect(home != legacy)
            try FileManager.default.createDirectory(at: legacy.deletingLastPathComponent(), withIntermediateDirectories: true)
            try AgentHome.create(legacy, agent: record, soul: "Keep my role.")
            for path in ["work/draft.txt", "views/report.html", "memory/customer.md"] {
                let file = legacy.appending(path: path)
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(path.utf8).write(to: file)
            }
            let memory = try Data(contentsOf: legacy.appending(path: "MEMORY.md"))
            record.settings.homeIdentity = try AgentHome.directoryIdentity(legacy)
            try AgentHome.ensure(home, agent: record, legacyHome: legacy)
            try AgentHome.ensure(home, agent: record, legacyHome: legacy)
            #expect(!FileManager.default.fileExists(atPath: legacy.path))
            #expect(AgentHome.soulFile(home) == "Keep my role.")
            #expect(try Data(contentsOf: home.appending(path: "MEMORY.md")) == memory)
            for path in ["work/draft.txt", "views/report.html", "memory/customer.md"] {
                #expect(try Data(contentsOf: home.appending(path: path)) == Data(path.utf8))
            }
            let guide = try String(contentsOf: home.appending(path: "AGENTS.md"), encoding: .utf8)
            #expect(guide.contains("read SOUL.md") && guide.contains("read MEMORY.md"))
            #expect(guide.contains("work/") && guide.contains("agent.json") && guide.contains("memory/<topic>.md"))
            #expect(!guide.contains("Keep my role."))
        }

        @Test(arguments: ["file", "directory", "symlink"])
        func migrationNeverOverwritesAnExistingDestination(kind: String) throws {
            let root = FileManager.default.temporaryDirectory.appending(path: "AgentHome-\(UUID())")
            defer { try? FileManager.default.removeItem(at: root) }
            let legacy = root.appending(path: "legacy"), home = root.appending(path: "home")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let record = agent()
            try AgentHome.create(legacy, agent: record, soul: "Original")
            let sentinel: URL
            if kind == "directory" {
                try FileManager.default.createDirectory(at: home, withIntermediateDirectories: false)
                sentinel = home.appending(path: "foreign")
            } else if kind == "symlink" {
                sentinel = root.appending(path: "foreign")
                try FileManager.default.createSymbolicLink(at: home, withDestinationURL: sentinel)
            } else { sentinel = home }
            try Data("FOREIGN".utf8).write(to: sentinel)
            #expect(throws: (any Error).self) { try AgentHome.ensure(home, agent: record, legacyHome: legacy) }
            #expect(AgentHome.soulFile(legacy) == "Original")
            #expect(try Data(contentsOf: sentinel) == Data("FOREIGN".utf8))
        }
    }
#endif
