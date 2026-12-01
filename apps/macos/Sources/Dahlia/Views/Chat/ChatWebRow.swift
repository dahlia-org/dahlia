import Foundation

/// One row of the conversation as the chat surface draws it (`packages/ui/src/content-surface/chat.ts`). Text is
/// localized here and meeting tokens are already names, so the page only lays the row out.
enum ChatWebRow: Equatable, Encodable, Identifiable {
    struct Divider: Equatable, Encodable {
        var kind = "divider"
        let id: String
        let title: String
        /// `meeting`, `project`, `fresh`, or `compaction`.
        let icon: String
        var meetingID: String?
        var busy: Bool?
    }

    struct Reference: Equatable, Encodable {
        let id: String
        let name: String
    }

    struct User: Equatable, Encodable {
        var kind = "user"
        let id: String
        let text: String
        var steer: String?
        let images: [String]
        let references: [Reference]
        var time: String?
        var copy: String?
    }

    struct Tool: Equatable, Encodable {
        let title: String
        var failed: String?
        var input: String?
        var output: String?
    }

    struct Assistant: Equatable, Encodable {
        var kind = "assistant"
        let id: String
        let markdown: String
        var reasoning: String?
        let reasoningTitle: String
        let tools: [Tool]
        var toolsTitle: String?
        var time: String?
        var copy: String?
    }

    struct Notice: Equatable, Encodable {
        var kind = "notice"
        let id: String
        let text: String
        /// `info`, `warning`, or `error`.
        let level: String
    }

    struct Thinking: Equatable, Encodable {
        var kind = "thinking"
        let id: String
        let text: String
    }

    struct Avatar: Equatable, Encodable {
        let url: String
        let color: String
    }

    struct Work: Equatable, Encodable {
        var kind = "work"
        let id: String
        let title: String
        var avatar: Avatar?
        let steps: [ChatWebRow]
    }

    struct Running: Equatable, Encodable {
        var kind = "running"
        let id: String
        let title: String
        /// Milliseconds since 1970; the page counts the time from it.
        var startedAt: Double?
        var avatar: Avatar?
    }

    struct Section: Equatable, Encodable {
        var label: String?
        var code: String?
        var detail: String?
    }

    struct Approval: Equatable, Encodable {
        struct Action: Equatable, Encodable {
            let label: String
            var help: String?
            let primary: Bool
        }

        let id: String
        let title: String
        var reason: String?
        let sections: [Section]
        var note: String?
        let enabled: Bool
        let deny: String
        let actions: [Action]
    }

    struct RelatedThread: Equatable, Encodable {
        let id: String
        let title: String
        let detail: String
        /// `active`, `waiting`, `done`, `failed`, `interrupted`, or `none`.
        let status: String
        let statusLabel: String
        let trailing: String
        var startedAt: Double?
        let stoppable: Bool
        let approvals: [Approval]
    }

    struct Header: Equatable, Encodable {
        let title: String
        var detail: String?
    }

    struct Threads: Equatable, Encodable {
        var kind = "threads"
        let id: String
        var header: Header?
        let threads: [RelatedThread]
        let notification: Bool
    }

    case divider(Divider)
    case user(User)
    case assistant(Assistant)
    case notice(Notice)
    case thinking(Thinking)
    case work(Work)
    case running(Running)
    case threads(Threads)

    var id: String {
        switch self {
        case let .divider(row): row.id
        case let .user(row): row.id
        case let .assistant(row): row.id
        case let .notice(row): row.id
        case let .thinking(row): row.id
        case let .work(row): row.id
        case let .running(row): row.id
        case let .threads(row): row.id
        }
    }

    func encode(to encoder: Encoder) throws {
        switch self {
        case let .divider(row): try row.encode(to: encoder)
        case let .user(row): try row.encode(to: encoder)
        case let .assistant(row): try row.encode(to: encoder)
        case let .notice(row): try row.encode(to: encoder)
        case let .thinking(row): try row.encode(to: encoder)
        case let .work(row): try row.encode(to: encoder)
        case let .running(row): try row.encode(to: encoder)
        case let .threads(row): try row.encode(to: encoder)
        }
    }

    static func imageURL(_ id: UUID) -> String { "\(ChatWebSurface.scheme)://image/\(id.uuidString)" }
    static func avatarURL(_ avatar: String) -> String { "\(ChatWebSurface.scheme)://avatar/\(AgentAvatar.mascotID(avatar))" }
}

/// Builds the surface's rows from the conversation's items.
@MainActor
struct ChatWebRowBuilder {
    var meetingNamesByID: [UUID: String] = [:]
    var agent: AgentRecord?
    /// The runs of related threads, for the approvals they wait on.
    var runtimeStates: [ChatRuntimeState] = []
    /// Approvals whose decision is being sent; their buttons are disabled.
    var deciding: Set<String> = []

    func rows(for items: [ChatConversationItem]) -> [ChatWebRow] {
        items.flatMap(rows(for:))
    }

    private func rows(for item: ChatConversationItem) -> [ChatWebRow] {
        switch item {
        case let .contextDivider(_, context):
            return [.divider(contextDivider(id: item.id, context: context))]
        case let .message(message):
            var rows: [ChatWebRow] = []
            if message.startsFreshSession {
                rows.append(.divider(.init(id: "fresh-\(message.id)", title: L10n.chatNewSession, icon: "fresh")))
            }
            if message.threadResults.isEmpty {
                rows += self.rows(for: message, id: item.id, showsFooter: true)
            } else {
                rows.append(.threads(.init(
                    id: item.id,
                    threads: message.threadResults.map { relatedThread($0.thread, notification: true) },
                    notification: true
                )))
            }
            return rows
        case .thinking:
            return [.thinking(.init(id: item.id, text: L10n.chatThinking))]
        case let .work(_, steps, duration):
            return [.work(.init(
                id: item.id,
                title: L10n.chatWorkedFor(duration),
                avatar: avatar,
                steps: steps.flatMap { rows(for: $0, id: "step-\($0.id)", showsFooter: false) }
            ))]
        case let .running(_, startedAt):
            return [.running(.init(
                id: item.id,
                title: L10n.chatThinking,
                startedAt: startedAt.map { $0.timeIntervalSince1970 * 1000 },
                avatar: avatar
            ))]
        case let .relatedThreads(_, threads):
            let activeCount = threads.filter { Self.activeStatuses.contains($0.status) }.count
            return [.threads(.init(
                id: item.id,
                header: threads.count > 1 ? .init(
                    title: L10n.chatRelatedThreadCount(threads.count),
                    detail: activeCount > 0 ? L10n.chatActiveThreadCount(activeCount) : nil
                ) : nil,
                threads: threads.map { relatedThread($0, notification: false) },
                notification: false
            ))]
        }
    }

    func rows(for message: ChatMessage, id: String, showsFooter: Bool) -> [ChatWebRow] {
        switch message.role {
        case .user:
            let visibleText = ChatPromptCodec.visibleUserText(from: message.text)
            let content = ChatMeetingReference.previewContent(in: visibleText)
            let copy = displayText(visibleText)
            return [.user(.init(
                id: id,
                text: displayText(content.instruction),
                steer: message.isSteer ? L10n.chatSteer : nil,
                images: message.images.map { ChatWebRow.imageURL($0.id) },
                references: content.referenceIDs.map {
                    .init(id: $0.uuidString, name: meetingNamesByID[$0] ?? L10n.meetingUnavailable)
                },
                time: showsFooter ? message.timestamp.map(Self.time) : nil,
                copy: showsFooter ? copy.nilIfBlank : nil
            ))]
        case .assistant:
            let text = displayText(message.text)
            let showsFooter = showsFooter && message.hasResponseContent && !message.isStreaming
            return [.assistant(.init(
                id: id,
                markdown: text,
                reasoning: displayText(message.reasoning).nilIfBlank,
                reasoningTitle: L10n.chatReasoning,
                tools: message.toolActivities.map(tool),
                toolsTitle: message.toolActivities.count > 1 ? L10n.chatToolUseCount(message.toolActivities.count) : nil,
                time: showsFooter ? message.timestamp.map(Self.time) : nil,
                copy: showsFooter ? text.nilIfBlank : nil
            ))]
        case let .notice(level):
            return [.notice(.init(id: id, text: message.text, level: level.rawValue))]
        case let .compaction(compaction):
            let title = compaction.map {
                L10n.chatCompacted(from: Self.tokens($0.tokensBefore), to: Self.tokens($0.tokensAfter))
            } ?? L10n.chatCompacting
            return [.divider(.init(id: id, title: title, icon: "compaction", busy: compaction == nil ? true : nil))]
        }
    }

    private var avatar: ChatWebRow.Avatar? {
        agent.map { .init(url: ChatWebRow.avatarURL($0.avatar), color: $0.color) }
    }

    private func displayText(_ text: String) -> String {
        ChatMeetingReference.displayText(for: text, namesByID: meetingNamesByID)
    }

    private func contextDivider(id: String, context: ChatContext?) -> ChatWebRow.Divider {
        guard let context else { return .init(id: id, title: L10n.noMeetingSelected, icon: "project") }
        let name = context.displayName.nilIfBlank ?? L10n.newMeeting
        let title = context.isDraft ? L10n.chatMeetingDraft(name) : name
        return switch context {
        case let .meeting(meetingID, _, _):
            .init(id: id, title: title, icon: "meeting", meetingID: meetingID.uuidString)
        case let .meetingDraft(meetingID, _, _):
            .init(id: id, title: title, icon: "meeting", meetingID: meetingID?.uuidString)
        case .project:
            .init(id: id, title: title, icon: "project")
        }
    }

    private func tool(_ activity: ChatToolActivity) -> ChatWebRow.Tool {
        .init(
            title: [activity.name, activity.detail].compactMap(\.self).joined(separator: " "),
            failed: activity.status == .failed || activity.status == .inaccessible ? activity.text : nil,
            input: activity.input,
            output: activity.output
        )
    }

    static let activeStatuses: Set = ["queued", "running", "waitingForUser"]

    private func relatedThread(_ thread: ChatThreadSummary, notification: Bool) -> ChatWebRow.RelatedThread {
        let status = switch thread.status {
        case "queued", "running": "active"
        case "waitingForUser": "waiting"
        case "completed": "done"
        case "failed": "failed"
        case "interrupted": "interrupted"
        default: "none"
        }
        var trailing = L10n.chatRunStatus(thread.status)
        var startedAt: Double?
        if notification {
            trailing = [trailing, thread.completedAt.map(Self.time)].compactMap(\.self).joined(separator: " ")
        } else if thread.status == "waitingForUser" {
            trailing = L10n.chatThreadWaitingShort
        } else if let started = thread.startedAt {
            if let completedAt = thread.completedAt {
                trailing = Self.elapsed(from: started, to: completedAt)
            } else if ["queued", "running"].contains(thread.status) {
                startedAt = started.timeIntervalSince1970 * 1000
            }
        }
        let approvals = notification ? [] : runtimeStates.first { $0.threadID == thread.id }?.approvals ?? []
        return .init(
            id: thread.id,
            title: displayText(thread.title.nilIfBlank ?? L10n.newChat),
            detail: displayText(thread.firstMessage ?? ""),
            status: status,
            statusLabel: L10n.chatRunStatus(thread.status),
            trailing: trailing,
            startedAt: startedAt,
            stoppable: !notification && Self.activeStatuses.contains(thread.status),
            approvals: approvals.map(approval)
        )
    }

    private func approval(_ request: ChatApprovalRequest) -> ChatWebRow.Approval {
        var sections: [ChatWebRow.Section] = []
        switch request.kind {
        case .commandExecution:
            if request.command != nil || request.cwd != nil {
                sections.append(.init(code: request.command, detail: request.cwd))
            }
        case .mcpToolCall:
            if request.mcpServer != nil || request.mcpTool != nil || request.mcpArguments != nil {
                let name = request.mcpServer.flatMap { server in request.mcpTool.map { "\(server).\($0)" } }
                sections.append(.init(label: name, code: request.mcpArguments))
            }
        case .fileChange:
            sections += request.fileChanges.map {
                .init(label: ChatApprovalRequest.title(for: $0), code: $0.diff.nilIfBlank)
            }
            if let grantRoot = request.grantRoot { sections.append(.init(detail: grantRoot)) }
        case .confirmation:
            break
        }
        return .init(
            id: request.id,
            title: request.title,
            reason: request.reason,
            sections: sections,
            note: request.reviewabilityMessage,
            enabled: !deciding.contains(request.id),
            deny: request.rejectionTitle,
            actions: request.approvalActions.map {
                .init(label: request.title(for: $0), help: request.helpText(for: $0), primary: $0 == .allowOnce)
            }
        )
    }

    static func time(_ date: Date) -> String {
        date.formatted(.dateTime.hour().minute())
    }

    static func tokens(_ count: Int) -> String {
        count.formatted(.number.notation(.compactName).precision(.fractionLength(0 ... 1)))
    }

    private static func elapsed(from start: Date, to end: Date) -> String {
        Duration.seconds(max(0, end.timeIntervalSince(start))).formatted(
            .units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2)
        )
    }
}
