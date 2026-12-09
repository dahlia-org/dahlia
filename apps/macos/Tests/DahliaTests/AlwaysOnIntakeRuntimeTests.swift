import DahliaStorage
@testable import DahliaAI
@testable import DahliaDomain
#if canImport(Testing)
    import DahliaFoundation
    import Foundation
    import GRDB
    import Synchronization
    import Testing
    @testable import Dahlia
    @testable import DahliaUI

    extension AlwaysOnRuntimeTests {
        @Suite(.timeLimit(.minutes(1)))
        struct AlwaysOnIntakeRuntimeTests {
            private struct Fixture {
                let pi: TestPiRuntime
                let service: ChatSessionEngine
                let db: any DatabaseWriter
                let source: String
                let transports: TestPiTransportLog
            }

            private static let twoItems: JSONValue = .object(["items": .array([
                .object([
                    "key": .string("m1"),
                    "note": .string("Reply needed"),
                    "topic": .string("t1"),
                    "url": .string("https://mail.example.com/m1"),
                ]),
                .object(["key": .string("m2"), "note": .string("Reply needed"), "topic": .string("t2")]),
            ])])

            /// Like real Pi, the fake makes each bridge call in turn and settles only after Dahlia answered the last one.
            private func fixture(
                calls: [(String, JSONValue)],
                ending: [JSONValue],
                service: String = "system.ai.gmail",
                registryChange: String? = nil,
                readSucceeded: Bool = true,
                acknowledgesPrompt: Bool = true,
                pausesActivation: Bool = false,
                onMCPSettings: @escaping @Sendable (PiRuntimeContextStore) -> Void = { _ in },
                waitForIntakeTimeout: @escaping @Sendable () async throws -> Void = { try await Task.sleep(for: .seconds(600)) }
            ) throws -> Fixture {
                let calls = readSucceeded ? [("intakeSeen", JSONValue.object(["ids": .array([])]))] + calls : calls
                let provider = AppAccount.key
                let gateway = AgentMCPProvider(workspaceURL: URL(string: "https://dbc-1.cloud.databricks.com")!)
                let settings = AgentMCPSettings(
                    providers: [gateway], servers: [
                        AgentMCPServer(id: .v7(), name: "gmail", providerID: gateway.id, service: service),
                        AgentMCPServer(
                            id: .v7(),
                            name: "unrelated",
                            providerID: nil,
                            service: "unrelated",
                            direct: .init(command: "unrelated-command")
                        ),
                    ]
                )
                let registry = Mutex(settings)
                @Sendable func replaceRegistration(_ settings: inout AgentMCPSettings) {
                    settings.servers = [AgentMCPServer(id: .v7(), name: "gmail", providerID: gateway.id, service: service)]
                }
                if registryChange == "before" { registry.withLock { replaceRegistration(&$0) } }
                let transports = TestPiTransportLog()
                let contextStore = PiRuntimeContextStore()
                let pi = TestPiRuntime(contextStore: contextStore) { _ in
                    if pausesActivation { contextStore.beginActivation() }
                    if registryChange == "during" { registry.withLock { replaceRegistration(&$0) } }
                    let transport = TestPiTransport { command in
                        switch command["type"]?.stringValue {
                        case "extension_ui_response":
                            let answered = Int(command["id"]?.stringValue?.dropFirst() ?? "") ?? 0
                            return answered < calls.count
                                ? [TestPiTransport.bridgeRequest(id: "r\(answered + 1)", method: calls[answered].0, payload: calls[answered].1)]
                                : ending
                        case "get_commands":
                            return [TestPiTransport.response(id: command["id"] ?? .null, data: .object(["commands": .array([])]))]
                        case "prompt":
                            return acknowledgesPrompt ? [
                                TestPiTransport.response(id: command["id"] ?? .null),
                                TestPiTransport.bridgeRequest(id: "r1", method: calls[0].0, payload: calls[0].1),
                            ] : []
                        default: return command["id"].map { [TestPiTransport.response(id: $0)] } ?? []
                        }
                    }
                    transports.append(transport)
                    return transport
                }
                let db = try AppDatabaseManager(path: ":memory:").dbQueue
                let source = UUID.v7().uuidString
                try db.write {
                    let agent = try AgentRecord.insertForTest(in: $0)
                    try AgentSourceRecord(
                        id: source, agentID: agent.id, name: "Mail", server: "gmail", instructions: "Unread mail",
                        intervalMinutes: 15, allowedSenders: "[]", cursor: nil, enabled: true,
                        lastIntakeAt: nil, createdAt: .now, updatedAt: .now, connectionID: settings.connectionID(for: "gmail")!
                    ).insert($0)
                }
                let chat = ChatSessionEngine(
                    runtime: pi.service, historyStore: ChatThreadStore(dbQueue: db),
                    agentLocator: PiAgentDirectoryLocator(applicationSupportURL: pi.rootURL), mcpSettings: {
                        onMCPSettings(contextStore)
                        return registry.withLock { $0 }
                    },
                    waitForIntakeTimeout: waitForIntakeTimeout
                )
                return Fixture(pi: pi, service: chat, db: db, source: source, transports: transports)
            }

            private func drain(_ fixture: Fixture, at now: Date = .now) async {
                await fixture.service.orchestrator.drainAlwaysOn(now: now)
                await fixture.service.orchestrator.intakeTask?.value
            }

            private func expectTransportClosed(_ transport: TestPiTransport) async throws {
                let clock = ContinuousClock()
                let limit = clock.now.advanced(by: .seconds(5))
                while await !transport.isClosed, clock.now < limit {
                    try await Task.sleep(for: .milliseconds(1))
                }
                #expect(await transport.isClosed)
            }

            private func saved(_ fixture: Fixture) async throws -> (AgentSourceRecord, [AgentSystemRunRecord], [AgentEventRecord]) {
                try await fixture.db.read { db in
                    try (
                        #require(try AgentSourceRecord.fetchOne(db, key: fixture.source)),
                        // The Router also runs once intake recorded events; these tests look at intake alone.
                        AgentSystemRunRecord.fetchAll(db, sql: "SELECT * FROM agent_system_runs WHERE task='intake' ORDER BY startedAt, id"),
                        AgentEventRecord.fetchAll(db, sql: "SELECT * FROM agent_event_inbox ORDER BY key")
                    )
                }
            }

            private func expectReadPosition(_ source: AgentSourceRecord, runs: [AgentSystemRunRecord], complete: Bool) throws {
                let boundary = complete ? try #require(runs.last).startedAt : try #require(runs.first).startedAt.addingTimeInterval(-86400)
                #expect(source.cursor == ISO8601DateFormatter().string(from: boundary))
                #expect((source.lastIntakeAt != nil) == complete)
            }

            @Test func observedSourceLinksReachOnlyTheMatchingEventAndRun() async throws {
                let link = "https://mail.google.com/mail/u/0/#all/19abc"
                let items: [JSONValue] = ["19abc", "other"].map { key in
                    .object([
                        "key": .string(key), "note": .string("Reply needed"),
                        "url": .string(link),
                    ])
                }
                let selected: JSONValue = .object(["items": .array(items)])
                let fixture = try fixture(calls: [
                    ("intakeSeen", .object([
                        "ids": .array([.string("19abc")]),
                        "links": .object(["19abc": .string(link), "other": .string("https://unseen.example")]),
                    ])),
                    ("eventRecord", selected),
                ], ending: [TestPiTransport.assistantEnd("Read"), TestPiTransport.settled()])
                defer { try? FileManager.default.removeItem(at: fixture.pi.rootURL) }
                await drain(fixture)
                let (_, _, events) = try await saved(fixture)
                #expect(events.first?.url == link)
                #expect(try #require(events.first { $0.key == "other" }).url == nil)

                let next = try self.fixture(
                    calls: [("eventRecord", selected)],
                    ending: [TestPiTransport.assistantEnd("Read"), TestPiTransport.settled()]
                )
                defer { try? FileManager.default.removeItem(at: next.pi.rootURL) }
                await drain(next)
                let (_, _, nextEvents) = try await saved(next)
                #expect(nextEvents.first?.url == nil)
            }

            @Test func slackLinksReachOnlyTheirQualifiedEventKey() async throws {
                let link = "https://team.slack.com/archives/C123/p1700000000123456"
                let fixture = try fixture(calls: [
                    ("intakeSeen", .object([
                        "ids": .array([.string("1700000000.123456")]),
                        "links": .object(["1700000000.123456": .string(link), "C123/1700000000.123456": .string(link)]),
                    ])),
                    ("eventRecord", .object(["items": .array([
                        .object(["key": .string("C123/1700000000.123456"), "note": .string("Reply needed"), "url": .string(link)]),
                        .object(["key": .string("any-key"), "note": .string("Other item"), "url": .string(link)]),
                    ])])),
                ], ending: [TestPiTransport.assistantEnd("Read"), TestPiTransport.settled()])
                defer { try? FileManager.default.removeItem(at: fixture.pi.rootURL) }
                await drain(fixture)
                let (_, _, events) = try await saved(fixture)
                #expect(try #require(events.first { $0.key == "C123/1700000000.123456" }).url == link)
                #expect(try #require(events.first { $0.key == "any-key" }).url == nil)
            }

            @Test(arguments: ["success", "unauthorized", "refused", "mcpError"])
            func readPositionMovesOnlyAfterACleanRun(scenario: String) async throws {
                var calls = [
                    ("intakeSeen", JSONValue.object(["ids": .array([.string("m1"), .string("m2")])])),
                    (
                        "eventRecord",
                        scenario == "refused" ? .object(["items": .array([.object(["subject": .string("no id")])])]) : Self.twoItems
                    ),
                ]
                if scenario == "mcpError" { calls.insert(("intakeReadFailed", .object([:])), at: 0) }
                let ending = scenario == "unauthorized"
                    ? [TestPiTransport.assistantEnd("", stopReason: "error", errorMessage: "401 Unauthorized"), TestPiTransport.settled()]
                    : [TestPiTransport.assistantEnd("Recorded."), TestPiTransport.settled()]
                let fixture = try fixture(calls: calls, ending: ending)
                defer { try? FileManager.default.removeItem(at: fixture.pi.rootURL) }

                await drain(fixture)

                let launch = try #require(fixture.pi.launches.all.first { $0.profile == .intake })
                #expect(launch.profile == .intake && launch.arguments.contains("event_record,mcp__gmail__*"))
                // The procedure comes from the bundled skill, which the request names first.
                let skill = try #require(launch.arguments.firstIndex(of: "--skill").map { launch.arguments[$0 + 1] })
                #expect(skill == PiBundle.intakeSkillURL(resources: .application)?.path && FileManager.default
                    .fileExists(atPath: skill + "/SKILL.md"))
                var prompts: [String] = []
                for transport in fixture.transports.all {
                    prompts += await transport.commands.filter { $0["type"]?.stringValue == "prompt" }.compactMap { $0["message"]?.stringValue }
                }
                #expect(prompts.first?.hasPrefix("/skill:intake Source: Mail\nWhat to read: Unread mail\n") == true)
                #expect(launch.environment["DAHLIA_PI_MCP_SERVERS"] == #"["gmail"]"#)
                let configuration = try #require(launch.environment["DAHLIA_PI_MCP_CONFIG"])
                #expect(configuration.contains("gmail") && !configuration.contains("unrelated"))
                let (source, runs, events) = try await saved(fixture)
                let run = try #require(runs.first)
                #expect(run.task == "intake" && run.finishedAt != nil)
                #expect(events.count == (scenario == "refused" ? 0 : 2))
                if scenario == "success" {
                    #expect(run.status == "completed" && source.cursor != nil && source.lastIntakeAt != nil)
                    // Gmail results carry no link; one is built from the thread ID when the model gives none.
                    #expect(events.map(\.topic) == ["t1", "t2"])
                } else {
                    #expect(run.status == "failed" && source.lastIntakeAt == nil)
                }
                try expectReadPosition(source, runs: runs, complete: scenario == "success")
                // A failed Source waits for its interval instead of running again on the next tick.
                await fixture.service.orchestrator.drainAlwaysOn()
                #expect(await fixture.service.orchestrator.intakeTask == nil && fixture.pi.launches.all.count { $0.profile == .intake } == 1)
            }

            @Test(arguments: ["before", "during"])
            func aReusedMCPNameCannotRebindAnExistingSource(change: String) async throws {
                let fixture = try fixture(
                    calls: [("eventRecord", Self.twoItems)], ending: [TestPiTransport.assistantEnd("Recorded."), TestPiTransport.settled()],
                    registryChange: change
                )
                defer { try? FileManager.default.removeItem(at: fixture.pi.rootURL) }
                await drain(fixture)
                let (source, runs, events) = try await saved(fixture)
                #expect(source.cursor == nil && source.lastIntakeAt == nil && events.isEmpty)
                #expect(runs.map(\.status) == ["interrupted"])
                #expect(fixture.pi.launches.all.count == (change == "before" ? 0 : 1))
            }

            @Test(arguments: [false, true])
            func anEmptyReadAndAnAnswerWithoutReadingHaveDifferentOutcomes(read: Bool) async throws {
                let fixture = try fixture(
                    calls: [("eventRecord", .object(["items": .array([])]))],
                    ending: [TestPiTransport.assistantEnd("No messages."), TestPiTransport.settled()], readSucceeded: read
                )
                defer { try? FileManager.default.removeItem(at: fixture.pi.rootURL) }
                await drain(fixture)
                let (source, runs, _) = try await saved(fixture)
                try expectReadPosition(source, runs: runs, complete: read)
                #expect(runs.map(\.status) == [read ? "completed" : "failed"])
            }

            @Test func sourceReadErrorsNeverUseTheMismatchSkipEscape() async throws {
                let fixture = try fixture(
                    calls: [("intakeReadFailed", .object([:])), ("eventRecord", Self.twoItems)],
                    ending: [TestPiTransport.assistantEnd("Could not read another page."), TestPiTransport.settled()]
                )
                defer { try? FileManager.default.removeItem(at: fixture.pi.rootURL) }
                let start = Date.now
                for attempt in 0 ... 3 {
                    await drain(fixture, at: start.addingTimeInterval(Double(attempt) * 1200))
                }
                let (source, runs, events) = try await saved(fixture)
                #expect(runs.count == 3 + 1 && runs.allSatisfy { $0.status == "failed" })
                try expectReadPosition(source, runs: runs, complete: false)
                #expect(events.count == 2)
            }

            @Test func eachIntakeIsAFreshSessionTurnOfTheSourcesReadOnlyThread() async throws {
                let fixture = try fixture(calls: [
                    ("intakeSeen", .object(["ids": .array([.string("m1"), .string("m2")])])), ("eventRecord", Self.twoItems),
                ], ending: [TestPiTransport.assistantEnd("Recorded."), TestPiTransport.settled()])
                defer { try? FileManager.default.removeItem(at: fixture.pi.rootURL) }
                let now = Date.now
                await drain(fixture, at: now)
                await drain(fixture, at: now.addingTimeInterval(1200))

                let thread = try await fixture.service.loadThread(id: fixture.source)
                #expect(thread.title == "intake-mail" && thread.isReadOnly && thread.intakeContext != nil)
                #expect(thread.intakeContext?.sourceName == "Mail")
                // Both runs stay in the one thread, each opening a new Pi session there.
                #expect(thread.messages.filter { $0.role == .user }.map(\.startsFreshSession) == [true, true])
                let launches = fixture.pi.launches.all.filter { $0.profile == .intake }
                #expect(launches.count == 2 && launches.allSatisfy {
                    $0.arguments.contains("--session-id") && !$0.arguments.contains("--no-session")
                })
                let sessionIDs = launches.compactMap { launch in
                    launch.arguments.firstIndex(of: "--session-id").map { launch.arguments[$0 + 1] }
                }
                #expect(Set(sessionIDs).count == 2 && !sessionIDs.contains(fixture.source))
                #expect(try ChatThreadStore(dbQueue: fixture.db).piSessionID(threadID: fixture.source) == sessionIDs.last)
                let runs = try await fixture.db.read {
                    try ChatRunRecord.fetchAll($0, sql: "SELECT * FROM chat_runs WHERE threadID=?", arguments: [fixture.source])
                }
                #expect(runs.count == 2 && runs.allSatisfy { $0.origin == "intake" && $0.profile == "intake" && $0.status == "completed" })
                #expect(try await fixture.service.listThreads(cursor: nil).threads.isEmpty)
                await #expect(throws: (any Error).self) {
                    _ = try await fixture.service.send(threadID: fixture.source, inputs: [.text("Hello")], model: nil, effort: "")
                }

                try AgentInboxService(dbQueue: fixture.db, agentID: "").deleteSource(id: fixture.source)
                #expect(try await fixture.db.read { try ChatThreadRecord.fetchOne($0, key: fixture.source) } == nil)
            }

            @Test func displayReaderOverflowDoesNotEndIntake() async throws {
                let fixture = try fixture(calls: [("eventRecord", Self.twoItems)], ending: [])
                defer { try? FileManager.default.removeItem(at: fixture.pi.rootURL) }
                await fixture.service.orchestrator.drainAlwaysOn()
                let transport = await fixture.transports.transport(at: 0)
                _ = await transport.command { $0["type"] == .string("extension_ui_response") && $0["id"] == .string("r2") }
                let attached = try await fixture.service.attach(threadID: fixture.source)
                #expect(attached?.snapshot?.intakeContext?.sourceName == "Mail")
                await fixture.service.overflowIntakeDisplayReaders(threadID: fixture.source)
                await transport.emit(TestPiTransport.assistantEnd("Recorded."))
                await transport.emit(TestPiTransport.settled())
                await fixture.service.orchestrator.intakeTask?.value

                let (source, runs, events) = try await saved(fixture)
                #expect(runs.last?.status == "completed" && events.count == 2)
                try expectReadPosition(source, runs: runs, complete: true)
            }

            @Test(arguments: [false, true])
            func intakeDeadlineCoversStartupAndAPromptThatIsNeverAcknowledged(pausesActivation: Bool) async throws {
                let (deadline, trigger) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
                defer { trigger.finish() }
                let fixture = try fixture(
                    calls: [],
                    ending: [],
                    acknowledgesPrompt: false,
                    pausesActivation: pausesActivation,
                    waitForIntakeTimeout: {
                        for await _ in deadline {
                            return
                        }
                    }
                )
                defer { try? FileManager.default.removeItem(at: fixture.pi.rootURL) }
                await fixture.service.orchestrator.drainAlwaysOn()
                let transport = await fixture.transports.transport(at: 0)
                _ = await transport.command(pausesActivation ? "get_state" : "prompt")
                trigger.yield(())
                await fixture.service.orchestrator.intakeTask?.value

                try await expectTransportClosed(transport)
                #expect(await fixture.service.orchestrator.intakeTask == nil)
                fixture.pi.contextStore.apply()
                if pausesActivation { #expect(await transport.commands.allSatisfy { $0["type"] != .string("prompt") }) }
                let (source, runs, _) = try await saved(fixture)
                #expect(runs.last?.status != "running")
                if pausesActivation { #expect(source.cursor == nil) } else { try expectReadPosition(source, runs: runs, complete: false) }
            }

            @Test func intakeDeadlineWhileWaitingForSettleIsInterrupted() async throws {
                let (deadline, trigger) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
                defer { trigger.finish() }
                let fixture = try fixture(calls: [], ending: [], waitForIntakeTimeout: {
                    for await _ in deadline {
                        return
                    }
                })
                defer { try? FileManager.default.removeItem(at: fixture.pi.rootURL) }
                await fixture.service.orchestrator.drainAlwaysOn()
                let transport = await fixture.transports.transport(at: 0)
                _ = await transport.command { $0["type"] == .string("extension_ui_response") && $0["id"] == .string("r1") }
                // Registration proves prompt acknowledgement returned and awaitIntake is consuming state updates.
                let clock = ContinuousClock()
                let limit = clock.now.advanced(by: .seconds(5))
                while await fixture.service.stateReaders.isEmpty, clock.now < limit {
                    try await Task.sleep(for: .milliseconds(1))
                }
                try #require(await !fixture.service.stateReaders.isEmpty)
                let task = try #require(await fixture.service.orchestrator.intakeTask)
                let before = try await saved(fixture).0
                trigger.yield(())
                await task.value

                let (source, runs, _) = try await saved(fixture)
                #expect(runs.last?.status == "interrupted")
                #expect(runs.last?.finishedAt != nil)
                #expect(source.cursor == before.cursor)
                try expectReadPosition(source, runs: runs, complete: false)
                let status = try await fixture.db.read { db in
                    try String.fetchOne(
                        db,
                        sql: "SELECT status FROM chat_runs WHERE threadID=? ORDER BY createdAt DESC LIMIT 1",
                        arguments: [fixture.source]
                    )
                }
                #expect(status == "interrupted")
                #expect(await fixture.service.orchestrator.intakeTask == nil)
                try await expectTransportClosed(transport)
            }

            @Test func intakeDeadlineCancelsPreparationBeforeOpeningExists() async throws {
                let (preparation, paused) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
                let (deadline, trigger) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
                defer { paused.finish()
                    trigger.finish()
                }
                let settingsReads = Mutex(0)
                let fixture = try fixture(calls: [], ending: [], onMCPSettings: { context in
                    // The third snapshot is the last source validation, before fresh-session preparation.
                    let pause = settingsReads.withLock { $0 += 1
                        return $0 == 3
                    }
                    if pause {
                        context.beginActivation()
                        paused.yield(())
                    }
                }, waitForIntakeTimeout: {
                    for await _ in deadline {
                        return
                    }
                })
                defer { try? FileManager.default.removeItem(at: fixture.pi.rootURL) }
                await fixture.service.orchestrator.drainAlwaysOn()
                for await _ in preparation {
                    break
                }
                let task = try #require(await fixture.service.orchestrator.intakeTask)
                #expect(fixture.transports.all.isEmpty)
                trigger.yield(())
                await task.value

                #expect(await fixture.service.orchestrator.intakeTask == nil)
                let (source, runs, _) = try await saved(fixture)
                #expect(runs.last?.status == "interrupted")
                #expect(runs.last?.finishedAt != nil)
                #expect(source.cursor == nil)
                #expect(fixture.transports.all.isEmpty)
                fixture.pi.contextStore.apply()
            }

            @Test(arguments: ["sourceDeleted", "agentDeleted", "revisionChanged"])
            func staleSourceCannotCreateAnIntakeThread(change: String) async throws {
                let fixture = try fixture(calls: [], ending: [])
                defer { try? FileManager.default.removeItem(at: fixture.pi.rootURL) }
                let source = try await fixture.db.read { try #require(try AgentSourceRecord.fetchOne($0, key: fixture.source)) }
                try await fixture.db.write { db in
                    switch change {
                    case "sourceDeleted": _ = try AgentSourceRecord.deleteOne(db, key: source.id)
                    case "agentDeleted": _ = try AgentRecord.deleteOne(db, key: source.agentID)
                    default: try db.execute(sql: "UPDATE agent_event_sources SET revision=revision+1 WHERE id=?", arguments: [source.id])
                    }
                    #expect(throws: AgentInboxService.Failure.self) { try AgentInboxService.intakeThread(source, now: .now, in: db) }
                    #expect(try ChatThreadRecord.fetchOne(db, key: source.id) == nil)
                }
            }

            @Test func aDisabledSourceStillOpensItsIntakeThread() async throws {
                let fixture = try fixture(calls: [], ending: [])
                defer { try? FileManager.default.removeItem(at: fixture.pi.rootURL) }
                try await fixture.db.write { try $0.execute(sql: "UPDATE agent_event_sources SET enabled=0 WHERE id=?", arguments: [fixture.source]) }
                #expect(try await fixture.service.orchestrator.intakeThread(sourceID: fixture.source) == fixture.source)
            }

            @Test func intakeToolLimitClosesTheProcessWithoutWaitingForSettle() async throws {
                let fixture = try fixture(calls: [], ending: (0 ..< 101).map { index in
                    .object([
                        "type": .string("tool_execution_start"), "toolName": .string("mcp__gmail__read"),
                        "toolCallId": .string("call-\(index)"),
                    ])
                })
                defer { try? FileManager.default.removeItem(at: fixture.pi.rootURL) }
                await drain(fixture)
                let transport = await fixture.transports.transport(at: 0)
                _ = await transport.command { _ in false } // Closing wakes pending command readers.
                #expect(await transport.isClosed)
                let (source, runs, _) = try await saved(fixture)
                #expect(runs.last?.status == "failed")
                try expectReadPosition(source, runs: runs, complete: false)
            }

            @Test func recordingCapSpansBatchesAndTheNextRunDrainsTheRemainder() async throws {
                func payload(_ range: Range<Int>) -> JSONValue {
                    .object(["items": .array(range.map { .object(["key": .string("m\($0)"), "note": .string("Needs reply")]) })])
                }
                let fixture = try fixture(calls: [
                    ("intakeSeen", .object(["ids": .array((0 ..< 35).map { .string("m\($0)") })])),
                    ("eventRecord", payload(0 ..< 15)), ("eventRecord", payload(10 ..< 35)),
                ], ending: [TestPiTransport.assistantEnd("Selected."), TestPiTransport.settled()])
                defer { try? FileManager.default.removeItem(at: fixture.pi.rootURL) }
                let now = Date.now
                await drain(fixture, at: now)
                let first = try await saved(fixture)
                let floor = ISO8601DateFormatter().string(from: now.addingTimeInterval(-86400))
                #expect(first.0.cursor == floor && first.0.lastReadCount == 35 && first.0.lastRecordedCount == 20)
                #expect(first.2.count == 20)
                await drain(fixture, at: now.addingTimeInterval(1200))
                let second = try await saved(fixture)
                #expect(second.0.cursor != nil && second.0.lastReadCount == 35 && second.0.lastRecordedCount == 15)
                #expect(second.2.count == 35 && second.1.allSatisfy { $0.status == "completed" })
                let oldestUnrecorded = now.addingTimeInterval(-86400 + 60)
                #expect(oldestUnrecorded < now.addingTimeInterval(1200 - 86400))
                var prompts: [String] = []
                for transport in fixture.transports.all {
                    let commands = await transport.commands
                    prompts += commands.filter { $0["type"]?.stringValue == "prompt" }.compactMap { $0["message"]?.stringValue }
                }
                #expect(prompts.count == 2 && prompts.allSatisfy { $0.contains("since " + floor) })
                #expect(second.0.cursor == ISO8601DateFormatter().string(from: now.addingTimeInterval(1200)))
            }

            private func page(_ cursor: String = "", next: String = "", key: String = "query", more: Bool = false) -> (String, JSONValue) {
                ("intakeSeen", .object(["ids": .array([]), "pages": .array([.object([
                    "requestKey": .string("\(key)|\(cursor)"),
                    "nextRequestKey": .string(next.isEmpty ? "" : "\(key)|\(next)"),
                    "root": .bool(cursor.isEmpty), "hasMore": .bool(more),
                ])])]))
            }

            @Test(arguments: ["open", "complete", "unrelated", "missingCursor", "cycle", "orphan", "outOfOrder", "repeatedRoot"])
            func everyObservedQueryMustReachItsLastPage(scenario: String) async throws {
                var pages = [page(next: "p2", more: true)]
                switch scenario {
                case "complete": pages.append(page("p2"))
                case "unrelated": pages.append(page(key: "other query"))
                case "missingCursor": pages = [page(more: true)]
                case "cycle": pages.append(page("p2", next: "p2", more: true))
                case "orphan": pages = [page("p2")]
                case "outOfOrder": pages.insert(page("p2"), at: 0)
                case "repeatedRoot": pages.append(page())
                default: break
                }
                let fixture = try fixture(
                    calls: pages + [("eventRecord", Self.twoItems)],
                    ending: [TestPiTransport.assistantEnd("Recorded every item on this page."), TestPiTransport.settled()]
                )
                defer { try? FileManager.default.removeItem(at: fixture.pi.rootURL) }
                let complete = ["complete", "outOfOrder"].contains(scenario)
                let start = Date.now
                // Incomplete pagination must never use the record-mismatch escape after repeated attempts.
                for attempt in 0 ... (complete ? 0 : 3) {
                    await drain(fixture, at: start.addingTimeInterval(Double(attempt) * 1200))
                }
                let (source, runs, events) = try await saved(fixture)
                try expectReadPosition(source, runs: runs, complete: complete)
                #expect(runs.count == (complete ? 1 : 3 + 1))
                #expect(runs
                    .allSatisfy {
                        $0.status == (complete ? "completed" : "failed") && (complete || $0.report.contains("The Source read did not complete"))
                    })
                #expect(events.count == 2)
            }

            @Test(arguments: [false, true])
            func distinctRequestsCompleteIndependently(missingSmallPage: Bool) async throws {
                // Keys represent complete opaque requests, including page size and any other search argument.
                var pages = [
                    page(next: "p2", key: "same-query-size-1", more: true),
                    page(key: "same-query-size-100"),
                    page(key: "same-query-size-100-another-filter"),
                ]
                if !missingSmallPage { pages.append(page("p2", key: "same-query-size-1")) }
                let fixture = try fixture(
                    calls: pages + [("eventRecord", Self.twoItems)],
                    ending: [TestPiTransport.assistantEnd("Every returned item recorded."), TestPiTransport.settled()]
                )
                defer { try? FileManager.default.removeItem(at: fixture.pi.rootURL) }
                await drain(fixture)
                let (source, runs, events) = try await saved(fixture)
                try expectReadPosition(source, runs: runs, complete: !missingSmallPage)
                #expect(runs.map(\.status) == [missingSmallPage ? "failed" : "completed"])
                #expect(events.count == 2)
            }

            @Test(arguments: ["queryMismatch", "cursorMismatch", "conflictingNext", "independent", "exact"])
            func requestIdentityPreservesUnicodeBytes(scenario: String) async throws {
                let composed = "caf\u{E9}"
                let decomposed = "cafe\u{301}"
                #expect(composed == decomposed && Data(composed.utf8) != Data(decomposed.utf8))
                var pages = [page(next: "p2", key: composed), page("p2", key: composed)]
                switch scenario {
                case "queryMismatch": pages = [page(next: "p2", key: composed), page("p2", key: decomposed)]
                case "cursorMismatch": pages = [page(next: composed), page(decomposed)]
                case "conflictingNext": pages = [page(next: composed), page(next: decomposed), page(decomposed)]
                case "independent":
                    pages = [
                        page(next: "p2", key: composed), page(next: "p3", key: decomposed),
                        page("p2", key: composed), page("p3", key: decomposed),
                    ]
                default: break
                }
                let fixture = try fixture(
                    calls: pages + [("eventRecord", Self.twoItems)],
                    ending: [TestPiTransport.assistantEnd("Recorded."), TestPiTransport.settled()]
                )
                defer { try? FileManager.default.removeItem(at: fixture.pi.rootURL) }
                await drain(fixture)
                let (source, runs, _) = try await saved(fixture)
                let complete = ["independent", "exact"].contains(scenario)
                try expectReadPosition(source, runs: runs, complete: complete)
                #expect(runs.map(\.status) == [complete ? "completed" : "failed"])
            }

            @Test func aLateIntakeCompletionCannotRestoreDeletedHistory() async throws {
                let fixture = try fixture(calls: [], ending: [])
                defer { try? FileManager.default.removeItem(at: fixture.pi.rootURL) }
                await fixture.service.orchestrator.drainAlwaysOn()
                let transport = await fixture.transports.transport(at: 0)
                _ = await transport.command { $0["type"] == .string("extension_ui_response") && $0["id"] == .string("r1") }
                let (source, runs, _) = try await saved(fixture)
                #expect(runs.map(\.status) == ["running"])
                try await fixture.db.write { db in
                    try db.execute(sql: "DELETE FROM agent_system_runs")
                    try db.execute(sql: "DELETE FROM agent_event_sources WHERE id=?", arguments: [source.id])
                }
                await transport.emit(TestPiTransport.assistantEnd("Done."))
                await transport.emit(TestPiTransport.settled())
                await fixture.service.orchestrator.intakeTask?.value
                #expect(try await fixture.db.read { try AgentSystemRunRecord.fetchCount($0) } == 0)
                #expect(try await fixture.db.read { try AgentSourceRecord.fetchCount($0) } == 0)
            }

            /// Listed items left unrecorded, or a batch Dahlia refused, hold the position; the limit keeps intake from stalling.
            @Test(arguments: ["listed", "refused"])
            func selectionCanSkipListedItemsButRefusedBatchesNeverAdvance(scenario: String) async throws {
                let listed = JSONValue.object(["ids": .array(["m1", "m2", "m3"].map(JSONValue.string))])
                let refused = JSONValue.object(["items": .array([.object(["subject": .string("no id")])])])
                let fixture = try fixture(
                    calls: scenario == "listed" ? [("intakeSeen", listed), ("eventRecord", Self.twoItems)] : [("eventRecord", refused)],
                    ending: [TestPiTransport.assistantEnd("Recorded."), TestPiTransport.settled()]
                )
                defer { try? FileManager.default.removeItem(at: fixture.pi.rootURL) }
                let start = Date.now

                for run in 0 ..< 3 - 1 {
                    await drain(fixture, at: start.addingTimeInterval(Double(run) * 1200))
                    let (source, runs, _) = try await saved(fixture)
                    try expectReadPosition(source, runs: runs, complete: scenario == "listed")
                    #expect(runs.last?.status == (scenario == "listed" ? "completed" : "failed"))
                }
                await drain(fixture, at: start.addingTimeInterval(Double(3) * 1200))

                let (source, runs, _) = try await saved(fixture)
                #expect(runs.count == 3 && runs.last?.status == (scenario == "listed" ? "completed" : "failed"))
                try expectReadPosition(source, runs: runs, complete: scenario == "listed")
                #expect(source.lastReadCount == (scenario == "listed" ? 3 : 0))
            }
        }
    }

    fileprivate extension ChatSessionEngine {
        /// A burst on the service actor prevents a display consumer from draining its bounded buffer between deltas.
        func overflowIntakeDisplayReaders(threadID: String) {
            for _ in 0 ..< 300 {
                sessions[threadID]?.turn?.broadcast.yield(.delta(itemID: "burst", text: "x"))
            }
        }
    }
#endif
