import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB
@testable import Dahlia
@testable import DahliaAI
@testable import DahliaDomain
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    struct ChatSteerRecoveryTests {
        @Test(arguments: ["ordinary", "unconfirmed", "newFinish", "secondRestart", "invalidated"])
        func replaySupersedesOnlyTheFinishCapturedWithItsInput(scenario: String) async throws {
            let fixture = try fixture()
            defer { try? FileManager.default.removeItem(at: fixture.pi.rootURL) }
            let threadID = try await prepare(fixture, scenario: scenario)
            if scenario == "invalidated" {
                #expect(try fixture.store.queuedRuns(accountID: "local").isEmpty)
                #expect(try fixture.store.latestRun(threadID: threadID)?.recoverySteerFinishID == nil)
                #expect(try fixture.store.thread(id: threadID, accountID: "local").settledAt != nil)
                return
            }
            if scenario == "secondRestart" {
                let first = try #require(try fixture.store.queuedRuns(accountID: "local").first)
                // A second exit before admission keeps the same queued input and provenance.
                try fixture.store.recoverInterruptedThreads(continuing: true)
                #expect(try fixture.store.queuedRuns(accountID: "local").first?.id == first.id)
                try fixture.store.setRunStatus(first.id, status: "running")
                try fixture.store.recoverInterruptedThreads(continuing: true)
            }
            await fixture.chat.scheduleRuns(accountID: "local")
            let prompt = await fixture.chatTransport.command("prompt")
            #expect(prompt["message"]?.stringValue?.contains("Follow-up") == (scenario != "ordinary"))
            let run = try #require(try fixture.store.latestRun(threadID: threadID))
            #expect(run.origin == "restart" && run.status == "running")
            await fixture.chatTransport.emit(TestPiTransport.settled())
            #expect(await pollUntil { (try? fixture.store.run(id: run.id)?.status) == "completed" })
            #expect(try (fixture.store.thread(id: threadID, accountID: "local").settledAt != nil)
                == ["ordinary", "newFinish"].contains(scenario))
            await fixture.chat.closeSession(threadID)
        }

        @Test(arguments: ["accepted", "rejected", "newFinish", "delivered"])
        func replayConfirmationSurvivesTerminationBeforeItsResponse(outcome: String) async throws {
            let fixture = try fixture(inputReply: { _ in [] })
            defer { try? FileManager.default.removeItem(at: fixture.pi.rootURL) }
            let threadID = try await prepare(fixture, scenario: "unconfirmed")
            let scheduling = Task { await fixture.chat.scheduleRuns(accountID: "local") }
            let command = await fixture.chatTransport.command("prompt")
            let run = try #require(try fixture.store.latestRun(threadID: threadID))
            if outcome == "delivered" {
                await fixture.chatTransport.emit(.object([
                    "type": .string("message_end"), "message": .object(["role": .string("user"), "content": .string("Replayed input")]),
                ]))
            }
            await fixture.chatTransport.emit(TestPiTransport.settled())
            #expect(await pollUntil { (try? fixture.store.run(id: run.id)?.status) == "completed" })
            if outcome == "newFinish" {
                let task = try #require(try await fixture.store.dbQueue.read {
                    try AgentTaskRecord.fetchOne(
                        $0,
                        sql: "SELECT * FROM agent_tasks WHERE threadID=?",
                        arguments: [threadID]
                    )
                })
                try AgentInboxService(dbQueue: fixture.store.dbQueue, agentID: task.agentID).finishTask(taskID: task.id, status: "done")
            }
            let accepted = outcome == "accepted" || outcome == "newFinish"
            try await fixture.chatTransport.emit(accepted ? TestPiTransport.response(id: #require(command["id"])) : .object([
                "type": .string("response"), "id": #require(command["id"]), "success": .bool(false), "error": .string("Rejected"),
            ]))
            await scheduling.value
            #expect(try (fixture.store.thread(id: threadID, accountID: "local").settledAt != nil)
                == ["rejected", "newFinish"].contains(outcome))
            await fixture.chat.closeSession(threadID)
        }

        @Test(arguments: [false, true])
        func compactReplayConfirmsItsSavedFollowUp(deliveryBeforeError: Bool) async throws {
            let fixture = try fixture(inputReply: { _ in [] })
            defer { try? FileManager.default.removeItem(at: fixture.pi.rootURL) }
            let threadID = try await prepare(fixture, scenario: "compact")
            await fixture.chat.scheduleRuns(accountID: "local")
            let command = await fixture.chatTransport.command("compact")
            #expect(command["customInstructions"]?.stringValue?.contains("Follow-up") == true)
            let run = try #require(try fixture.store.latestRun(threadID: threadID))
            if deliveryBeforeError {
                await fixture.chatTransport.emit(.object(["type": .string("compaction_end"), "reason": .string("manual")]))
                #expect(await pollUntil { (try? fixture.store.run(id: run.id)?.status) == "completed" })
            }
            try await fixture.chatTransport.emit(deliveryBeforeError ? .object([
                "type": .string("response"), "id": #require(command["id"]), "success": .bool(false), "error": .string("Late error"),
            ]) : TestPiTransport.response(id: #require(command["id"])))
            #expect(await pollUntil { (try? fixture.store.run(id: run.id)?.status) == "completed" })
            #expect(try fixture.store.thread(id: threadID, accountID: "local").settledAt == nil)
            await fixture.chat.closeSession(threadID)
        }

        private func prepare(_ fixture: ChatSessionEngineTests.Fixture, scenario: String) async throws -> String {
            let thread = try await fixture.chat.startThread(model: nil, effort: "medium")
            let agentID = try await fixture.store.dbQueue.write { db in try AgentRecord.insertForTest(in: db).id }
            let inbox = AgentInboxService(dbQueue: fixture.store.dbQueue, agentID: agentID)
            _ = try inbox.openTask(threadID: thread.id, title: "Worker", instructions: "", eventIDs: [])
            let id = UUID.v7()
            _ = try fixture.store.enqueueRun(ChatRunRecord(
                id: id, threadID: thread.id, rootRunID: id, status: "running",
                input: ChatHistoryCodec.encodeInputs([.text(scenario == "compact" ? "/compact" : "Original")]), effort: "medium",
                approvalMethod: "ask",
                createdAt: .now
            ))
            try inbox.finishTask(threadID: thread.id, status: "done")
            if scenario != "ordinary" { try fixture.store.appendRecoveryInputs([.text("Follow-up")], runID: id) }
            if scenario == "invalidated" { try fixture.store.invalidateRecoveryInput(id) }
            if scenario == "newFinish" { try inbox.finishTask(threadID: thread.id, status: "done") }
            // Simulate process loss: no acknowledgement or delivered event was handled by the old runtime.
            try fixture.store.recoverInterruptedThreads(continuing: true)
            return thread.id
        }

        private func fixture(inputReply: @escaping TestPiTransport.Reply = TestPiTransport.acknowledge) throws -> ChatSessionEngineTests.Fixture {
            let transport = TestPiTransport { command in
                ["prompt", "compact"].contains(command["type"]?.stringValue ?? "") ? inputReply(command) : TestPiTransport.acknowledge(command)
            }
            let pi = TestPiRuntime { options in
                options.mode == .chat ? transport : TestPiTransport(reply: TestPiRuntime.modelsReply([TestPiTransport.model(
                    provider: "openai",
                    id: "gpt-test"
                )]))
            }
            let store = try ChatThreadStore(dbQueue: AppDatabaseManager(path: ":memory:").dbQueue)
            let chat = ChatSessionEngine(
                runtime: pi.service, historyStore: store,
                workingDirectory: PiWorkingDirectory(override: pi.rootURL.appending(path: "work")),
                agentLocator: PiAgentDirectoryLocator(applicationSupportURL: pi.rootURL),
                mcpExecutableURL: URL(filePath: "/usr/bin/true"), mcpSettings: { .init() }, fileAccessSettings: { .init() }
            )
            return .init(pi: pi, chat: chat, chatTransport: transport, store: store)
        }
    }
#endif
