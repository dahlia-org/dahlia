import SwiftUI

/// Only this reloadable window is built and mounted; the session keeps the complete loaded history.
struct ChatConversationWindow {
    static let pageSize = 40
    private var upperBound: Int?

    func range(messageCount: Int) -> Range<Int> {
        let end = min(upperBound ?? messageCount, messageCount)
        return max(0, end - Self.pageSize) ..< end
    }

    mutating func earlier(messageCount: Int) {
        upperBound = max(Self.pageSize, range(messageCount: messageCount).lowerBound)
    }

    mutating func later(messageCount: Int) {
        let end = range(messageCount: messageCount).upperBound + Self.pageSize
        upperBound = end >= messageCount ? nil : end
    }

    mutating func earliest() { upperBound = Self.pageSize }
    mutating func latest() { upperBound = nil }
}

/// The conversation of a chat, drawn by `ChatWebSurface`. This view gathers what the rows need (related threads and
/// their approvals) and carries out what the page asks for.
struct ChatConversationView: View {
    let conversationID: ChatSessionID
    let messages: [ChatMessage]
    let showsStandaloneThinking: Bool
    let meetingNamesByID: [UUID: String]
    let meetingReferencesByID: [UUID: ChatMeetingReference]
    let contentMaxWidth: CGFloat?
    let hasStoredEarlierMessages: Bool
    let isLoadingEarlierMessages: Bool
    let canLoadEarlierMessages: Bool
    let onLoadEarlierMessages: () async -> Void
    let parentThreadID: String?
    let currentRunID: UUID?
    /// The agent whose thread this is; its runs get a header with its avatar.
    var agent: AgentRecord?
    @Bindable var coordinator: ChatCoordinator
    let onOpenThread: (ChatThreadSummary) -> Void
    var meetingHoverCard: ((UUID) async -> MeetingSidebarHoverCard?)?

    @AppStorage(DahliaTypography.baseSizeUserDefaultsKey) private var interfaceTextSize = Int(DahliaTypography.defaultBaseSize)
    @State private var window = ChatConversationWindow()
    @State private var pageRevision = 0
    @State private var earlierMessagesTask: Task<Void, Never>?
    @State private var relatedThreads: [ChatThreadSummary] = []
    @State private var relatedThreadsError: String?
    @State private var relatedThreadAnchors: [String: [ChatThreadSummary]] = [:]
    @State private var deciding: Set<String> = []
    @State private var decisionError: String?

    private var relatedThreadsRevision: String {
        (parentThreadID ?? "") + coordinator.runtimeStates.map {
            "\($0.threadID):\($0.turnID):\($0.status):\($0.approvals.map(\.id).joined())"
        }.sorted().joined(separator: ",")
    }

    var body: some View {
        let range = window.range(messageCount: messages.count)
        let visibleMessages = Array(messages[range])
        VStack(spacing: 0) {
            if range.lowerBound > 0 || hasStoredEarlierMessages || range.upperBound < messages.count {
                HStack {
                    if range.lowerBound > 0 || hasStoredEarlierMessages {
                        Button(L10n.chatEarlierMessages, systemImage: "chevron.up") { showEarlier() }
                            .disabled(range.lowerBound == 0 && (!canLoadEarlierMessages || isLoadingEarlierMessages || earlierMessagesTask != nil))
                    }
                    if isLoadingEarlierMessages { ProgressView().controlSize(.small) }
                    Spacer()
                    if range.upperBound < messages.count {
                        Button(L10n.chatLaterMessages, systemImage: "chevron.down") {
                            window.later(messageCount: messages.count)
                            pageRevision += 1
                        }
                    }
                }
                .padding(.horizontal, ChatDesign.contentHorizontalPadding)
                .padding(.vertical, 6)
            }
            ChatWebSurface(
                contentID: PageID(conversation: conversationID, revision: pageRevision),
                rows: rows(from: visibleMessages, showsThinking: range.upperBound == messages.count),
                images: Dictionary(visibleMessages.flatMap(\.images).map { ($0.id, $0) }) { first, _ in first },
                baseSize: DahliaTypography.baseSizeOptions.contains(interfaceTextSize)
                    ? CGFloat(interfaceTextSize) : DahliaTypography.defaultBaseSize,
                maxWidth: contentMaxWidth,
                onAction: perform,
                popover: popover
            )
        }
        .onChange(of: conversationID) {
            earlierMessagesTask?.cancel()
            earlierMessagesTask = nil
            window.latest()
            pageRevision = 0
            relatedThreads = []
            relatedThreadsError = nil
            relatedThreadAnchors = [:]
            decisionError = nil
        }
        .task(id: relatedThreadsRevision) {
            guard let parentThreadID else {
                relatedThreads = []
                relatedThreadsError = nil
                return
            }
            do {
                let loaded = try await coordinator.relatedThreads(parentID: parentThreadID)
                try Task.checkCancellation()
                relatedThreads = loaded
                relatedThreadsError = nil
            } catch is CancellationError {
                // Discard stale reads when changing conversations.
            } catch { relatedThreadsError = error.localizedDescription }
        }
        .onDisappear {
            earlierMessagesTask?.cancel()
            earlierMessagesTask = nil
        }
        .onChange(of: anchorInput, initial: true) {
            relatedThreadAnchors = ChatConversationItem.relatedThreadAnchors(
                threads: relatedThreads, messages: messages, currentRunID: currentRunID
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var anchorInput: ChatConversationAnchorInput {
        ChatConversationAnchorInput(
            messageCount: messages.count,
            firstMessageID: messages.first?.id,
            lastMessageID: messages.last?.id,
            lastHasResponse: messages.last?.hasResponseContent ?? false,
            relatedThreads: relatedThreads,
            currentRunID: currentRunID
        )
    }

    private struct PageID: Hashable {
        let conversation: ChatSessionID
        let revision: Int
    }

    private func showEarlier() {
        if window.range(messageCount: messages.count).lowerBound > 0 {
            window.earlier(messageCount: messages.count)
            pageRevision += 1
            return
        }
        guard hasStoredEarlierMessages, canLoadEarlierMessages, !isLoadingEarlierMessages, earlierMessagesTask == nil else { return }
        earlierMessagesTask = Task {
            await onLoadEarlierMessages()
            guard !Task.isCancelled else { return }
            window.earliest()
            pageRevision += 1
            earlierMessagesTask = nil
        }
    }

    private func rows(from messages: [ChatMessage], showsThinking: Bool) -> [ChatWebRow] {
        let items = ChatConversationItem.build(
            from: messages,
            showsStandaloneThinking: showsStandaloneThinking && showsThinking,
            showsRunHeaders: agent != nil,
            relatedThreadsByMessageID: relatedThreadAnchors
        )
        let builder = ChatWebRowBuilder(
            meetingNamesByID: meetingNamesByID,
            agent: agent,
            runtimeStates: coordinator.runtimeStates,
            deciding: deciding
        )
        var rows = builder.rows(for: items)
        if let error = relatedThreadsError ?? decisionError {
            rows.append(.notice(.init(id: "related-error", text: error, level: ChatNoticeLevel.error.rawValue)))
        }
        return rows
    }

    private func perform(_ action: ChatWebSurface.Action) {
        switch action {
        case let .openThread(id):
            let thread = relatedThreads.first { $0.id == id }
                ?? messages.lazy.flatMap(\.threadResults).first { $0.thread.id == id }?.thread
            if let thread { onOpenThread(thread) }
        case let .stopThread(id):
            Task { await coordinator.stopThread(id) }
        case let .decide(threadID, requestID, index):
            guard let state = coordinator.runtimeStates.first(where: { $0.threadID == threadID }),
                  let decision = state.approvals.first(where: { $0.id == requestID })?.decision(forActionIndex: index),
                  !deciding.contains(requestID) else { return }
            deciding.insert(requestID)
            Task {
                defer { deciding.remove(requestID) }
                do {
                    try await coordinator.decideRelatedApproval(state, id: requestID, decision: decision)
                    decisionError = nil
                } catch { decisionError = error.localizedDescription }
            }
        }
    }

    private func popover(_ request: ChatWebSurface.Popover) -> AnyView? {
        switch request {
        case let .meeting(id):
            guard let meetingHoverCard else { return nil }
            return AnyView(ChatMeetingPopover(id: id, load: meetingHoverCard))
        case let .reference(id):
            return AnyView(ChatMeetingReferenceDetailView(
                name: meetingNamesByID[id] ?? L10n.meetingUnavailable,
                reference: meetingReferencesByID[id]
            ))
        }
    }
}

/// What places related threads beside the replies to their requests.
private struct ChatConversationAnchorInput: Equatable {
    let messageCount: Int
    let firstMessageID: String?
    let lastMessageID: String?
    let lastHasResponse: Bool
    let relatedThreads: [ChatThreadSummary]
    let currentRunID: UUID?
}

/// The meeting a context divider names, as the sidebar's hover card shows it.
private struct ChatMeetingPopover: View {
    let id: UUID
    let load: (UUID) async -> MeetingSidebarHoverCard?
    @State private var card: MeetingSidebarHoverCard?
    @State private var isLoaded = false

    var body: some View {
        Group {
            if let card {
                card
            } else if isLoaded {
                Text(L10n.meetingUnavailable).padding(16)
            } else {
                ProgressView().accessibilityLabel(L10n.loadingMeetings).padding(16)
            }
        }
        .task(id: id) {
            card = await load(id)
            isLoaded = true
        }
    }
}
