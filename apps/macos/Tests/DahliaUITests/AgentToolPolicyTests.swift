#if canImport(Testing)
    import DahliaFoundation
    import DahliaStorage
    import Foundation
    import Testing
    @testable import DahliaAI
    @testable import DahliaDomain

    extension AlwaysOnRuntimeTests.DahliaBotRuntimeTests {
        @Test func directlyDelegatedHelpersInheritWorkerRestrictions() async throws {
            let db = try AppDatabaseManager(path: ":memory:").dbQueue
            let fixture = try fixture(db: db, provider: AppAccount.key, calls: [:], ending: [])
            defer { cleanUp(fixture) }
            let denied = ["write", "mcp__slack__post_*"]
            try await fixture.service.orchestrator.setAgentWorkerDeniedTools(fixture.agentID, denied)
            let bot = try await fixture.service.botThread(fixture.agentID)
            let store = ChatThreadStore(dbQueue: db)
            let helper = UUID.v7().uuidString
            try store.createThread(.init(id: helper, accountID: AppAccount.key, title: "Helper", createdAt: .now, updatedAt: .now))
            try store.setParent(helper, parentID: bot, accountID: AppAccount.key)
            #expect(try store.agents.workerAgent(helper)?.id == fixture.agentID)
            #expect(try store.agents.workerAgent(bot) == nil)
            _ = try await fixture.service.beginTurn(
                threadID: helper, inputs: [.text("Research")], model: nil, effort: "medium", approvalMethod: .ask
            )
            let launch = try #require(fixture.pi.launches.all.last { $0.mode == .chat })
            let index = try #require(launch.arguments.firstIndex(of: "--tools"))
            let tools = Set(launch.arguments[index + 1].split(separator: ",").map(String.init))
            #expect(!tools.contains("write"))
            #expect(tools.isDisjoint(with: AgentWorkerTools.escapeTools))
            #expect(try launch.environment["DAHLIA_PI_WORKER_DENIED_TOOLS"] == AgentLearningText.json(denied))
            await fixture.service.closeSession(helper)
            _ = try await fixture.service.beginTurn(
                threadID: helper, inputs: [.text("Resume")], model: nil, effort: "medium", approvalMethod: .ask
            )
            let resumed = try #require(fixture.pi.launches.all.last { $0.mode == .chat })
            #expect(try resumed.environment["DAHLIA_PI_WORKER_DENIED_TOOLS"] == AgentLearningText.json(denied))
            await fixture.service.stopAccountRuns(except: "other")
        }

        @Test func restrictedAgentsSendWorkOnlyToTheirOwnTasks() async throws {
            let db = try AppDatabaseManager(path: ":memory:").dbQueue
            let fixture = try fixture(db: db, provider: AppAccount.key, calls: [:], ending: [])
            defer { cleanUp(fixture) }
            try await fixture.service.orchestrator.changeAgentSettings(fixture.agentID) { settings in
                var definition = AgentDefinition(id: "test", name: "Test", avatar: "a", color: "c")
                definition.tools.denied = ["bash"]
                settings.definition = definition
            }
            let store = ChatThreadStore(dbQueue: db)
            let target = UUID.v7().uuidString
            try store.createThread(.init(id: target, accountID: AppAccount.key, title: "Existing", createdAt: .now, updatedAt: .now))
            let bot = try await fixture.service.botThread(fixture.agentID)
            _ = try await fixture.service.beginTurn(
                threadID: bot, inputs: [.text("Coordinate")], model: nil, effort: "medium", approvalMethod: .ask
            )
            let session = try #require(await fixture.service.sessions[bot])
            let args: JSONValue = .object([
                "thread_id": .string(target), "message": .string("Read this"), "client_request_id": .string("send"), "mode": .string("queue"),
            ])
            await #expect(throws: (any Error).self) {
                _ = try await fixture.service.threadTool("thread_send", payload: args, threadID: bot, processID: session.processID)
            }
            #expect(try store.latestRun(threadID: target) == nil)
            try fixture.inbox.openTask(threadID: target, title: "Mine", instructions: "Read", eventIDs: [])
            let result = try await fixture.service.threadTool("thread_send", payload: args, threadID: bot, processID: session.processID)
            #expect(result.objectValue?["thread_id"] == .string(target))
            await fixture.service.stopAccountRuns(except: "other")
        }

        /// The tools turned off for an agent's workers are missing from its Task's Pi, with the thread tools that would
        /// reach unlimited threads; a thread delegated under the Task is limited the same way, other threads are not.
        @Test(arguments: [false, true])
        func aTaskStartsWithoutTheToolsTurnedOffForTheAgentsWorkers(sharedPolicy: Bool) async throws {
            let provider = AppAccount.key
            let db = try AppDatabaseManager(path: ":memory:").dbQueue
            let fixture = try fixture(db: db, provider: provider, calls: [.bot: [
                threadCall("thread_launch", ["title": .string("調査"), "message": .string("調べて"), "client_request_id": .string("c1")]),
            ]])
            defer { cleanUp(fixture) }
            let allowed = ["read", "ls", "thread_*", "delegate_task", "mcp__*"]
            if sharedPolicy {
                try await fixture.service.orchestrator.changeAgentSettings(fixture.agentID) { settings in
                    var definition = AgentDefinition(id: "test", name: "Test", avatar: "a", color: "c")
                    definition.tools.allowed = allowed
                    definition.tools.denied = ["write", "bash"]
                    settings.definition = definition
                }
            }
            let denied = AgentWorkerTools.commands + AgentWorkerTools.fileChanges + AgentWorkerTools.dahlia + ["mcp__slack__post_*"]
            try await fixture.service.orchestrator.setAgentWorkerDeniedTools(fixture.agentID, denied)
            #expect(try await fixture.service.agent(fixture.agentID).settings.workerDeniedTools == denied)
            let threadID = try await fixture.service.botThread(fixture.agentID)
            let handle = try await fixture.service.beginTurn(
                threadID: threadID, inputs: [.text("調べて")], model: nil, effort: "medium", approvalMethod: .ask
            )
            for try await _ in handle.events {}

            let isTask = { (launch: PiRuntimeService.LaunchOptions) in launch.profile == .interactive && launch.mode == .chat }
            #expect(await pollUntil { fixture.pi.launches.all.contains(where: isTask) })
            let taskLaunch = try #require(fixture.pi.launches.all.first(where: isTask))
            let tools = try Set(#require(taskLaunch.arguments.firstIndex(of: "--tools").map { taskLaunch.arguments[$0 + 1] })
                .split(separator: ",").map(String.init))
            #expect(tools.isDisjoint(with: ["bash", "write", "edit", "mcp__dahlia__*"] + AgentWorkerTools.escapeTools))
            #expect(tools.isSuperset(of: ["read", "ls", "delegate_task", "thread_read"]))
            // The extension blocks what `--tools` cannot drop.
            #expect(try taskLaunch.environment["DAHLIA_PI_WORKER_DENIED_TOOLS"] == AgentLearningText.json(denied))
            #expect(taskLaunch.environment["DAHLIA_PI_MCP_COMMAND"]?.isEmpty == true)
            let agentLaunch = try #require(fixture.pi.launches.all.first { $0.profile == .bot })
            #expect(!agentLaunch.arguments.contains { $0.hasSuffix("/account-analysis") })
            #expect(!taskLaunch.arguments.contains { $0.hasSuffix("/account-analysis") })
            #expect(agentLaunch.environment["DAHLIA_PI_MCP_COMMAND"]?.isEmpty == false)
            if sharedPolicy {
                for launch in [agentLaunch, taskLaunch] {
                    #expect(try launch.environment["DAHLIA_PI_AGENT_ALLOWED_TOOLS"] == AgentLearningText.json(allowed))
                    #expect(try launch.environment["DAHLIA_PI_AGENT_DISALLOWED_TOOLS"] == AgentLearningText.json(["write", "bash"]))
                    let index = try #require(launch.arguments.firstIndex(of: "--tools"))
                    #expect(!launch.arguments[index + 1].split(separator: ",").contains("write"))
                }
            }

            let taskThread = try #require(try tasks(fixture).first?.threadID)
            var child = ChatThreadRecord(id: UUID.v7().uuidString, accountID: provider, title: "要点", createdAt: .now, updatedAt: .now)
            child.parentThreadID = taskThread
            try ChatThreadStore(dbQueue: db).createThread(child)
            #expect(try AgentDirectoryStore(database: db).workerAgent(child.id)?.settings.workerDeniedTools == denied)
            #expect(try AgentDirectoryStore(database: db).workerAgent(threadID) == nil)
        }

    }
#endif
