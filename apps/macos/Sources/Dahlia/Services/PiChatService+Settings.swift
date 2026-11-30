import DahliaRuntimeSupport
import Foundation
import GRDB

extension PiChatService {
    /// The bridge methods behind `settings_search`, `settings_set` (prepare and commit), and `settings_open`.
    static let settingsToolMethods: Set = ["settings_search", "settings_prepare", "settings_commit", "settings_open"]

    /// Only a chat the user is in changes settings or opens Settings; agents and the helpers chats start only read.
    nonisolated static func settingsTools(profile: PiExecutionProfile, isChild: Bool) -> [String] {
        switch profile {
        case .interactive: isChild ? ["settings_search"] : ["settings_search", "settings_set", "settings_open"]
        case .bot: ["settings_search"]
        case .review, .intake: []
        }
    }

    func settingsTool(_ method: String, payload: JSONValue, threadID: String, processID: UUID) async -> JSONValue {
        guard !Task.isCancelled, let session = sessions[threadID], session.processID == processID, session.turn?.stopRequested == false else {
            return .object(["error": .string("This turn has stopped.")])
        }
        let isChild = (try? history().thread(id: threadID, accountID: AppAccount.key).parentThreadID) != nil
        let tool = ["settings_prepare", "settings_commit"].contains(method) ? "settings_set" : method
        guard Self.settingsTools(profile: session.profile, isChild: isChild).contains(tool) else {
            return .object(["error": .string("This chat cannot use \(tool).")])
        }
        guard let turnID = session.turn?.id else { return .object(["error": .string("This turn has stopped.")]) }
        let taskID = UUID()
        let task = Task { @MainActor in
            switch method {
            case "settings_search": await SettingsToolService.shared.search(payload, approvalMethod: session.approvalMethod)
            case "settings_prepare": await SettingsToolService.shared.prepare(payload, threadID: turnID.uuidString)
            case "settings_commit": await SettingsToolService.shared.commit(payload, threadID: turnID.uuidString)
            default: await SettingsToolService.shared.open(payload)
            }
        }
        sessions[threadID]?.turn?.nativeToolTasks[taskID] = task
        defer {
            if sessions[threadID]?.turn?.id == turnID { sessions[threadID]?.turn?.nativeToolTasks[taskID] = nil }
        }
        return await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }

    func cancelNativeToolTasks(_ turn: Turn) {
        turn.nativeToolTasks.values.forEach { $0.cancel() }
        Task { @MainActor in SettingsToolService.shared.discard(threadID: turn.id.uuidString) }
    }

    func agentRecords() throws -> [AgentRecord] {
        try history().dbQueue.read { try AgentRecord.order(Column("createdAt"), Column("id")).fetchAll($0) }
    }
}
