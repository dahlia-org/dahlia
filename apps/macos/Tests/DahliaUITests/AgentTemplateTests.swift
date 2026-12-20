@testable import DahliaAI
@testable import DahliaUI
#if canImport(Testing)
    import DahliaDomain
    import DahliaFoundation
    import Foundation
    import Testing

    struct AgentTemplateTests {
        /// A template fills the New agent sheet, so it must save as is, and its agent must get all of its SOUL.md.
        @Test(arguments: AgentTemplate.all)
        func templateSavesAndItsSoulReachesTheAgentWhole(template: AgentTemplate) {
            #expect(AgentAvatar.isValid(avatar: template.avatar, color: template.color))
            #expect((1 ... 80).contains(template.name.count))
            #expect(AgentTemplate.all.count { $0.id == template.id } == 1)
            #expect(!template.summary.isEmpty)
            // Templates use built-in groups that can be named without any registered connectors.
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

        @Test func sharedAllowlistsIntersectProfilesAndKeepDelegationOnTheAgent() {
            let tools = ["read", "write", "thread_launch", "delegate_task", "mcp__slack__*"]
            let allowed = ["read", "thread_launch", "delegate_task", "mcp__slack__read_*"]
            #expect(AgentWorkerTools.tools(tools, denied: [], allowed: [], worker: false).isEmpty)
            #expect(AgentWorkerTools.tools(tools, denied: ["read"], allowed: allowed, worker: false) == [
                "thread_launch", "delegate_task", "mcp__slack__*",
            ])
            #expect(AgentWorkerTools.tools(tools, denied: [], allowed: allowed) == ["read", "delegate_task", "mcp__slack__*"])
        }

        /// Written patterns are split on commas and white space, without blanks or repeats, in the order written.
        @Test func writtenPatternsAreSplitOnCommasAndSpaces() {
            #expect(AgentWorkerTools.patterns(" bash, mcp__slack__*,,\nbash  write ") == ["bash", "mcp__slack__*", "write"])
            #expect(AgentWorkerTools.patterns(" , ").isEmpty)
        }
    }

    @MainActor
    struct AgentTemplateSourceTests {
        @Test(arguments: ["blank", "template", "edit"])
        func pendingImportExcludesCompetingPresentation(action: String) async throws {
            let runtime = TestPiRuntime { _ in TestPiTransport() }
            defer { try? FileManager.default.removeItem(at: runtime.rootURL) }
            var finishRead: CheckedContinuation<Void, Never>?
            let owner = AgentsModel(service: ChatSessionEngine(runtime: runtime.service), readPackage: { _ in
                await withCheckedContinuation { finishRead = $0 }
                return AgentTemplate.meetingPrep.package
            })
            owner.newAgent()
            owner.draft?.name = "Original"
            let original = owner.draft
            owner.browseTemplates()
            let importing = Task { await owner.importPackage(runtime.rootURL) }
            try #require(await pollUntil { finishRead != nil })
            #expect(owner.isBusy)
            switch action {
            case "blank": owner.newAgent()
            case "template": owner.apply(.meetingFollowUp)
            default:
                owner.edit(AgentRecord(
                    id: "other", name: "Other", directory: "other", avatar: "👋", color: AgentAvatar.defaultColor,
                    createdAt: .now, updatedAt: .now
                ))
            }
            #expect(owner.draft == nil && owner.templateGallery != nil)
            owner.cancelEditor()
            owner.browseTemplates()
            #expect(owner.draft == nil && owner.templateGallery != nil)
            finishRead?.resume()
            await importing.value
            #expect(!owner.isBusy && owner.draft?.imported == true)
            owner.cancelEditor()
            #expect(owner.draft == nil && owner.templateGallery != nil)
            owner.cancelEditor()
            #expect(owner.draft == original)
            owner.newAgent()
            #expect(owner.draft?.name.isEmpty == true)
        }

        @Test func previewSummariesDescribeSourceTriggers() {
            #expect(AgentTemplate.accountAnalyst.sourceSummary == L10n.agentMeetingEnd)
            #expect(AgentTemplate.meetingPrep.sourceSummary.contains(L10n.agentCalendarBeforeHours(24)))
            #expect(AgentTemplate.meetingFollowUp.sourceSummary.contains(L10n.agentMeetingEnd))
            #expect(!AgentTemplate.meetingFollowUp.sourceSummary.contains(L10n.agentMeetingStart))
        }

        @Test(arguments: ["ja_JP", "en_US"])
        func previewsDescribeCustomConditionsAndParsedSchedules(localeID: String) {
            let locale = Locale(identifier: localeID)
            let weekly = AgentTemplate.accountAnalyst.scheduleSummary(locale: locale)
            #expect(weekly.contains(locale.calendar.weekdaySymbols[1]))
            #expect(!weekly.contains("every monday at 08:00"))
            var package = AgentTemplate.meetingPrep.package
            package.definition.automation.sources[0].leadHours = 1.5
            package.definition.automation.sources[0].dailyAt = "09:30"
            package.definition.automation.sources[0].options.weeklyAt = "10:45"
            package.definition.automation.sources[0].options.weekday = 3
            let originalSchedule = AgentTemplate.accountAnalyst.package.definition.automation.schedules[0]
            let rules = ["30m", "daily at 09:30", "weekdays at 10:45", "every sunday at 23:15"]
            package.definition.automation.schedules = rules.enumerated().map { index, rule in
                var schedule = originalSchedule
                schedule.id = "schedule-\(index)"
                schedule.schedule = rule
                return schedule
            }
            let template = AgentTemplate(package: package)
            let source = template.sourceSummary
            #expect(source.contains(L10n.agentCalendarBeforeHours(1.5)))
            #expect(source.contains("09:30") && source.contains("10:45"))
            let summaries = template.scheduleSummary(locale: locale).components(separatedBy: "\n")
            #expect(summaries.count == rules.count)
            #expect(summaries.allSatisfy { !$0.isEmpty })
            #expect(summaries[0].contains("30"))
            #expect(summaries[1].contains(L10n.agentPackageScheduleDaily))
            #expect(summaries[2].contains(L10n.agentPackageScheduleWeekdays))
            #expect(summaries[3].contains(locale.calendar.weekdaySymbols[0]))
            #expect(package.definition.automation.schedules.map(\.schedule) == rules)
        }

        @Test func dismissingTemplateCreationReturnsToTheGalleryThenTheOriginalDraft() {
            let runtime = TestPiRuntime { _ in TestPiTransport() }
            defer { try? FileManager.default.removeItem(at: runtime.rootURL) }
            let owner = AgentsModel(service: ChatSessionEngine(runtime: runtime.service))
            owner.newAgent()
            owner.draft?.name = "In progress"
            owner.draft?.soul = "My instructions"
            let original = owner.draft
            owner.browseTemplates()
            owner.apply(.meetingPrep)
            owner.draft?.name = "Discard this"
            owner.error = "Failed to save"
            owner.cancelEditor()
            #expect(owner.templateGallery != nil && owner.draft == nil && owner.error == nil)
            owner.cancelEditor()
            #expect(owner.templateGallery == nil && owner.draft == original)
        }

        @Test(arguments: [false, true])
        func cancellingImportRestoresThePreviousEditorAndGallery(fromGallery: Bool) async throws {
            let runtime = TestPiRuntime { _ in TestPiTransport() }
            defer { try? FileManager.default.removeItem(at: runtime.rootURL) }
            let store = try await Task.detached { try ChatThreadStore(dbQueue: AppDatabaseManager(path: ":memory:").dataStore) }.value
            let service = ChatSessionEngine(
                runtime: runtime.service, historyStore: store,
                agentLocator: PiAgentDirectoryLocator(applicationSupportURL: runtime.rootURL)
            )
            let owner = AgentsModel(service: service)
            owner.newAgent()
            owner.draft?.name = "My draft"
            owner.draft?.soul = "Instructions I have not saved"
            owner.draft?.language = "japanese"
            let original = owner.draft
            if fromGallery { owner.browseTemplates() }
            let file = runtime.rootURL.appending(path: "import.tar.gz")
            let package = AgentTemplate.meetingPrep.package
            try await Task.detached {
                try FileManager.default.createDirectory(at: runtime.rootURL, withIntermediateDirectories: true)
                try package.write(to: file)
            }.value
            await owner.importPackage(file)
            #expect(owner.draft?.imported == true)
            owner.cancelEditor()
            if fromGallery {
                #expect(owner.templateGallery != nil && owner.draft == nil)
                owner.cancelEditor()
            }
            #expect(owner.draft == original && owner.templateGallery == nil)
            await owner.importPackage(runtime.rootURL.appending(path: "missing.tar.gz"))
            #expect(owner.draft == original)
            await owner.importPackage(file)
            await owner.importPackage(file)
            owner.draft?.name = ""
            #expect(await owner.save() == nil)
            owner.cancelEditor()
            #expect(owner.draft == original)
            #expect(try await service.agentRecords().isEmpty)
            await owner.importPackage(file)
            #expect(await owner.save() != nil)
            owner.cancelEditor()
            #expect(owner.draft == nil && owner.templateGallery == nil)
        }

        @Test func workspaceChoiceReservesTheSharedFolderAndRejectsMissingTargets() async throws {
            let runtime = TestPiRuntime { _ in TestPiTransport() }
            defer { try? FileManager.default.removeItem(at: runtime.rootURL) }
            let workspace = WorkspaceRecord(id: .v7(), path: nil, name: "__ALL__", createdAt: .now, lastOpenedAt: .now)
            let other = WorkspaceRecord(id: .v7(), path: nil, name: workspace.name, createdAt: .now, lastOpenedAt: .now)
            try FileManager.default.createDirectory(at: runtime.rootURL, withIntermediateDirectories: true)
            let service = ChatSessionEngine(runtime: runtime.service, workingDirectory: PiWorkingDirectory(override: runtime.rootURL))
            let model = AgentsModel(service: service, workspaces: { [workspace, other] })
            model.newAgent()
            var draft = try #require(model.draft)
            #expect(model.workspaceScope(for: draft) == .all)
            draft.workspaceID = workspace.id
            #expect(model.workspaceScope(for: draft)?.path == "Workspaces/__all__-2")
            let first = try #require(model.workspaceScope(for: draft))
            _ = try PiWorkingDirectory.workerDirectory(root: runtime.rootURL, scope: first)
            await model.loadWorkspaceFolders()
            #expect(model.workspaceScope(for: draft) == first)
            draft.workspaceID = other.id
            #expect(model.workspaceScope(for: draft)?.workspaceFolder == "__all__-3")
            draft.workspaceID = .v7()
            #expect(model.workspaceScope(for: draft) == nil)
            #expect(AgentDirectoryName.workspace(for: "Strasse", taken: ["straße", "Straße-2"]) == "strasse-3")
            for name in [#"営業\東京"#, "a\\\u{3099}b", String(repeating: "👩‍💻", count: 80)] {
                let folder = AgentDirectoryName.workspace(for: name, taken: [])
                #expect(AgentSettings.WorkspaceScope(workspaceID: workspace.id, workspaceFolder: folder) != nil)
            }
        }

        @Test func accountAnalystDeclaresOptionalSlackAndEmailAndKeepsMeetingsBuiltIn() {
            let connectors = AgentTemplate.accountAnalyst.package.definition.connectors
            #expect(!connectors.contains { $0.kind == .meetings })
            #expect(connectors.filter { ["slack", "email"].contains($0.id) }.count == 2)
            #expect(connectors.filter { ["slack", "email"].contains($0.id) }.allSatisfy { $0.kind == .mcp && !$0.required })
        }

        @Test func accountAnalystUsesConfirmedMeetingsAndLocalFileTools() async throws {
            let runtime = TestPiRuntime { _ in TestPiTransport() }
            defer { try? FileManager.default.removeItem(at: runtime.rootURL) }
            let workspace = WorkspaceRecord(id: .v7(), path: nil, name: "Customer Work", createdAt: .now, lastOpenedAt: .now)
            let store = try await Task.detached {
                let database = try AppDatabaseManager(path: ":memory:").dataStore
                try await WorkspaceStore(database: database).insertWorkspaceAsync(workspace)
                return ChatThreadStore(dbQueue: database)
            }.value
            let service = ChatSessionEngine(
                runtime: runtime.service, historyStore: store, workingDirectory: PiWorkingDirectory(override: runtime.rootURL),
                agentLocator: PiAgentDirectoryLocator(applicationSupportURL: runtime.rootURL)
            )
            let owner = AgentsModel(service: service, workspaces: { [workspace] })
            owner.browseTemplates()
            owner.apply(.accountAnalyst)
            #expect(owner.draft?.workspaceID == nil)
            #expect(try owner.workspaceScope(for: #require(owner.draft)) == .all)
            owner.draft?.workspaceID = workspace.id
            let preset = try #require(AgentTemplate.accountAnalyst.timer)
            let agent = try #require(await owner.save())
            owner.browseTemplates()
            owner.apply(.accountAnalyst)
            let second = try #require(await owner.save())
            #expect(second.id != agent.id && second.directory != agent.directory)
            #expect(second.settings.workspaceScope == .all)
            #expect(try await service.agentRecords().count == 2)
            let saved = try await service.agent(agent.id)
            let dashboard = try #require(try await service.agentViews(agent.id).first)
            #expect(!dashboard.isApp && dashboard.path == "work/Accounts/dashboard.html")
            #expect(saved.settings.workspaceScope?.workspaceID == workspace.id)
            let scope = try #require(saved.settings.workspaceScope)
            #expect(scope.path == "Workspaces/customer-work")
            let home = try await service.botHome(saved)
            try await Task.detached {
                let folder = home.appending(path: "work/Accounts")
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try Data("Portfolio".utf8).write(to: folder.appending(path: "dashboard.html"))
            }.value
            #expect(try await service.viewHTML(agent.id, view: dashboard, path: dashboard.path) == Data("Portfolio".utf8))
            let settings = try await service.orchestrator.loadAlwaysOnSettings(agent.id)
            let source = try #require(settings.sources.first)
            #expect(settings.timers.count == 1)
            let timer = try #require(settings.timers.first)
            #expect(timer.note == preset.note)
            #expect(timer.enabled && timer.schedule == "every monday at 08:00")
            #expect(settings.sources.count == 1 && source.enabled && source.kind == "meeting")
            #expect(source.sourceOptions.meetingStarted == false && source.sourceOptions.meetingEnded == true)
            #expect(source.sourceOptions.waitForTranscript == true)
            #expect(agent.settings.workerDeniedTools == AgentWorkerTools.commands)
            let soul = try await service.orchestrator.loadBotSoul(agent.id)
            #expect(soul == AgentTemplate.accountAnalyst.soul)
            #expect(AgentTemplate.accountAnalyst.soul.contains("account-analysis"))
            let other = AgentViewDefinition(name: "Report", path: "work/Report.HTML")
            try await service.saveAgentViews(agent.id, definitions: [dashboard, other], replacing: [dashboard])
            try await service.orchestrator.changeAgentSettings(agent.id) { $0.workspaceScope = nil }
            try await service.saveAgentViews(agent.id, definitions: [dashboard], replacing: [dashboard, other])
            try await service.saveAgentViews(agent.id, definitions: [dashboard, other], replacing: [dashboard])
            try await service.saveAgentViews(agent.id, definitions: [], replacing: [dashboard, other])
            #expect(try await service.agentViews(agent.id).isEmpty)
        }

        @Test func creationAppliesTheSelectedTemplateAndSettingsCanChangeIt() async throws {
            let runtime = TestPiRuntime { _ in TestPiTransport() }
            defer { try? FileManager.default.removeItem(at: runtime.rootURL) }
            let store = try await Task.detached {
                try ChatThreadStore(dbQueue: AppDatabaseManager(path: ":memory:").dataStore)
            }.value
            let service = ChatSessionEngine(
                runtime: runtime.service, historyStore: store, agentLocator: PiAgentDirectoryLocator(applicationSupportURL: runtime.rootURL)
            )
            let owner = AgentsModel(service: service)
            owner.browseTemplates()
            owner.apply(.meetingPrep)
            owner.cancelEditor()
            owner.apply(.meetingFollowUp)
            #expect(owner.draft?.template == .meetingFollowUp)
            owner.draft?.name = "Custom follow-up"
            owner.draft?.soul = "Ignored blank-agent draft"
            #expect(try await service.agentRecords().isEmpty)
            let agent = try #require(await owner.save())
            #expect(owner.draft == nil && owner.templateGallery == nil)
            #expect(agent.name == "Custom follow-up")
            #expect(agent.settings.workerDeniedTools == AgentWorkerTools.fileChanges + AgentWorkerTools.commands)
            let panel = DahliaBotPanelModel(service: service, runtime: runtime.service)
            panel.open(agentID: agent.id, tab: .settings)
            await panel.refresh()
            let source = try #require(panel.sources.first)
            #expect(panel.timers.isEmpty)
            #expect(panel.sources.count == 1 && source.enabled && source.kind == "meeting")
            #expect(source.name == "Meeting")
            #expect(source.agentID == agent.id && source.server.isEmpty && source.connectionID.isEmpty)
            #expect(source.sourceOptions.meetingStarted == false && source.sourceOptions.meetingEnded == true)
            #expect(source.sourceOptions.waitForTranscript == true)
            #expect(try await service.orchestrator.loadBotSoul(agent.id) == AgentTemplate.meetingFollowUp.soul)

            panel.edit(source)
            panel.draft?.meetingEnded = false
            #expect(panel.draft?.needsMeetingEvent == true)
            await panel.saveDraft()
            #expect(panel.error == L10n.agentMeetingChooseEvent)
            panel.draft?.meetingStarted = true
            await panel.saveDraft()
            #expect(panel.error == nil && panel.draft == nil)
            #expect(panel.sources.first?.sourceOptions.meetingStarted == true && panel.sources.first?.sourceOptions.meetingEnded == false)
            #expect(panel.sources.first?.sourceOptions.waitForTranscript == true)
            panel.edit(nil)
            panel.chooseMeetings()
            panel.draft?.name = ""
            panel.draft?.meetingStarted = true
            await panel.saveDraft()
            #expect(panel.sources.count == 2)
            #expect(panel.sources.last?.name == "Meeting")
            #expect(panel.sources.last?.sourceOptions == .init(meetingStarted: true, meetingEnded: true))
            panel.edit(source)
            await panel.deleteDraft()
            #expect(panel.sources.count == 1 && panel.sources.first?.id != source.id)

            owner.browseTemplates()
            owner.apply(.meetingPrep)
            let prep = try #require(await owner.save())
            let calendar = try #require(try await service.orchestrator.loadAlwaysOnSettings(prep.id).sources.first)
            #expect(calendar.kind == "calendar" && calendar.leadHours == 24 && calendar.dailyAt == nil)
            owner.browseTemplates()
            owner.newAgent()
            #expect(owner.draft?.template == nil && owner.templateGallery == nil)
            owner.draft?.name = AgentTemplate.meetingFollowUp.name
            let manual = try #require(await owner.save())
            #expect(manual.settings.workspaceScope?.path == "Workspaces/__all__")
            #expect(manual.settings.workerDeniedTools.isEmpty)
            #expect(try await service.orchestrator.loadAlwaysOnSettings(manual.id).sources.isEmpty)
        }
    }
#endif
