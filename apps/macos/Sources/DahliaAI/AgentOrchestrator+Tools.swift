import DahliaDomain
import DahliaFoundation
import Foundation

extension AgentOrchestrator {
    /// What `inbox_read` returns: the events nobody decided on, the open Tasks, and the Items the user has not closed.
    package func inboxText(_ agentID: String) throws -> String {
        let inbox = try inboxService(agentID)
        let (events, tasks, items) = try inbox.inbox()
        let sources = try Dictionary(uniqueKeysWithValues: inbox.sources().map { ($0.id, $0.name) })
        return try AgentPrompts.inboxText(
            events: events,
            tasks: tasks,
            items: items,
            sources: sources,
            relatedThreads: inbox.relatedThreads(for: events)
        )
    }

    package func botTool(
        _ payload: JSONValue,
        threadID: String,
        agent: AgentRecord,
        userOrigin: Bool,
        authorization: TurnAuthorization,
        approve: @escaping @Sendable (JSONValue, Bool) async -> ChatApprovalDecision
    ) async throws -> JSONValue {
        try authorizeBotTool(threadID: threadID, agentID: agent.id, authorization: authorization)
        let name = payload.objectValue?["name"]?.stringValue ?? ""
        let args = payload.objectValue?["args"]?.objectValue ?? [:]
        func text(_ key: String) -> String { args[key]?.stringValue ?? "" }
        func list(_ key: String) -> [String] { args[key]?.arrayValue?.compactMap(\.stringValue) ?? [] }
        // Dahlia's extension sets this only after its AI review allowed the call in an Auto review thread.
        let reviewed = payload.objectValue?["reviewed"]?.boolValue == true
        let reviewOnly = payload.objectValue?["reviewOnly"]?.boolValue == true
        // An unattended turn stops with a recording and a pause; the user's own turn goes on.
        if !userOrigin { try validateBotActivity() }
        let inbox = try inboxService(agent.id)
        do {
            switch name {
            case "inbox_read":
                return try .object(["success": .bool(true), "inbox": .string(inboxText(agent.id))])
            case "remind":
                guard let at = try? Date(text("at"), strategy: .iso8601) else {
                    throw AgentInboxService.Failure(message: "Pass at as an ISO 8601 time including the time zone.")
                }
                let id = try inbox.remind(at: at, note: text("note"))
                return .object(["success": .bool(true), "event_id": .string(id)])
            case "schedule":
                return try await scheduleTool(
                    args, inbox: inbox, threadID: threadID, userOrigin: userOrigin, authorization: authorization, approve: approve,
                    reviewed: reviewed,
                    reviewOnly: reviewOnly, reviewInput: payload.objectValue?["reviewInput"]
                )
            case "soul_write":
                guard userOrigin else {
                    throw AgentInboxService.Failure(message: "Only the user's own message can change SOUL.md.")
                }
                if reviewOnly { return .object(["success": .bool(true), "reviewInput": .object(args)]) }
                return await writeSoul(
                    text("text"), threadID: threadID, agent: agent, reviewed: reviewed, authorization: authorization, approve: approve
                )
            case "event_close":
                try inbox.close(eventIDs: list("event_ids"))
            case "task_finish":
                try inbox.finishTask(threadID: text("thread_id"), status: text("status"))
            case "item_create":
                let item = try inbox.createItem(
                    kind: text("kind"), title: text("title"), body: text("body"), options: list("options"),
                    recommended: args["recommended"]?.intValue, threadID: text("thread_id").nilIfBlank,
                    meetingEventID: args["meeting_event_id"].map { $0.stringValue ?? "" }
                )
                return .object(["success": .bool(true), "item_id": .string(item.id)])
            default:
                throw AgentInboxService.Failure(message: "Unknown tool.")
            }
            return .object(["success": .bool(true)])
        } catch let failure as AgentInboxService.Failure {
            return .object(["success": .bool(false), "error": .string(failure.message)])
        }
    }

    /// The user's turn may still read third-party text. Unless the approval method skips it, confirm the effective
    /// standing request before saving it.
    private func scheduleTool(
        _ args: [String: JSONValue],
        inbox: AgentInboxService,
        threadID: String,
        userOrigin: Bool,
        authorization: TurnAuthorization,
        approve: @escaping @Sendable (JSONValue, Bool) async -> ChatApprovalDecision,
        reviewed: Bool,
        reviewOnly: Bool,
        reviewInput: JSONValue?
    ) async throws -> JSONValue {
        let action = args["action"]?.stringValue ?? ""
        func text(_ key: String) -> String? { args[key]?.stringValue }
        let id = text("schedule_id") ?? ""
        let timer: AgentTimerRecord
        if ["create", "update", "resume"].contains(action) {
            guard userOrigin else {
                throw AgentInboxService.Failure(message: "Only the user's own message can create, change, or resume a schedule.")
            }
            let previous = action == "create" ? nil : try inbox.timer(id)
            let resuming = action == "resume"
            let note = try AgentInboxService.timerNote((resuming ? previous?.note : text("note") ?? previous?.note) ?? "")
            let proposedName = (resuming ? previous?.name : text("name") ?? previous?.name) ?? note
            let name = try AgentInboxService.timerName(action == "create" ? proposedName.nilIfBlank ?? note : proposedName)
            let cadence = try AgentInboxService.timerSchedule((resuming ? previous?.schedule : text("schedule") ?? previous?.schedule) ?? "")
            let effectiveInput: JSONValue = .object([
                "action": .string(action), "schedule_id": .string(id), "name": .string(name),
                "schedule": .string(cadence), "note": .string(note),
            ])
            if reviewOnly { return .object(["success": .bool(true), "reviewInput": effectiveInput]) }
            if reviewed, reviewInput != effectiveInput {
                throw AgentInboxService.Failure(message: "The schedule changed after AI review. List it and ask again.")
            }
            let decision = await approve(.object([
                "kind": .string("confirmation"), "title": .string(L10n.agentTimerApprovalTitle),
                "message": .string(L10n.agentTimerApprovalDetails(name: name, schedule: cadence, note: note)),
            ]), reviewed)
            guard decision == .accept, !Task.isCancelled,
                  authorization.isActive, (try? agent(inbox.agentID).threadID) == threadID else {
                return .object(["success": .bool(false), "error": .string("The user did not approve the schedule change. Nothing was saved.")])
            }
            if let previous, try inbox.timer(id) != previous {
                throw AgentInboxService.Failure(message: "The schedule changed while waiting for approval. List it and ask again.")
            }
            switch action {
            case "create": timer = try inbox.createTimer(name: name, schedule: cadence, note: note)
            case "update": timer = try inbox.updateTimer(id: id, name: name, schedule: text("schedule") == nil ? nil : cadence, note: note)
            default: timer = try inbox.setTimerEnabled(id: id, enabled: true)
            }
            return .object(["success": .bool(true), "schedule": Self.timerValue(timer)])
        }
        switch action {
        case "list":
            return try .object(["success": .bool(true), "schedules": .array(inbox.timers().map(Self.timerValue))])
        case "pause":
            timer = try inbox.setTimerEnabled(id: id, enabled: false)
        case "remove":
            try inbox.removeTimer(id: id)
            return .object(["success": .bool(true)])
        default:
            throw AgentInboxService.Failure(message: "Use action list, create, update, pause, resume, or remove.")
        }
        return .object(["success": .bool(true), "schedule": Self.timerValue(timer)])
    }

    package nonisolated static func timerValue(_ timer: AgentTimerRecord) -> JSONValue {
        .object([
            "schedule_id": .string(timer.id), "name": .string(timer.name), "schedule": .string(timer.schedule), "note": .string(timer.note),
            "enabled": .bool(timer.enabled), "next": AgentInboxService.nextFire(timer).map { .string($0.ISO8601Format()) } ?? .null,
        ])
    }

    /// Replaces `SOUL.md` once the thread's approval method, or the user in the thread, approved the new text.
    private func writeSoul(
        _ text: String,
        threadID: String,
        agent: AgentRecord,
        reviewed: Bool,
        authorization: TurnAuthorization,
        approve: @escaping @Sendable (JSONValue, Bool) async -> ChatApprovalDecision
    ) async -> JSONValue {
        let home = agentLocator.agentHomeURL(agent.directory)
        let old = AgentHome.soulFile(home)
        let diff = (["--- SOUL.md", "+++ SOUL.md"] + old.split(separator: "\n", omittingEmptySubsequences: false).map { "-" + $0 }
            + text.split(separator: "\n", omittingEmptySubsequences: false).map { "+" + $0 }).joined(separator: "\n")
        let decision = await approve(.object([
            "kind": .string("fileChange"), "path": .string(home.appending(path: "SOUL.md").path), "diff": .string(diff),
            "change": .string(old.isEmpty ? "add" : "update"),
        ]), reviewed)
        guard [.accept, .acceptForSession].contains(decision) else {
            return .object(["success": .bool(false), "error": .string("The user did not approve the change. SOUL.md is unchanged.")])
        }
        do {
            try authorizeBotTool(threadID: threadID, agentID: agent.id, authorization: authorization)
            guard AgentHome.soulFile(home) == old else {
                throw AgentInboxService.Failure(message: "SOUL.md changed while waiting for approval. Read it and ask again.")
            }
            try AgentHome.saveSoul(text, home: home)
        } catch {
            return .object(["success": .bool(false), "error": .string(error.localizedDescription)])
        }
        // The saved projection may include a language changed during approval; deliver it through the next turn's context.
        return .object(["success": .bool(true)])
    }

    private func authorizeBotTool(threadID: String, agentID: String, authorization: TurnAuthorization) throws {
        try authorization.requireActive()
        try Task.checkCancellation()
        guard try agent(agentID).threadID == threadID else { throw CancellationError() }
    }
}
