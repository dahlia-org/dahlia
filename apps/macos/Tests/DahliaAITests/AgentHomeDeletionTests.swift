import DahliaFoundation
@testable import DahliaAI
#if canImport(Testing)
    import Foundation
    import Testing

    struct AgentHomeDeletionTests {
        @Test(arguments: ["foreign", "symlink", "file", "both", "corrupt", "traversal"])
        func refusesHomesWhoseOwnershipIsUncertain(kind: String) throws {
            let root = FileManager.default.temporaryDirectory.appending(path: "AgentHomeDeletion-\(UUID())")
            defer { try? FileManager.default.removeItem(at: root) }
            let locator = PiAgentDirectoryLocator(applicationSupportURL: root)
            var agent = AgentRecord(
                id: UUID.v7().uuidString, name: "Agent", directory: "agent", avatar: "mascot:E1", color: "#b3dbf4",
                createdAt: .now, updatedAt: .now
            )
            try FileManager.default.createDirectory(at: locator.agentsURL, withIntermediateDirectories: true)
            let home = locator.agentHomeURL(agent.directory)
            if kind == "symlink" {
                let target = root.appending(path: "foreign")
                try AgentHome.create(target, agent: agent, soul: "Keep")
                try FileManager.default.createSymbolicLink(at: home, withDestinationURL: target)
            } else if kind == "file" {
                try "Keep".write(to: home, atomically: true, encoding: .utf8)
            } else {
                try AgentHome.create(home, agent: agent, soul: "Keep")
                switch kind {
                case "both":
                    try FileManager.default.createDirectory(at: locator.legacyAgentsURL, withIntermediateDirectories: true)
                    try AgentHome.create(locator.legacyAgentsURL.appending(path: agent.directory), agent: agent, soul: "Legacy")
                case "foreign":
                    try #"{"id":"another-agent"}"#.write(to: home.appending(path: "agent.json"), atomically: true, encoding: .utf8)
                case "corrupt":
                    try "invalid json".write(to: home.appending(path: "agent.json"), atomically: true, encoding: .utf8)
                case "traversal": agent.directory = "../agents/agent"
                default: break
                }
            }
            #expect(throws: (any Error).self) { try AgentHome.deletionURL(agent: agent, locator: locator) }
            #expect(FileManager.default.fileExists(atPath: home.path))
            if kind != "file" { #expect(AgentHome.soulFile(home) == "Keep") }
        }
    }
#endif
