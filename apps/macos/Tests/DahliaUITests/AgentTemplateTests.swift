@testable import DahliaAI
@testable import DahliaUI
#if canImport(Testing)
    import Testing
    @testable import Dahlia

    struct AgentTemplateTests {
        /// A template fills the New agent sheet, so it must save as is, and its agent must get all of its SOUL.md.
        @Test(arguments: AgentTemplate.all)
        func templateSavesAndItsSoulReachesTheAgentWhole(template: AgentTemplate) {
            #expect(AgentAvatar.isValid(avatar: template.avatar, color: template.color))
            #expect((1 ... 80).contains(template.name.count))
            #expect(template.soul.count <= AgentHome.guidanceLimit)
            #expect(AgentTemplate.all.count { $0.id == template.id } == 1)
            #expect(!template.summary.isEmpty)
            // A template denies only what a switch shows, so the card shows it as switches.
            let switches = Set(AgentWorkerTools.options(servers: []).flatMap(\.patterns))
            #expect(Set(template.workerDeniedTools).isSubset(of: switches))
        }

        /// A limited worker loses the tools a pattern matches whole and the tools that reach unlimited threads; with no
        /// pattern it keeps every tool. A server is left out only when its every tool is denied.
        @Test func workerToolsDropWhatAPatternMatches() {
            let all = ["read", "ls", "write", "edit", "bash", "thread_launch", "delegate_task", "mcp__slack__*"]
            #expect(AgentWorkerTools.tools(all, denied: []) == all)
            #expect(AgentWorkerTools.tools(all, denied: ["mcp__github__*"]) == [
                "read",
                "ls",
                "write",
                "edit",
                "bash",
                "delegate_task",
                "mcp__slack__*",
            ])
            #expect(AgentWorkerTools.tools(all, denied: AgentWorkerTools.commands + ["*it*"]) == ["read", "ls", "delegate_task", "mcp__slack__*"])
            #expect(AgentWorkerTools.tools(all, denied: ["mcp__slack__*"]) == ["read", "ls", "write", "edit", "bash", "delegate_task"])

            let names = ["dahlia", "slack", "github"]
            #expect(AgentWorkerTools.servers(names, denied: []) == names)
            #expect(AgentWorkerTools.servers(names, denied: ["mcp__slack__*"]) == ["dahlia", "github"])
            // A narrower pattern keeps the server; the extension blocks the tools it matches.
            #expect(AgentWorkerTools.servers(names, denied: ["mcp__slack__post_*"]) == names)
            #expect(AgentWorkerTools.servers(names, denied: ["*"]).isEmpty)
            #expect(!AgentWorkerTools.isDenied("mcpXslack", by: ["mcp.slack"]))
        }

        /// Written patterns are split on commas and white space, without blanks or repeats, in the order written.
        @Test func writtenPatternsAreSplitOnCommasAndSpaces() {
            #expect(AgentWorkerTools.patterns(" bash, mcp__slack__*,,\nbash  write ") == ["bash", "mcp__slack__*", "write"])
            #expect(AgentWorkerTools.patterns(" , ").isEmpty)
        }
    }
#endif
