import Foundation

package enum PiExecutionProfile: String, Sendable {
    /// `intake` reads one always-on Source and records what it read; it cannot write anything else. `bot` is Super Agent's
    /// thread (and the tasks it delegates): it talks with the user and routes events, reads Dahlia's meetings and its home,
    /// and hands work to ordinary threads with the thread tools.
    case interactive, review, intake, bot

    package nonisolated static let calendarReadTools = ["calendar_event_list", "calendar_event_get", "calendar_freebusy_query"]
    package nonisolated static let calendarWriteTools = [
        "calendar_event_create",
        "calendar_event_update",
        "calendar_event_delete",
        "calendar_event_respond",
    ]

    package nonisolated static let readThreadTools = ["thread_list", "thread_search", "thread_read"]
    package nonisolated static let manageThreadTools = [
        "thread_launch",
        "delegate_task",
        "task_status",
        "task_cancel",
        "thread_send",
        "thread_wait",
        "thread_interrupt",
        "thread_update",
    ]
    package static let botTools = ["inbox_read", "event_close", "item_create", "task_finish", "soul_write", "remind", "schedule"]

    package var fileTools: [String] {
        switch self {
        case .interactive: ["read", "ls", "write", "edit", "bash"]
        // Seatbelt keeps its writes in its home.
        case .bot: ["read", "ls", "write", "edit"]
        case .review, .intake: []
        }
    }

    package func allows(_ tool: String, readOnly: Bool = false) -> Bool {
        switch self {
        case .interactive: true
        case .review: ["memory", "skills_list", "skill_view", "skill_manage"].contains(tool)
        case .intake: tool == "event_record" || (tool.hasPrefix("mcp__") && !tool.hasPrefix("mcp__dahlia__") && readOnly)
        // `memory` reaches only its own notes outside the user's turns; `PiExecutionProfile.learningTool` decides per run.
        case .bot: Self.botTools.contains(tool) || fileTools.contains(tool) || tool == "memory"
            || (Self.calendarReadTools + Self.calendarWriteTools).contains(tool)
            || (Self.readThreadTools + Self.manageThreadTools)
            .contains(tool) || (tool.hasPrefix("mcp__dahlia__") && readOnly)
        }
    }
}
