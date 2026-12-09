import DahliaFoundation

/// Wire names stay stable; each owner registers only its domain's bridge handler.
package enum PiBridgeMethod: String, CaseIterable, Sendable {
    case token
    case otelContext = "otel_context"
    case sessionSlimReady
    case contextUpdate = "context_update"
    case approval, approvalMode, approvalCheck, reviewModel, reviewTriage
    case memory, skillsList = "skills_list", skillView = "skill_view", skillManage = "skill_manage"
    case optimizerInput, optimizerResult, skillUsage, skillStore, curatorReport
    case threadList = "thread_list", threadSearch = "thread_search", threadRead = "thread_read"
    case threadLaunch = "thread_launch", delegateTask = "delegate_task", taskStatus = "task_status", taskCancel = "task_cancel"
    case threadSend = "thread_send", threadWait = "thread_wait", threadInterrupt = "thread_interrupt", threadUpdate = "thread_update"
    case omniListAgents = "omni_list_agents", omniListSessions = "omni_list_sessions"
    case omniCreateSession = "omni_create_session", omniGetSession = "omni_get_session"
    case eventRecord, intakeSeen, intakeReadFailed, botTool, calendarTool
    case settingsSearch = "settings_search", settingsPrepare = "settings_prepare"
    case settingsCommit = "settings_commit", settingsOpen = "settings_open"

    package enum Domain: Sendable, Hashable {
        case authentication, session, conversation, learning, orchestration, agents, calendar, settings
    }

    package var domain: Domain {
        switch self {
        case .token: .authentication
        case .otelContext, .sessionSlimReady: .session
        case .contextUpdate, .approval, .approvalMode, .approvalCheck, .reviewModel, .reviewTriage: .conversation
        case .memory, .skillsList, .skillView, .skillManage, .optimizerInput, .optimizerResult, .skillUsage, .skillStore, .curatorReport: .learning
        case .threadList, .threadSearch, .threadRead, .threadLaunch, .delegateTask, .taskStatus, .taskCancel,
             .threadSend, .threadWait, .threadInterrupt, .threadUpdate,
             .omniListAgents, .omniListSessions, .omniCreateSession, .omniGetSession: .orchestration
        case .eventRecord, .intakeSeen, .intakeReadFailed, .botTool: .agents
        case .calendarTool: .calendar
        case .settingsSearch, .settingsPrepare, .settingsCommit, .settingsOpen: .settings
        }
    }

    fileprivate var unavailableResponse: JSONValue {
        switch self {
        case .approval: .string("decline")
        case .approvalMode: .string("ask")
        case .reviewModel: .string("")
        default: .null
        }
    }
}

package struct PiBridgeRegistry: Sendable {
    package typealias Handler = @Sendable (PiBridgeMethod, JSONValue) async throws -> JSONValue
    private let handlers: [PiBridgeMethod.Domain: Handler]

    package init(handlers: [PiBridgeMethod.Domain: Handler]) {
        self.handlers = handlers
    }

    package func handle(_ wireMethod: String, _ payload: JSONValue) async throws -> JSONValue {
        guard let method = PiBridgeMethod(rawValue: wireMethod) else { throw PiRuntimeError.invalidProtocolResponse }
        guard let handler = handlers[method.domain] else { return method.unavailableResponse }
        return try await handler(method, payload)
    }
}
