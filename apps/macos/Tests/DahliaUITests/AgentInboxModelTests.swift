import DahliaFoundation
import DahliaStorage
@testable import DahliaDomain
#if canImport(Testing)
    import Foundation
    import GRDB
    import Testing
    @testable import DahliaAI
    @testable import DahliaUI

    @MainActor
    struct AgentInboxModelTests {
        @Test func combinesAgentsInGlobalOrderAndLoadsOlderPages() async throws {
            let count = AgentInboxModel.pageSize + 3
            let (queue, senders, expected) = try await Task.detached {
                let queue = try AppDatabaseManager(path: ":memory:").dbQueue
                let agents = try queue.write { db in
                    try [AgentRecord.insertForTest(name: "Planner", in: db), AgentRecord.insertForTest(name: "Researcher", in: db)]
                }
                var items: [AgentItemRecord] = []
                for index in 0 ..< count {
                    try items.append(AgentInboxService(dbQueue: queue, agentID: agents[index % 2].id)
                        .createItem(kind: "report", title: "Report \(index)", now: Date(timeIntervalSince1970: Double(index / 2))))
                }
                let closed = try AgentInboxService(dbQueue: queue, agentID: agents[0].id).createItem(kind: "report", title: "Already seen")
                try AgentInboxService(dbQueue: queue).dismiss(itemID: closed.id, revision: closed.revision)
                return (queue, agents, items.sorted { $0.createdAt == $1.createdAt ? $0.id > $1.id : $0.createdAt > $1.createdAt })
            }.value
            let model = AgentInboxModel(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service))
            let first = Task { await model.observe(in: AgentInboxService(dbQueue: queue)) }
            try #require(await pollUntil { model.hasLoaded })
            #expect(model.items.map(\.id) == expected.prefix(AgentInboxModel.pageSize).map(\.id))
            #expect(model.hasMoreItems)
            #expect(Set(model.items.map(\.agentID)) == Set(senders.map(\.id)))
            #expect(model.agents[senders[0].id]?.name == "Planner")
            #expect(model.agents[senders[1].id]?.avatar == senders[1].avatar)
            model.answers[expected[0].id] = "Draft answer"
            first.cancel()
            await first.value
            model.loadMoreItems()
            let second = Task { await model.observe(in: AgentInboxService(dbQueue: queue)) }
            defer { second.cancel() }
            #expect(await pollUntil { model.items.count == count && !model.hasMoreItems })
            #expect(model.items.map(\.id) == expected.map(\.id))
            #expect(model.answers[expected[0].id] == "Draft answer")

            try await Task.detached {
                try queue.write { db in
                    var agent = senders[0]
                    agent.name = "Renamed planner"
                    try agent.update(db)
                }
            }.value
            #expect(await pollUntil { model.agents[senders[0].id]?.name == "Renamed planner" })
            _ = try await Task.detached { try queue.write { try senders[0].delete($0) } }.value
            #expect(await pollUntil { model.agents[senders[0].id] == nil && model.items.allSatisfy { $0.agentID == senders[1].id } })
        }

        @Test func repliesAndDismissalsReachTheirOwnAgent() async throws {
            let (queue, first, second, question, suggestion, report) = try await Task.detached {
                let queue = try AppDatabaseManager(path: ":memory:").dbQueue
                let agents = try queue.write { db in
                    try [AgentRecord.insertForTest(name: "First", in: db), AgentRecord.insertForTest(name: "Second", in: db)]
                }
                let first = AgentInboxService(dbQueue: queue, agentID: agents[0].id)
                let second = AgentInboxService(dbQueue: queue, agentID: agents[1].id)
                return try (
                    queue,
                    first,
                    second,
                    first.createItem(kind: "question", title: "When?", options: ["Today", "Tomorrow"]),
                    second.createItem(kind: "suggestion", title: "Prepare a draft?"),
                    second.createItem(kind: "report", title: "Ready")
                )
            }.value
            let service = ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            await service.orchestrator.configureHistory(AgentDirectoryStore(database: queue))
            let model = AgentInboxModel(service: service)
            let observation = Task { await model.observe(in: AgentInboxService(dbQueue: queue)) }
            defer { observation.cancel() }
            try #require(await pollUntil { model.items.count == 3 })
            await model.answer(question, with: "Today")
            await model.answer(suggestion, with: L10n.agentBotAccepted)
            await model.dismiss(report)
            #expect(await pollUntil { model.items.isEmpty })
            let (firstEvents, secondEvents) = try await Task.detached { try (first.inbox().events, second.inbox().events) }.value
            #expect(firstEvents.count == 1 && firstEvents.first?.agentID == first.agentID)
            #expect(firstEvents.first?.note.contains("Today") == true)
            #expect(secondEvents.count == 1 && secondEvents.first?.agentID == second.agentID)
            #expect(secondEvents.first?.note.contains(suggestion.title) == true)
            #expect(model.error == nil)
        }

        @Test(arguments: [false, true])
        func reloadKeepsFailedActionVisibleUntilOriginalActionSucceeds(dismiss: Bool) async throws {
            let (queue, question, report) = try await Task.detached {
                let queue = try AppDatabaseManager(path: ":memory:").dbQueue
                let agent = try queue.write { try AgentRecord.insertForTest(in: $0) }
                let inbox = AgentInboxService(dbQueue: queue, agentID: agent.id)
                return try (queue, inbox.createItem(kind: "question", title: "Question"), inbox.createItem(kind: "report", title: "Report"))
            }.value
            let service = ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service)
            let model = AgentInboxModel(service: service)
            model.answers[question.id] = "Keep this"
            if dismiss { await model.dismiss(question) } else { await model.answer(question, with: "Keep this") }
            let failure = try #require(model.actionErrors[question.id])
            model.retry()
            let observation = Task { await model.observe(in: AgentInboxService(dbQueue: queue)) }
            defer { observation.cancel() }
            try #require(await pollUntil { model.hasLoaded })
            #expect(model.error == nil && model.actionErrors[question.id] == failure)
            #expect(model.answers[question.id] == "Keep this")
            await service.orchestrator.configureHistory(AgentDirectoryStore(database: queue))
            await model.dismiss(report)
            #expect(model.actionErrors[question.id] == failure)
            if dismiss { await model.dismiss(question) } else { await model.answer(question, with: "Keep this") }
            #expect(model.actionErrors[question.id] == nil && model.answers[question.id] == nil)
            #expect(await pollUntil { model.items.isEmpty })
        }

        @Test func failedReplyKeepsTheDraftAndCancelledObservationDoesNotPublish() async throws {
            let (queue, question) = try await Task.detached {
                let queue = try AppDatabaseManager(path: ":memory:").dbQueue
                let agent = try queue.write { try AgentRecord.insertForTest(in: $0) }
                return try (queue, AgentInboxService(dbQueue: queue, agentID: agent.id).createItem(kind: "question", title: "Question"))
            }.value
            // No configured history: the write fails without touching a user's environment.
            let model = AgentInboxModel(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service))
            model.answers[question.id] = "Keep this"
            await model.answer(question, with: "Keep this")
            #expect(model.actionErrors[question.id] != nil && !model.isBusy)
            #expect(model.answers[question.id] == "Keep this")
            let observation = Task {
                withUnsafeCurrentTask { $0?.cancel() }
                await model.observe(in: AgentInboxService(dbQueue: queue))
            }
            await observation.value
            #expect(!model.hasLoaded && model.items.isEmpty)
        }
    }
#endif
