import DahliaFoundation
import DahliaStorage
@testable import DahliaDomain
#if canImport(Testing)
    import Foundation
    import GRDB
    import os
    import Testing
    @testable import DahliaAI
    @testable import DahliaUI

    @MainActor
    struct DahliaBotPanelModelTests {
        @Test func openingSettingsSelectsTheTargetAndTabWithoutAView() {
            let panel = DahliaBotPanelModel(
                service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                runtime: TestPiRuntime { _ in TestPiTransport() }.service
            )
            // The root owns this model before the panel's view exists, and across its recreation.
            panel.open(agentID: "first", tab: .settings)
            #expect(panel.agentID == "first" && panel.tab == .settings)
            for previous in DahliaBotPanelModel.Tab.allCases {
                panel.tab = previous
                panel.open(agentID: "first", tab: .settings)
                #expect(panel.tab == .settings)
                panel.open(agentID: "other", tab: .settings)
                #expect(panel.agentID == "other" && panel.tab == .settings)
            }
            panel.tab = .events
            panel.open(agentID: "first", tab: nil)
            #expect(panel.tab == .events) // Generic agent navigation does not force Settings.
        }

        @Test func removingAScheduleOrChangingAgentsClearsItsEditorOutsideSettings() {
            let runtime = TestPiRuntime { _ in TestPiTransport() }
            let panel = DahliaBotPanelModel(service: ChatSessionEngine(runtime: runtime.service), runtime: runtime.service)
            let timer = AgentTimerRecord(
                id: "daily", agentID: "first", name: "Check", schedule: "30m", note: "Review", enabled: true,
                lastFiredAt: .now, createdAt: .now, updatedAt: .now
            )
            panel.open(agentID: "first", tab: .inbox)
            panel.timers = [timer]
            panel.editingTimer = .init(timer)
            panel.editingTimer?.note = "Draft"
            var changed = timer
            changed.note = "Approved"
            panel.timers = [changed]
            #expect(panel.editingTimer?.original.note == "Review")
            #expect(panel.editingTimer?.note == "Draft")
            panel.timers = []
            #expect(panel.editingTimer == nil)
            panel.timers = [timer]
            panel.editingTimer = .init(timer)
            panel.open(agentID: "second", tab: .inbox)
            #expect(panel.editingTimer == nil)
        }

        private func task(_ id: String) -> AgentTaskRecord {
            AgentTaskRecord(id: id, agentID: "agent", title: id, instructions: "", threadID: nil, status: "done", createdAt: .now, updatedAt: .now)
        }

        private func model(_ loader: TaskPageLoader) throws -> DahliaBotPanelModel {
            let model = DahliaBotPanelModel(
                service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                runtime: TestPiRuntime { _ in TestPiTransport() }.service,
                loadTasks: { _, limit in try await loader.load(limit: limit) }
            )
            model.agentID = "agent"
            return model
        }

        /// An Item an agent saves shows without waiting for the periodic refresh, and a new Task reloads the Task pages.
        @Test(arguments: [false, true])
        func observedInboxShowsSavedItemsAndTasksAtOnce(usesPool: Bool) async throws {
            let directory = FileManager.default.temporaryDirectory.appending(path: "dahlia-inbox-\(UUID.v7())")
            defer { try? FileManager.default.removeItem(at: directory) }
            let reads = OSAllocatedUnfairLock(initialState: [(reader: Bool, main: Bool, panel: Bool)]())
            let (queue, inbox) = try await Task.detached {
                var configuration = AppDatabaseManager.configuration()
                configuration.prepareDatabase { db in
                    let reader = db.configuration.readonly
                    db.trace { event in
                        guard case let .statement(statement) = event,
                              statement.sql.hasPrefix("SELECT"), statement.sql.contains("FROM agent_user_inbox"),
                              statement.sql.contains("status='open'") else { return }
                        let panel = statement.sql.contains("ORDER BY")
                        reads.withLock { $0.append((reader, Thread.isMainThread, panel)) }
                    }
                }
                let queue: any WriteDatabase
                if usesPool {
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    queue = try DatabasePool(path: directory.appending(path: "inbox.sqlite").path, configuration: configuration)
                } else {
                    queue = try DatabaseQueue(configuration: configuration)
                }
                try AppDatabaseManager(path: ":memory:").dbQueue.reader.backup(to: queue.writer)
                let agent = try queue.write { try AgentRecord.insertForTest(in: $0) }
                return (queue, AgentInboxService(dbQueue: queue, agentID: agent.id))
            }.value
            let releaseWriter = DispatchSemaphore(value: 0)
            defer { releaseWriter.signal() }
            let writerStarted = OSAllocatedUnfairLock(initialState: false)
            let registrationItem = try await Task.detached {
                let item = try inbox.createItem(kind: "report", title: "During registration")
                try inbox.dismiss(itemID: item.id, revision: item.revision)
                return item
            }.value
            let registrationWrite: Task<Void, any Error>?
            if usesPool {
                registrationWrite = Task.detached {
                    try queue.write { db in
                        try db.execute(sql: "UPDATE agent_user_inbox SET status='open' WHERE id=?", arguments: [registrationItem.id])
                        writerStarted.withLock { $0 = true }
                        releaseWriter.wait()
                    }
                }
                try #require(await pollUntil { writerStarted.withLock { $0 } })
            } else {
                registrationWrite = nil
            }
            let model = DahliaBotPanelModel(
                service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                runtime: TestPiRuntime { _ in TestPiTransport() }.service,
                loadTasks: { _, limit in try inbox.tasks(limit: limit) }
            )
            model.agentID = inbox.agentID
            let agents = AgentsModel(service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service))
            let observing = Task { await model.observeInbox(in: AgentInboxService(dbQueue: queue)) }
            let observingCounts = Task { await agents.observeOpenItems(in: AgentInboxService(dbQueue: queue)) }
            defer {
                observing.cancel()
                observingCounts.cancel()
            }
            try #require(await pollUntil { agents.openItems[inbox.agentID] == 0 })
            if let registrationWrite {
                // Both initial reader snapshots precede this commit; writer-side registration is still queued.
                try #require(await pollUntil { reads.withLock { $0.contains(where: \.panel) } })
                releaseWriter.signal()
                try await registrationWrite.value
                #expect(await pollUntil { model.items.map(\.id) == [registrationItem.id] })
                #expect(await pollUntil { agents.openItems[inbox.agentID] == 1 })
                _ = try await Task.detached { try inbox.dismiss(itemID: registrationItem.id, revision: registrationItem.revision) }.value
                #expect(await pollUntil { model.items.isEmpty && agents.openItems[inbox.agentID] == 0 })
            }
            let observingTasks = Task { await model.observeTasks(in: AgentInboxService(dbQueue: queue)) }
            defer { observingTasks.cancel() }

            let item = try await Task.detached { try inbox.createItem(kind: "report", title: "Saved") }.value
            #expect(await pollUntil { model.items.map(\.id) == [item.id] })
            #expect(await pollUntil { agents.openItems[inbox.agentID] == 1 })
            let task = try await Task.detached {
                let thread = UUID.v7().uuidString
                try ChatThreadStore(dbQueue: queue).createThread(ChatThreadRecord(
                    id: thread, accountID: AppAccount.key, title: "Task", createdAt: .now, updatedAt: .now
                ))
                return try inbox.openTask(threadID: thread, title: "Task", instructions: "", eventIDs: [])
            }.value
            #expect(await pollUntil { model.activeTasks.map(\.id) == [task.id] })
            let linkedItem = try await Task.detached {
                try inbox.createItem(kind: "report", title: "Task result", threadID: task.threadID)
            }.value
            #expect(await pollUntil { model.taskThreads[task.id] == task.threadID })
            try await Task.detached {
                try queue.write { try $0.execute(sql: "UPDATE agent_tasks SET threadID=NULL WHERE id=?", arguments: [task.id]) }
            }.value
            #expect(await pollUntil { model.taskThreads[task.id] == nil })
            _ = try await Task.detached { try inbox.dismiss(itemID: item.id, revision: item.revision) }.value
            _ = try await Task.detached { try inbox.dismiss(itemID: linkedItem.id, revision: linkedItem.revision) }.value
            #expect(await pollUntil { model.items.isEmpty })
            #expect(await pollUntil { agents.openItems[inbox.agentID] == 0 })
            let projectionReads = reads.withLock { $0 }
            #expect(!projectionReads.isEmpty)
            #expect(projectionReads.allSatisfy { $0.reader == usesPool && !$0.main })
        }

        @Test(arguments: SelectionChange.allCases)
        func itemsArriveWhileTaskReloadIsSuspended(change: SelectionChange) async throws {
            let (queue, inbox) = try await Task.detached {
                let queue = try AppDatabaseManager(path: ":memory:").dbQueue
                let agent = try queue.write { try AgentRecord.insertForTest(in: $0) }
                return (queue, AgentInboxService(dbQueue: queue, agentID: agent.id))
            }.value
            let loader = TaskPageLoader(following: [])
            let model = DahliaBotPanelModel(
                service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                runtime: TestPiRuntime { _ in TestPiTransport() }.service,
                loadTasks: { _, limit in try await loader.load(limit: limit) }
            )
            model.agentID = inbox.agentID
            let observing = Task { await model.observeInbox(in: AgentInboxService(dbQueue: queue)) }
            let observingTasks = Task { await model.observeTasks(in: AgentInboxService(dbQueue: queue)) }
            defer { observing.cancel()
                observingTasks.cancel()
            }
            try #require(await pollUntil { await loader.requestCount == 1 })
            let item = try await Task.detached { try inbox.createItem(kind: "question", title: "Answer now") }.value
            #expect(await pollUntil { model.items.map(\.id) == [item.id] })
            observingTasks.cancel()
            model.agentID = change == .detachAndReturn ? nil : "another-agent"
            if change != .anotherAgent { model.agentID = inbox.agentID }
            await loader.releaseFirst([task("old")])
            await observingTasks.value
            #expect(model.activeTasks.isEmpty && model.finishedTasks.isEmpty)
            #expect(model.items.isEmpty)
        }

        @Test func cancelledTaskObservationDiscardsPendingPageWithoutSelectionChange() async throws {
            let queue = try await Task.detached { try AppDatabaseManager(path: ":memory:").dbQueue }.value
            let loader = TaskPageLoader(following: [])
            let model = try model(loader)
            let observing = Task { await model.observeTasks(in: AgentInboxService(dbQueue: queue)) }
            try #require(await pollUntil { await loader.requestCount == 1 })
            observing.cancel()
            await loader.releaseFirst([task("cancelled")])
            await observing.value
            #expect(model.finishedTasks.isEmpty)
        }

        @Test func inboxPagesStayBoundedAndResetOnSelectionChange() async throws {
            let count = DahliaBotPanelModel.inboxPage + 1
            let (queue, inbox) = try await Task.detached {
                let queue = try AppDatabaseManager(path: ":memory:").dbQueue
                let agent = try queue.write { try AgentRecord.insertForTest(in: $0) }
                let inbox = AgentInboxService(dbQueue: queue, agentID: agent.id)
                for index in 0 ..< count {
                    try inbox.createItem(kind: "report", title: "Item \(index)")
                }
                return (queue, inbox)
            }.value
            let model = DahliaBotPanelModel(
                service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                runtime: TestPiRuntime { _ in TestPiTransport() }.service
            )
            model.agentID = inbox.agentID
            let first = Task { await model.observeInbox(in: AgentInboxService(dbQueue: queue)) }
            try #require(await pollUntil { model.items.count == DahliaBotPanelModel.inboxPage && model.hasMoreItems })
            let initialID = model.inboxObservationID
            model.loadMoreItems()
            #expect(model.inboxObservationID != initialID)
            first.cancel()
            await first.value
            let next = Task { await model.observeInbox(in: AgentInboxService(dbQueue: queue)) }
            defer { next.cancel() }
            #expect(await pollUntil { model.items.count == DahliaBotPanelModel.inboxPage + 1 && !model.hasMoreItems })
            model.agentID = nil
            #expect(model.itemLimit == DahliaBotPanelModel.inboxPage && !model.hasMoreItems && model.items.isEmpty)
        }

        @Test func connectorSnapshotLoadsOffMainActorAndKeepsAccountProviderOrder() async throws {
            let account = try ProviderAccountDirectory.Connection(id: .v7(), workspaceURL: #require(URL(string: "https://account.example.com")))
            let remote = try AgentMCPProvider(workspaceURL: #require(URL(string: "https://remote.example.com")))
            let accountProvider = AgentMCPProvider(workspaceURL: account.workspaceURL)
            let settings = AgentMCPSettings(providers: [remote, accountProvider], servers: [
                AgentMCPServer(id: .v7(), name: "slack", providerID: accountProvider.id, service: "system.ai.slack"),
            ])
            let runtime = TestPiRuntime(directory: ProviderAccountDirectory(connections: [account])) { _ in TestPiTransport() }.service
            let service = ChatSessionEngine(runtime: runtime, mcpSettings: {
                #expect(!Thread.isMainThread)
                return settings
            })
            let snapshot = await service.orchestrator.loadBotConnectors()
            #expect(snapshot.providers.map(\.id) == [accountProvider.id, remote.id])
            let model = DahliaBotPanelModel(
                service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                runtime: TestPiRuntime { _ in TestPiTransport() }.service,
                loadConnectorSettings: { snapshot }
            )
            await model.refreshConnectors()
            #expect(model.servers == ["slack"])
            #expect(model.choiceName("slack") == "slack (account.example.com)")
        }

        @Test(arguments: [false, true])
        func connectorSnapshotsCannotPublishAfterSwitchingAgents(returnToOriginal: Bool) async throws {
            let loader = PendingConnectorSettings()
            let model = DahliaBotPanelModel(
                service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                runtime: TestPiRuntime { _ in TestPiTransport() }.service,
                loadConnectorSettings: { await loader.load() }
            )
            model.agentID = "A"
            let loading = Task { await model.refreshConnectors() }
            try #require(await pollUntil { await loader.isPending })
            model.agentID = "B"
            if returnToOriginal { model.agentID = "A" }
            let settings = AgentMCPSettings(servers: [
                AgentMCPServer(id: .v7(), name: "slack", providerID: nil, service: "slack", direct: .init(command: "slack-mcp")),
            ])
            await loader.release(settings)
            await loading.value
            #expect(model.servers.isEmpty && model.providers.isEmpty && model.connections.isEmpty)
        }

        @Test func switchingAgentsWaitsForSavedModelChoicesAndSavesOnlyTheEditedPair() async throws {
            let choices = ModelChoiceFixture()
            let model = DahliaBotPanelModel(
                service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                runtime: TestPiRuntime { _ in TestPiTransport() }.service,
                loadAgent: { try await choices.load($0) },
                saveAgentModel: { try await choices.save($0, use: $1, model: $2.model, effort: $2.effort, expected: $3) },
                saveSmartRouting: { try await choices.save($0, smartRouting: $1) },
                saveWorkerApprovalMethod: { try await choices.save($0, workerApprovalMethod: $1) },
                saveWorkerDeniedTools: { try await choices.save($0, workerDeniedTools: $1) }
            )
            model.agentID = "A"
            try await model.refreshSettings()
            #expect(model.areSettingsLoaded)
            model.agentID = "B"
            await choices.holdNextLoad()
            let loading = Task { try await model.refreshSettings() }
            try #require(await pollUntil { await choices.isPending })
            model.setIntakeModel("too early")
            model.setUnattendedModel("too early")
            model.setIntakeEffort("high")
            model.setUnattendedEffort("high")
            model.setSmartRouting(false)
            model.setWorkerApprovalMethod(.fullAccess)
            model.setWorkerDeniedTools(AgentWorkerTools.commands)
            #expect(model.workerDeniedTools.isEmpty)
            #expect(!model.areSettingsLoaded && model.intakeModel.isEmpty && model.unattendedModel.isEmpty)
            #expect(model.smartRouting && model.workerApprovalMethod == .autoReview)
            #expect(await choices.writeCount == 0)
            await choices.release()
            try await loading.value
            #expect(model.areSettingsLoaded)
            #expect(model.intakeModel == "intake-B" && model.unattendedModel == "notice-B")
            model.setIntakeModel("edited")
            model.setUnattendedEffort("xhigh")
            try #require(await pollUntil { await choices.writeCount == 2 })
            let saved = try await choices.record("B")
            #expect(saved.settings.intakeModel == "edited" && saved.settings.intakeEffort == "low")
            #expect(saved.settings.unattendedModel == "notice-B" && saved.settings.unattendedEffort == "xhigh")
            #expect(try await choices.record("A").settings.intakeModel == "intake-A")
            model.setSmartRouting(false)
            try #require(await pollUntil { await choices.writeCount == 3 })
            #expect(try await !choices.record("B").settings.smartRouting)
            #expect(try await choices.record("A").settings.smartRouting)
            model.setWorkerApprovalMethod(.ask)
            try #require(await pollUntil { await choices.writeCount == 4 })
            #expect(try await choices.record("B").settings.workerApprovalMethod == .ask)
            #expect(try await choices.record("A").settings.workerApprovalMethod == .autoReview)
            model.setWorkerDeniedTools(AgentWorkerTools.commands + ["mcp__slack__post_*"])
            try #require(await pollUntil { await choices.writeCount == 5 })
            #expect(try await choices.record("B").settings.workerDeniedTools == ["bash", "mcp__slack__post_*"])
            #expect(try await choices.record("A").settings.workerDeniedTools.isEmpty)

            await choices.holdNextLoad()
            let refreshing = Task { try await model.refreshSettings() }
            try #require(await pollUntil { await choices.isPending })
            model.setIntakeEffort("high")
            try #require(await pollUntil { await choices.writeCount == 6 })
            await choices.release()
            try await refreshing.value
            #expect(model.intakeEffort == "high")
        }

        @Test(arguments: [AgentSettings.ModelUse.intake, .unattended])
        func stalePanelEffortEditPreservesAnExternalModelAndRefreshes(use: AgentSettings.ModelUse) async throws {
            let choices = ModelChoiceFixture()
            let model = DahliaBotPanelModel(
                service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                runtime: TestPiRuntime { _ in TestPiTransport() }.service,
                loadAgent: { try await choices.load($0) },
                saveAgentModel: { try await choices.save($0, use: $1, model: $2.model, effort: $2.effort, expected: $3) }
            )
            model.agentID = "A"
            try await model.refreshSettings()
            try await choices.save("A", use: use, model: "external", effort: "low")
            switch use {
            case .intake: model.setIntakeEffort("high")
            case .unattended: model.setUnattendedEffort("high")
            }
            try #require(await pollUntil { model.error != nil && (use == .intake ? model.intakeModel : model.unattendedModel) == "external" })
            let saved = try await choices.record("A")
            #expect(saved.settings.modelChoice(for: use) == .init(model: "external", effort: "low"))
            switch use {
            case .intake: model.setIntakeEffort("high")
            case .unattended: model.setUnattendedEffort("high")
            }
            try #require(await pollUntil { await choices.writeCount == 2 })
            #expect(try await choices.record("A").settings.modelChoice(for: use) == .init(model: "external", effort: "high"))
        }

        @Test func modelRefreshCannotRevertAChoiceWhoseSaveIsPending() async throws {
            let choices = ModelChoiceFixture()
            let model = DahliaBotPanelModel(
                service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                runtime: TestPiRuntime { _ in TestPiTransport() }.service,
                loadAgent: { try await choices.load($0) },
                saveAgentModel: { try await choices.save($0, use: $1, model: $2.model, effort: $2.effort, expected: $3) }
            )
            model.agentID = "A"
            try await model.refreshSettings()
            await choices.holdNextSave()
            model.setIntakeModel("edited")
            try #require(await pollUntil { await choices.isSavePending })
            try await model.refreshSettings()
            #expect(model.intakeModel == "edited")
            await choices.releaseSave()
            try #require(await pollUntil { await choices.writeCount == 1 })
            #expect(try await choices.record("A").settings.intakeModel == "edited")
        }

        @Test func languageUsesSettingsLoadingAndRejectsAnOlderRefresh() async throws {
            let choices = ModelChoiceFixture()
            let model = DahliaBotPanelModel(
                service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                runtime: TestPiRuntime { _ in TestPiTransport() }.service,
                loadAgent: { try await choices.load($0) },
                saveLanguage: { try await choices.save($0, language: $1) }
            )
            model.agentID = "A"
            model.setLanguage("japanese")
            #expect(model.language.isEmpty && !model.areSettingsLoaded)
            try await model.refreshSettings()
            await choices.holdNextLoad()
            let refreshing = Task { try await model.refreshSettings() }
            try #require(await pollUntil { await choices.isPending })
            model.setLanguage("japanese")
            try #require(await pollUntil { await choices.writeCount == 1 })
            await choices.release()
            try await refreshing.value
            #expect(model.language == "japanese")
            #expect(try await choices.record("A").settings.language == "japanese")
            model.agentID = "B"
            #expect(model.language.isEmpty)
            try await model.refreshSettings()
            #expect(model.language.isEmpty)
            model.agentID = "A"
            try await model.refreshSettings()
            #expect(model.language == "japanese")
            model.setLanguage("")
            try #require(await pollUntil { await choices.writeCount == 2 })
            #expect(try await choices.record("A").settings.language == nil)
        }

        @Test func failedModelSettingsLoadStaysDisabledAndCanRetry() async throws {
            let choices = ModelChoiceFixture()
            let model = DahliaBotPanelModel(
                service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                runtime: TestPiRuntime { _ in TestPiTransport() }.service,
                loadAgent: { try await choices.load($0) }
            )
            model.agentID = "B"
            await choices.holdNextLoad()
            let loading = Task { try await model.refreshSettings() }
            try #require(await pollUntil { await choices.isPending })
            await choices.release(fails: true)
            await #expect(throws: CancellationError.self) { try await loading.value }
            #expect(!model.areSettingsLoaded)
            try await model.refreshSettings()
            #expect(model.areSettingsLoaded && model.unattendedEffort == "medium")
        }

        @Test func overlappingMoreRequestsExpandTheRangeOnce() async throws {
            let first = task("first"), next = task("next")
            let loader = TaskPageLoader(following: [first, next])
            let model = try model(loader)
            model.finishedTasks = [first]
            let pending = Task { await model.loadMoreFinishedTasks() }
            try #require(await pollUntil { await loader.requestCount == 1 })
            await model.loadMoreFinishedTasks()
            #expect(await loader.requestCount == 1)
            await loader.releaseFirst([first, next])
            await pending.value
            #expect(model.finishedTasks.map(\.id) == [first.id, next.id])
            #expect(!model.isLoadingFinishedTasks)
        }

        @Test func anOlderRefreshCannotEraseAPageTheUserJustLoaded() async throws {
            let first = task("first"), next = task("next")
            let loader = TaskPageLoader(following: [first, next])
            let model = try model(loader)
            model.finishedTasks = [first]
            let refresh = Task { try await model.refreshTasks() }
            try #require(await pollUntil { await loader.requestCount == 1 })
            await model.loadMoreFinishedTasks()
            await loader.releaseFirst([first])
            try await refresh.value
            #expect(model.finishedTasks.map(\.id) == [first.id, next.id])
        }

        @Test func newerRefreshPreservesTheRequestedPageDepth() async throws {
            let first = task("first"), next = task("next")
            let loader = TaskPageLoader(following: [first, next])
            let model = try model(loader)
            model.finishedTasks = [first]
            let pending = Task { await model.loadMoreFinishedTasks() }
            try #require(await pollUntil { await loader.requestCount == 1 })
            try await model.refreshTasks()
            #expect(await loader.limits == [60, 60])
            await loader.releaseFirst([first])
            await pending.value
            #expect(model.finishedTasks.map(\.id) == [first.id, next.id])
        }

        @Test func aSavedTaskChangeRefreshesDuringAPendingPage() async throws {
            let first = task("first"), completed = task("completed")
            let loader = TaskPageLoader(following: [completed, first])
            let model = try model(loader)
            var active = completed
            active.status = "active"
            model.activeTasks = [active]
            model.finishedTasks = [first]
            let pending = Task { await model.loadMoreFinishedTasks() }
            try #require(await pollUntil { await loader.requestCount == 1 })
            try await model.refreshTasks()
            #expect(await loader.requestCount == 2)
            #expect(model.activeTasks.isEmpty)
            #expect(model.finishedTasks.map(\.id) == [completed.id, first.id])
            await loader.releaseFirst([first])
            await pending.value
            #expect(model.activeTasks.isEmpty)
            #expect(model.finishedTasks.map(\.id) == [completed.id, first.id])
        }

        @Test func failedPageReleasesLoadingAndCanRetry() async throws {
            let first = task("first"), next = task("next")
            let loader = TaskPageLoader(following: [first, next])
            let model = try model(loader)
            model.finishedTasks = [first]
            let pending = Task { await model.loadMoreFinishedTasks() }
            try #require(await pollUntil { await loader.requestCount == 1 })
            await loader.failFirst()
            await pending.value
            #expect(!model.isLoadingFinishedTasks && model.error != nil)
            await model.loadMoreFinishedTasks()
            #expect(model.finishedTasks.map(\.id) == [first.id, next.id])
            #expect(await loader.limits == [60, 60])
        }

        @Test func anOlderRefreshCannotReplaceANewerTaskSnapshot() async throws {
            let old = task("old"), new = task("new")
            let loader = TaskPageLoader(following: [new])
            let model = try model(loader)
            let older = Task { try await model.refreshTasks() }
            try #require(await pollUntil { await loader.requestCount == 1 })
            try await model.refreshTasks()
            await loader.releaseFirst([old])
            try await older.value
            #expect(model.finishedTasks.map(\.id) == [new.id])
        }

        enum SelectionChange: CaseIterable {
            case anotherAgent, returnToOriginal, detachAndReturn
        }

        @Test(arguments: ["", " \n"])
        func soulCanBeCleared(text: String) async {
            let saved = OSAllocatedUnfairLock(initialState: [String]())
            let model = DahliaBotPanelModel(
                service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                runtime: TestPiRuntime { _ in TestPiTransport() }.service,
                saveSoulFile: { id, text in saved.withLock { $0 = [id, text] } }
            )
            model.agentID = "A"
            model.soul = "Existing instructions"
            model.soulDraft = text
            await model.saveSoul()
            #expect(saved.withLock { $0 } == ["A", text])
            #expect(model.soul == text)
            #expect(model.soulDraft == nil)
            #expect(model.error == nil)
        }

        @Test(arguments: [false, true], SelectionChange.allCases)
        func soulSaveCannotPublishAfterSwitchingAgent(fails: Bool, change: SelectionChange) async throws {
            let writer = PendingSoulSave()
            let model = DahliaBotPanelModel(
                service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                runtime: TestPiRuntime { _ in TestPiTransport() }.service,
                saveSoulFile: { _, _ in try await writer.save() }
            )
            model.agentID = "A"
            model.soulDraft = "A saved guidance"
            let pending = Task { await model.saveSoul() }
            try #require(await pollUntil { await writer.isPending })
            model.agentID = change == .detachAndReturn ? nil : "B"
            if change != .anotherAgent { model.agentID = "A" }
            model.soul = "Current guidance"
            model.soulDraft = "Current unsaved draft"
            await writer.complete(fails: fails)
            await pending.value
            #expect(model.soul == "Current guidance")
            #expect(model.soulDraft == "Current unsaved draft")
            #expect(model.error == nil)
        }

        @Test(arguments: [false, true])
        func pendingSoulSaveBlocksReopeningAndRepeatedSubmission(fails: Bool) async throws {
            let writer = PendingSoulSave()
            let calls = OSAllocatedUnfairLock(initialState: 0)
            let model = DahliaBotPanelModel(
                service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                runtime: TestPiRuntime { _ in TestPiTransport() }.service,
                saveSoulFile: { _, _ in
                    let call = calls.withLock {
                        $0 += 1
                        return $0
                    }
                    if call == 1 { try await writer.save() }
                }
            )
            model.agentID = "A"
            model.soul = "Original"
            model.soulDraft = "Edited"
            let pending = Task { await model.saveSoul() }
            try #require(await pollUntil { await writer.isPending })
            #expect(model.isSavingSoul)
            model.editSoul()
            #expect(model.soulDraft == "Edited")
            await model.saveSoul()
            #expect(calls.withLock { $0 } == 1)
            await writer.complete(fails: fails)
            await pending.value
            #expect(!model.isSavingSoul)
            if fails {
                #expect(model.soulDraft == "Edited")
                #expect(model.error != nil)
                await model.saveSoul()
                #expect(calls.withLock { $0 } == 2)
            }
            #expect(model.soul == "Edited")
            #expect(model.soulDraft == nil)
        }

        @Test func departingSoulSaveCannotUnlockAnotherAgentsSave() async throws {
            let first = PendingSoulSave(), second = PendingSoulSave()
            let model = DahliaBotPanelModel(
                service: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                runtime: TestPiRuntime { _ in TestPiTransport() }.service,
                saveSoulFile: { id, _ in try await (id == "A" ? first : second).save() }
            )
            model.agentID = "A"
            model.soulDraft = "First"
            let firstSave = Task { await model.saveSoul() }
            try #require(await pollUntil { await first.isPending })
            model.agentID = "B"
            model.soulDraft = "Second"
            let secondSave = Task { await model.saveSoul() }
            try #require(await pollUntil { await second.isPending })
            await first.complete(fails: false)
            await firstSave.value
            #expect(model.isSavingSoul)
            #expect(model.soulDraft == "Second")
            await second.complete(fails: false)
            await secondSave.value
            #expect(!model.isSavingSoul)
            #expect(model.soul == "Second")
        }

        @Test func oldPageFailureCannotRollBackAnotherAgentsPageDepth() async throws {
            let first = task("first"), next = task("next")
            let loader = TaskPageLoader(following: [first, next])
            let model = try model(loader)
            model.finishedTasks = [first]
            let pending = Task { await model.loadMoreFinishedTasks() }
            try #require(await pollUntil { await loader.requestCount == 1 })
            model.agentID = "B"
            #expect(!model.isLoadingFinishedTasks)
            model.finishedTasks = [first]
            await model.loadMoreFinishedTasks()
            await loader.failFirst()
            await pending.value
            try await model.refreshTasks()
            #expect(await loader.limits == [60, 60, 60])
            #expect(model.error == nil)
            #expect(model.finishedTasks.map(\.id) == [first.id, next.id])
        }
    }

    private actor ModelChoiceFixture {
        private var records: [String: AgentRecord] = Dictionary(uniqueKeysWithValues: ["A", "B"].map {
            ($0, AgentRecord(
                id: $0, name: $0, directory: $0, avatar: "mascot:E1", color: "#b3dbf4",
                settings: AgentSettings(
                    intakeModel: "intake-" + $0,
                    intakeEffort: "low",
                    unattendedModel: "notice-" + $0,
                    unattendedEffort: "medium"
                ), createdAt: .now, updatedAt: .now
            ))
        })
        private var holdSave = false
        private var pendingSave: CheckedContinuation<Void, Never>?
        var isSavePending: Bool { pendingSave != nil }
        func holdNextSave() { holdSave = true }
        func releaseSave() { pendingSave?.resume()
            pendingSave = nil
        }

        private var shouldHold = false
        private var pending: CheckedContinuation<AgentRecord, any Error>?
        private var snapshot: AgentRecord?
        private(set) var writeCount = 0
        var isPending: Bool { pending != nil }

        func record(_ id: String) throws -> AgentRecord { try #require(records[id]) }
        func holdNextLoad() { shouldHold = true }
        func load(_ id: String) async throws -> AgentRecord {
            let result = try record(id)
            guard shouldHold else { return result }
            shouldHold = false
            snapshot = result
            return try await withCheckedThrowingContinuation { pending = $0 }
        }

        func release(fails: Bool = false) {
            if fails { pending?.resume(throwing: CancellationError()) } else if let snapshot { pending?.resume(returning: snapshot) }
            pending = nil
            snapshot = nil
        }

        func save(_ id: String, use: AgentSettings.ModelUse, model: String, effort: String, expected: AgentSettings.ModelChoice? = nil) async throws {
            if holdSave {
                holdSave = false
                await withCheckedContinuation { pendingSave = $0 }
            }
            var agent = try record(id)
            if let expected, agent.settings.modelChoice(for: use) != expected { throw AgentSettingsConflict() }
            switch use {
            case .intake: (agent.settings.intakeModel, agent.settings.intakeEffort) = (model, effort)
            case .unattended: (agent.settings.unattendedModel, agent.settings.unattendedEffort) = (model, effort)
            }
            records[id] = agent
            writeCount += 1
        }

        func save(_ id: String, smartRouting: Bool) throws {
            var agent = try record(id)
            agent.settings.smartRouting = smartRouting
            records[id] = agent
            writeCount += 1
        }

        func save(_ id: String, language: String?) throws {
            var agent = try record(id)
            agent.settings.language = language
            records[id] = agent
            writeCount += 1
        }

        func save(_ id: String, workerApprovalMethod: ChatApprovalMethod) throws {
            var agent = try record(id)
            agent.settings.workerApprovalMethod = workerApprovalMethod
            records[id] = agent
            writeCount += 1
        }

        func save(_ id: String, workerDeniedTools: [String]) throws {
            var agent = try record(id)
            agent.settings.workerDeniedTools = workerDeniedTools
            records[id] = agent
            writeCount += 1
        }
    }

    private actor PendingConnectorSettings {
        private var pending: CheckedContinuation<(settings: AgentMCPSettings, providers: [AgentMCPProvider]), Never>?
        var isPending: Bool { pending != nil }

        func load() async -> (settings: AgentMCPSettings, providers: [AgentMCPProvider]) {
            await withCheckedContinuation { pending = $0 }
        }

        func release(_ settings: AgentMCPSettings) {
            pending?.resume(returning: (settings, []))
            pending = nil
        }
    }

    private actor PendingSoulSave {
        private var continuation: CheckedContinuation<Void, any Error>?
        var isPending: Bool { continuation != nil }

        func save() async throws {
            try await withCheckedThrowingContinuation { continuation = $0 }
        }

        func complete(fails: Bool) {
            if fails { continuation?.resume(throwing: CancellationError()) } else { continuation?.resume() }
            continuation = nil
        }
    }

    private actor TaskPageLoader {
        typealias Page = (active: [AgentTaskRecord], finished: [AgentTaskRecord])
        private let following: [AgentTaskRecord]
        private var first: CheckedContinuation<Page, any Error>?
        private(set) var requestCount = 0
        private(set) var limits: [Int] = []

        init(following: [AgentTaskRecord]) { self.following = following }

        func load(limit: Int) async throws -> Page {
            requestCount += 1
            limits.append(limit)
            if requestCount == 1 {
                return try await withCheckedThrowingContinuation { first = $0 }
            }
            return ([], following)
        }

        func failFirst() {
            first?.resume(throwing: CancellationError())
            first = nil
        }

        func releaseFirst(_ tasks: [AgentTaskRecord]) {
            first?.resume(returning: ([], tasks))
            first = nil
        }
    }
#endif
