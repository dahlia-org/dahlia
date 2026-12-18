import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import Foundation
import os

package extension ChatSessionEngine {
    func connection(threadID: String) async throws -> PiRPCConnection {
        await runtime.observeProviderChanges { [weak self] in await self?.providerAccountsDidChange() }
        try await runtime.requireConfigured()
        let record = try history().thread(id: threadID, accountID: AppAccount.key)
        if let session = sessions[threadID] {
            if await session.connection.isOpen {
                guard sessions[threadID]?.connection === session.connection else { return try await connection(threadID: threadID) }
                if sessions[threadID]?.turn != nil { return session.connection }
                let tracingCurrent = await runtime.hasCurrentChatTracing(session.connection)
                guard sessions[threadID]?.connection === session.connection else { return try await connection(threadID: threadID) }
                if sessions[threadID]?.turn != nil { return session.connection }
                if try isCurrentConfiguration(session, threadID: threadID, tracingCurrent: tracingCurrent) { return session.connection }
                // Process configuration is fixed at startup. Reopen idle threads before the next turn, including revocations.
                await closeSession(threadID)
                return try await connection(threadID: threadID)
            }
            if sessions[threadID]?.connection === session.connection {
                sessions[threadID] = nil
                finish(session.turn, error: PiRuntimeError.backendResetForSafety)
                endTurn(of: session, threadID: threadID, status: "failed")
                await runtime.close(session.connection)
            }
            return try await connection(threadID: threadID)
        }
        if let task = opening[threadID] { return try await task.value }
        let existingFile = try await findSessionFile(id: threadID)
        if existingFile == nil {
            guard try freshSessions[threadID] != nil || !history().hasAssistantReply(threadID: threadID) else {
                throw PiRuntimeError.rpcError(code: nil, message: L10n.chatResumeStateMissing)
            }
            newThreads[threadID] = try (agentLocator.sessionsURL(), record.model ?? "")
        }
        let sessionID = try freshSessions[threadID] ?? history().piSessionID(threadID: threadID)
        let task = Task {
            try await self.openThreadFromHistory(threadID: threadID, existingFile: existingFile, sessionID: sessionID, record: record)
        }
        opening[threadID] = task
        defer { opening[threadID] = nil }
        return try await task.value
    }

    /// A thread with no model chosen (an agent's Task's, or the agent's before the user picks one) starts on the model of
    /// the thread it came from (a child's parent, a Task's agent), or else on the one a new chat would get; Pi has no
    /// default model of its own unless the user set one.
    func startingModel(for record: ChatThreadRecord) async throws -> String {
        let taskAgent = historyRead("chatStartingAgent") { try inboxService().task(threadID: record.id).map { try agent($0.agentID) } }
        if let origin = record.parentThreadID ?? taskAgent?.threadID,
           let model = try history().thread(id: origin, accountID: record.accountID).model?.nilIfBlank {
            return model
        }
        let request = AgentRequest(model: nil, developerInstructions: "", inputs: [], outputSchema: Data())
        return await (try? PiRuntimeService.resolvedModel(for: request, in: runtime.models(), directory: runtime.directory).model) ?? ""
    }

    /// The thread's session if `connection` is still its live process.
    @discardableResult
    func live(_ threadID: String, _ connection: PiRPCConnection) throws -> Session {
        guard let session = sessions[threadID], session.connection === connection else {
            throw PiRuntimeError.backendResetForSafety
        }
        return session
    }

    // Keep the immutable launch snapshot and process admission visible together.
    // swiftlint:disable:next function_body_length
    func open(
        threadID: String,
        sessionFile: URL? = nil,
        sessionArguments: [String],
        isCommandDiscovery: Bool = false
    ) async throws -> PiRPCConnection {
        let processID = UUID.v7()
        let generation = providerGeneration
        try await runtime.requireConfigured()
        let profile = try isCommandDiscovery ? .interactive : launchProfile(threadID)
        // Connection settings and tools share one launch snapshot. Existing processes keep their connections.
        let mcp = mcpSettings()
        let mcpServers = mcp.piServers
        let scope = try launchScope(profile, threadID: threadID, workRoot: workingDirectory.url(defaults: preferences))
        let owner = try history().agents.agent(ofThread: threadID)
        let worker = try history().agents.workerAgent(threadID)
        let target = (owner ?? worker)?.settings.workspaceScope
        let workerScope = worker?.settings.workspaceScope
        let workURL = try workerScope.map { try PiWorkingDirectory.workerDirectory(root: scope.cwd, scope: $0) } ?? scope.cwd
        let fileAccess = workerScope == nil ? scope.fileAccess ?? fileAccessSettings() : PiFileAccessSettings()
        // Pi runs a thread in the folder its session file names, so an older thread moves to the folder set now.
        if let sessionFile {
            try PiChatSessionFiles.setWorkingDirectory(workURL, in: sessionFile)
        }
        let mcpCommand = try DahliaMCPBundle.command(
            executableURL: mcpExecutableURL ?? adapters.resolveMCPExecutable(), workspaceID: target?.workspaceID
        )
        let dataPaths = try target?.workspaceID == nil ? dataAccessPrompt(fileAccess) : "\nRead meeting data through Dahlia MCP only."
        // Native MCP starts configured servers before tool hooks. Keep the shared file empty and register only
        // this process's immutable snapshot through the extension, so simultaneous launches cannot broaden it.
        try PiProviderConfiguration.writeMCPServers([:], agentURL: agentLocator.agentURL())
        let scopedServers = scope.servers ?? mcpServers.keys.sorted()
        // An agent's worker goes without the tools the agent turned off for its workers.
        let workerDenied = worker?.settings.workerDeniedTools ?? []
        let serverNames = AgentWorkerTools.servers(["dahlia"] + scopedServers, denied: workerDenied)
        let dahliaMCPCommand = try serverNames.contains("dahlia") ? AgentLearningText.json(mcpCommand) : ""
        let serverConfiguration = try AgentLearningText.json(mcpServers.filter { serverNames.contains($0.key) })
        // `--no-extensions` also drops Pi's MCP extension; explicitly enable it and the tools chat may call.
        let isChild = try !isCommandDiscovery && history().thread(id: threadID, accountID: AppAccount.key).parentThreadID != nil
        let omnigentConnectionID = omnigentConnection()
        let omnigentWorkspace = omnigentConnectionID.flatMap { id in
            runtime.directory.databricksConnections().first { $0.id == id }?.workspaceURL.absoluteString
        }
        let threadTools = PiExecutionProfile.readThreadTools + (isChild ? [] : PiExecutionProfile.manageThreadTools)
            + (omnigentConnectionID == nil ? [] : Self.readOmnigentTools + (isChild ? [] : ["omni_create_session"]))
        let memorySetting = AgentLearningSettings.memoryEnabled(AppAccount.key, defaults: self.preferences)
        let memoryEnabled = profile != .bot && memorySetting
        // An agent saves from its own thread, mostly to its own notes (`learningTool` decides per run); its helpers only read.
        let agentMemory = profile == .bot && !isChild && memorySetting
        let learningTools = profile == .bot ? (agentMemory ? ["memory"] : []) : ["skills_list", "skill_view"] +
            (profile == .interactive ? ["skill_manage", "skill_optimize"] + (memoryEnabled ? ["memory"] : []) : [])
        let agentURL = try agentLocator.agentURL()
        // Pi reads a missing web search setting as on, Dahlia as off.
        let webAccessURL = AgentWebAccessSettings.entryURL(agentURL: agentURL)
        var webAccess = false
        if profile == .interactive, !AgentWorkerTools.isDenied(AgentWorkerTools.web[0], by: workerDenied),
           FileManager.default.fileExists(atPath: webAccessURL.path) {
            try AgentWebAccessSettings.writeDefault(agentURL: agentURL)
            webAccess = try workerScope?.analyzesAccounts != true || AgentWebAccessSettings.load(agentURL: agentURL).webSearchEnabled
        }
        // pi-mcp-elicitation always replaces Pi's MCP extension; Dahlia's extension knows MCP tools by it.
        let mcpExtension = (try? runtime.resourceURL("dahlia-mcp.ts").path) ?? "builtin:mcp"
        let profileTools = profileToolNames(
            profile,
            isChild: isChild,
            learningTools: learningTools,
            threadTools: threadTools,
            webAccess: webAccess,
            serverNames: serverNames
        )
        let tools = AgentWorkerTools.tools(profileTools, denied: workerDenied)
        // The extension registers the sign-ins named by this process snapshot.
        let agentName = owner?.name ?? ""
        var arguments = sessionArguments + [
            "-e", mcpExtension,
            "--tools", tools.joined(separator: ","),
            "--system-prompt", profile == .bot
                ? (isChild ? AgentPrompts.botTaskSystemPrompt(name: agentName) : Self.botSystemPrompt(name: agentName))
                : ChatPrompts.systemPrompt + dataPaths,
        ]
        try await appendLaunchInstructions(&arguments, profile: profile, threadID: threadID, memorySetting: memorySetting, isChild: isChild)
        let reviewArguments = Array(arguments.dropFirst(sessionArguments.count))
        let skill = try target?.analyzesAccounts == true ? PiBundle.analysisSkill(resources: runtime.resources) : nil
        if let target { arguments += try PiBundle.workspaceArguments(target, skill: skill, profile: profile) }
        let memoryPrompt = try launchMemoryPrompt(threadID: threadID, profile: profile, memoryEnabled: memoryEnabled)
        if let memoryPrompt { arguments += ["--append-system-prompt", memoryPrompt] }
        // The index is an optimization: without the ranking it keeps Pi's order.
        let skillRank: [String]
        do { skillRank = try await skillService().indexRank(account: AppAccount.key) } catch {
            adapters.reportError(error, "chatSkillIndexRank")
            skillRank = []
        }
        // Profile context is private live input, never part of the durable learning snapshot above.
        let profilePrompt = await UserProfile.prompt(userProfile())
        let connection = try await runtime.connect(
            .init(
                mode: .chat,
                cwd: workURL,
                arguments: arguments,
                environment: Self.launchEnvironment(
                    memoryEnabled: memoryEnabled || agentMemory, workerDenied: workerDenied, dahliaMCPCommand: dahliaMCPCommand,
                    serverNames: serverNames, serverConfiguration: serverConfiguration,
                    omnigentWorkspace: omnigentWorkspace ?? omnigentConnectionID?.uuidString ?? "",
                    webAccessPath: webAccess ? webAccessURL.path : "", mcpExtension: mcpExtension, skillRank: skillRank
                ),
                fileAccess: fileAccess, workspaceScope: target, profile: profile, privateAppendedSystemPrompt: profilePrompt
            ),
            chatBridge: { [weak self] method, payload in
                guard let self else { return .string(method == "approval" ? "cancel" : "ask") }
                return try await self.handleChatBridge(method, payload: payload, threadID: threadID, processID: processID)
            }
        )
        sessions[threadID] = try Session(
            processID: processID, providerGeneration: generation, connection: connection, fileAccess: fileAccess,
            scopedWorker: worker?.scopedWorker, analysisSkill: skill,
            reviewArguments: reviewArguments, reviewMemoryPrompt: memoryPrompt, reviewEnvironment: [
                "DAHLIA_PI_MCP_COMMAND": dahliaMCPCommand,
                "DAHLIA_PI_MCP_SERVERS": AgentLearningText.json(serverNames),
            ],
            profile: profile, isAgentThread: profile == .bot && !isChild && isSuperAgentThread(threadID), memoryEnabled: memorySetting,
            omnigentConnectionID: omnigentConnectionID,
            // `omnigent` names the approvals of `omni_create_session`, `calendar` those of the calendar's writes.
            mcpServers: Set(serverNames + (tools.contains("omni_create_session") ? ["omnigent"] : []) + Self.calendarApprovalServers(tools))
        )
        Task { await self.pump(threadID: threadID, processID: processID, connection: connection) }
        if let name = pendingNames.removeValue(forKey: threadID) {
            _ = try? await connection.request("set_session_name", ["name": JSONValue.string(name)])
        }
        return connection
    }

    /// Closes the process once no chat view holds the thread and no turn runs.
    func closeIfUnused(_ threadID: String) async {
        guard leases[threadID] == nil, startingTurns[threadID] == nil, sessions[threadID]?.turn == nil else { return }
        await closeSession(threadID)
    }

    /// A delayed cleanup must not close a replacement process or a turn still preparing its first prompt.
    func closeIdleSession(_ threadID: String, processID: UUID?) async {
        guard sessions[threadID]?.processID == processID,
              sessions[threadID]?.turn == nil, startingTurns[threadID] == nil else { return }
        await closeSession(threadID)
    }

    func currentCalendarSnapshot() async -> AgentCalendarSnapshot { await calendarSnapshot() }

    func beginIntakeTurn(_ run: ChatRunRecord, inputs: [AgentInput], effort: String) async throws -> ChatTurnHandle {
        scheduledRuns[run.threadID] = run
        defer { if scheduledRuns[run.threadID]?.id == run.id { scheduledRuns[run.threadID] = nil } }
        return try await beginTurn(
            threadID: run.threadID, inputs: inputs, model: nil, effort: effort,
            approvalMethod: .ask, startsFreshSession: true
        )
    }

    func cancelIntakeOpening(_ threadID: String) async {
        opening[threadID]?.cancel()
        await closeSession(threadID)
    }

    func openIntake(threadID: String, sessionArguments: [String]) async throws -> PiRPCConnection {
        let processID = UUID.v7()
        let generation = providerGeneration
        let (connection, effort) = try await orchestrator.makeIntakeConnection(threadID: threadID, sessionArguments: sessionArguments)
        do { try Task.checkCancellation() } catch { await runtime.close(connection)
            throw error
        }
        sessions[threadID] = Session(
            processID: processID, providerGeneration: generation, connection: connection, fileAccess: PiFileAccessSettings(),
            effort: effort, profile: .intake, memoryEnabled: false
        )
        Task { await self.pump(threadID: threadID, processID: processID, connection: connection) }
        return connection
    }

    func closeSession(_ threadID: String) async {
        guard let session = sessions.removeValue(forKey: threadID) else { return }
        finish(session.turn, error: CancellationError())
        endTurn(of: session, threadID: threadID, status: "interrupted")
        await runtime.close(session.connection)
    }

    // Routes one process's events to its current turn until the process exits.

    private func handleChatBridge(_ method: String, payload: JSONValue, threadID: String, processID: UUID) async throws -> JSONValue {
        if sessions[threadID]?.turn?.run.origin == "introduction", method != "optimizerResult",
           let domain = PiBridgeMethod(rawValue: method)?.domain,
           [.orchestration, .agents, .calendar, .settings, .learning].contains(domain) {
            return .object(["error": .string("Send only your first message. Wait for the user before starting work.")])
        }
        if Self.learningToolMethods.contains(method) {
            return await learningToolResult(method, payload: payload, threadID: threadID, processID: processID)
        }
        if method == "skillUsage" {
            await learning.recordSkillUse(payload)
            return .null
        }
        if method == "botTool" {
            return try await threadBotTool(payload, threadID: threadID, processID: processID)
        }
        if method == "otel_context" {
            return traceContext(payload, threadID: threadID)
        }
        // Recorded even after the turn stopped, so the run does not stay running.
        if method == "optimizerResult" {
            do {
                return try await learning.optimizerResult(payload, account: AppAccount.key, root: skillsRoot())
            } catch { return .object(["success": .bool(false), "error": .string(error.localizedDescription)]) }
        }
        do {
            if Self.threadToolMethods.contains(method) {
                return try await threadTool(method, payload: payload, threadID: threadID, processID: processID)
            }
            if method.hasPrefix("omni_") {
                return try await omnigentTool(method, payload: payload, threadID: threadID, processID: processID)
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch { return .object(["error": .string(error.localizedDescription)]) }
        return await answer(method, payload: payload, threadID: threadID, processID: processID)
    }

    private func dataAccessPrompt(_ fileAccess: PiFileAccessSettings) throws -> String {
        let accessDescription = fileAccess.grants.map {
            "\($0.access.rawValue) (\($0.isDirectory ? "directory and descendants" : "file only")): \($0.path)"
        }.joined(separator: "\n")
        return try """

        Dahlia's database: \(MeetingAccessStore.defaultDatabaseURL.path)
        Dahlia's screenshots: \(adapters.screenshotsDirectory.path)
        Your account skills folder (managed through skill_manage): \(agentLocator.agentURL().appending(path: "skills").path)
        Additional file access (protected Dahlia data and runtime code remain restricted):
        \(accessDescription.isEmpty ? "None" : accessDescription)
        """
    }

    private func profileToolNames(
        _ profile: PiExecutionProfile, isChild: Bool, learningTools: [String], threadTools: [String], webAccess: Bool, serverNames: [String]
    ) -> [String] {
        profile.fileTools + learningTools + (profile == .interactive ? threadTools : [])
            + Self.settingsTools(profile: profile, isChild: isChild)
            // Super Agent's delegated task is a helper: it only reads threads, like any child.
            +
            (profile == .bot ?
                (isChild ? PiExecutionProfile.readThreadTools : PiExecutionProfile.botTools + PiExecutionProfile.readThreadTools + PiExecutionProfile
                    .manageThreadTools) : [])
            + Self.calendarTools(profile, isChild: isChild)
            + (webAccess ? AgentWebAccessSettings.toolNames : []) + serverNames.map { "mcp__\($0)__*" }
            // Pi's resource tools, such as reading Dahlia MCP's skill:// files; dahlia.ts limits them to these servers.
            + (profile == .interactive ? Self.mcpResourceToolNames : [])
            // pi-mcp-events' tools, for subscribing to a server's events; dahlia.ts limits them to these servers too. An
            // agent, whose only server is Dahlia, follows a meeting with them.
            + (profile == .interactive || profile == .bot && !isChild ? Self.mcpEventToolNames : [])
    }

    private func appendLaunchInstructions(
        _ arguments: inout [String], profile: PiExecutionProfile, threadID: String, memorySetting: Bool, isChild: Bool
    ) async throws {
        let instructions = Self.customInstructionsPrompt(customInstructions())
        if !instructions.isEmpty { arguments += ["--append-system-prompt", instructions] }
        arguments += try botArguments(profile, threadID: threadID, memoryEnabled: memorySetting, isChild: isChild)
        // Only the agent's own thread launches threads; a changed toggle reaches it when its Pi next starts.
        if profile == .bot, agent(currentThread: threadID)?.settings.smartRouting == true,
           let routing = await Self.smartRoutingPrompt(models: (try? runtime.models()) ?? [], directory: runtime.directory) {
            arguments += ["--append-system-prompt", routing]
        }
        if profile != .bot {
            arguments += ["--append-system-prompt", adapters.learning.learningPrompts()["skills_guidance"] ?? ""]
            for skill in runtime.presetSkillURLs() {
                arguments += ["--skill", skill.path]
            }
        }
    }

    private func launchMemoryPrompt(threadID: String, profile: PiExecutionProfile, memoryEnabled: Bool) throws -> String? {
        let memorySnapshot = try memoryEnabled ? memoryService().snapshot(account: AppAccount.key) : nil
        // An agent's thread gets its memory in `botArguments`.
        if profile != .bot { memoryAtLaunch[threadID] = memorySnapshot }
        return memorySnapshot.map {
            (adapters.learning.learningPrompts()["memory_guidance"] ?? "") + " " + AgentMemoryService.grounding + "\n\n" + $0
        }
    }

    private static func launchEnvironment(
        memoryEnabled: Bool,
        workerDenied: [String],
        dahliaMCPCommand: String,
        serverNames: [String],
        serverConfiguration: String,
        omnigentWorkspace: String,
        webAccessPath: String,
        mcpExtension: String,
        skillRank: [String]
    ) throws -> [String: String] {
        try [
            "DAHLIA_PI_MEMORY_ENABLED": memoryEnabled ? "1" : "0",
            // Patterns narrower than a whole tool or server, which `--tools` cannot drop; the extension blocks them.
            "DAHLIA_PI_WORKER_DENIED_TOOLS": AgentLearningText.json(workerDenied),
            "DAHLIA_PI_MCP_COMMAND": dahliaMCPCommand,
            // The only MCP servers whose tools chat may call; the extension blocks every other server.
            "DAHLIA_PI_MCP_SERVERS": String(decoding: JSONEncoder().encode(serverNames), as: UTF8.self),
            "DAHLIA_PI_MCP_CONFIG": serverConfiguration,
            "DAHLIA_PI_OMNIGENT_WORKSPACE": omnigentWorkspace,
            // Dahlia starts this standalone MCP worker under its dedicated Seatbelt profile.
            "DAHLIA_PI_WEB_ACCESS": webAccessPath,
            "DAHLIA_PI_MCP_EXTENSION": mcpExtension,
            // The skill index keeps descriptions of recently used skills first; fixed for the process.
            "PI_SKILL_INDEX_RANK": skillRank.joined(separator: ","),
        ]
    }

    private func isCurrentConfiguration(_ session: Session, threadID: String, tracingCurrent: Bool) throws -> Bool {
        // Reopen scoped workers from history so each turn validates the current sandbox directory.
        try session.scopedWorker == nil && history().agents.workerAgent(threadID)?.settings.workspaceScope == nil &&
            tracingCurrent && session.providerGeneration == providerGeneration &&
            (session.profile == .bot || session.fileAccess == fileAccessSettings()) &&
            session.profile == launchProfile(threadID) &&
            session.memoryEnabled == AgentLearningSettings.memoryEnabled(AppAccount.key, defaults: preferences) &&
            session.omnigentConnectionID == omnigentConnection()
    }

    private func openThreadFromHistory(
        threadID: String, existingFile: URL?, sessionID: String, record: ChatThreadRecord
    ) async throws -> PiRPCConnection {
        if let url = existingFile {
            newThreads[threadID] = nil
            return try await open(threadID: threadID, sessionFile: url, sessionArguments: ["--session", url.path])
        }
        guard let thread = newThreads[threadID] else { throw PiRuntimeError.invalidProtocolResponse }
        let sessionArguments = ["--session-dir", thread.directory.path, "--session-id", sessionID]
        // Intake names its own model when it launches.
        if try launchProfile(threadID) == .intake { return try await openIntake(threadID: threadID, sessionArguments: sessionArguments) }
        let model = if let chosen = thread.model.nilIfBlank { chosen } else { try await startingModel(for: record) }
        let connection = try await open(threadID: threadID, sessionArguments: sessionArguments + (model.isEmpty ? [] : ["--model", model]))
        sessions[threadID]?.model = model
        return connection
    }

}
