import SwiftUI

/// Only this reloadable window is built and mounted; the session keeps the complete loaded history.
struct ChatConversationWindow {
    static let pageSize = 40
    private var selection: Range<Int>?
    /// Prepending preserves existing pages, including partial pages from earlier fetches.
    private var prefixPageEnds: [Int] = []

    func range(messageCount: Int) -> Range<Int> {
        if let selection {
            let end = min(selection.upperBound, messageCount)
            return min(selection.lowerBound, end) ..< end
        }
        let origin = prefixPageEnds.last ?? 0
        let start = messageCount > origin ? origin + (messageCount - origin - 1) / Self.pageSize * Self.pageSize : max(
            0,
            messageCount - Self.pageSize
        )
        return start ..< messageCount
    }

    mutating func earlier(messageCount: Int) {
        let end = range(messageCount: messageCount).lowerBound
        guard end > 0 else { return }
        let origin = prefixPageEnds.last ?? 0
        let start = end <= origin ? prefixPageEnds.last(where: { $0 < end }) ?? 0 : max(origin, end - Self.pageSize)
        selection = start ..< end
    }

    mutating func later(messageCount: Int) {
        let start = range(messageCount: messageCount).upperBound
        guard start < messageCount else { return }
        let end = prefixPageEnds.first(where: { $0 > start }) ?? min(start + Self.pageSize, messageCount)
        selection = end == messageCount ? nil : start ..< end
    }

    /// Returns whether the newly inserted page was selected and needs a new scroll identity.
    mutating func completeHistoryRequest(
        previousFirstMessageID: String?, messages: [ChatMessage], selectionUnchanged: Bool
    ) -> Bool {
        guard let previousFirstMessageID,
              let added = messages.firstIndex(where: { $0.id == previousFirstMessageID }), added > 0 else { return false }
        let newEnds = Array(stride(from: Self.pageSize, to: added, by: Self.pageSize)) + [added]
        prefixPageEnds = newEnds + prefixPageEnds.map { $0 + added }
        if let current = selection { selection = (current.lowerBound + added) ..< (current.upperBound + added) }
        guard selectionUnchanged else { return false }
        // At the requesting page's shifted position, its immediate predecessor is the new history.
        earlier(messageCount: messages.count)
        return true
    }

    mutating func earliest() { selection = 0 ..< (prefixPageEnds.first ?? Self.pageSize) }
    mutating func latest() { selection = nil }
}

/// Context immediately before a page. Cache by boundary identity, so token updates never scan off-page history.
struct ChatConversationPageContext {
    struct Key: Equatable {
        let firstMessageID: String?
        let precedingMessageID: String?
    }

    let key: Key
    let context: ChatContext?
    let hasPreviousUser: Bool

    static func resolve(in messages: [ChatMessage], before index: Int, cached: Self?) -> Self {
        let key = Key(firstMessageID: messages.first?.id, precedingMessageID: index > 0 ? messages[index - 1].id : nil)
        if let cached, cached.key == key { return cached }
        let previous = messages[..<index].last { $0.role == .user }
        return Self(key: key, context: previous?.context, hasPreviousUser: previous != nil)
    }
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
    let onLoadEarlierMessages: () async -> [ChatMessage]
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
    @State private var cachedPageContext: ChatConversationPageContext?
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
        let pageContext = ChatConversationPageContext.resolve(in: messages, before: range.lowerBound, cached: cachedPageContext)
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
                rows: rows(from: visibleMessages, pageContext: pageContext, showsThinking: range.upperBound == messages.count),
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
            window = ChatConversationWindow()
            pageRevision = 0
            cachedPageContext = nil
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
        .onChange(of: pageContext.key, initial: true) { cachedPageContext = pageContext }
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
        let requestedRevision = pageRevision
        let firstMessageID = messages.first?.id
        earlierMessagesTask = Task {
            let updatedMessages = await onLoadEarlierMessages()
            guard !Task.isCancelled else { return }
            if window.completeHistoryRequest(
                previousFirstMessageID: firstMessageID, messages: updatedMessages, selectionUnchanged: pageRevision == requestedRevision
            ) {
                pageRevision += 1
            }
            earlierMessagesTask = nil
        }
    }

    private func rows(from messages: [ChatMessage], pageContext: ChatConversationPageContext, showsThinking: Bool) -> [ChatWebRow] {
        let items = ChatConversationItem.build(
            from: messages,
            showsStandaloneThinking: showsStandaloneThinking && showsThinking,
            showsRunHeaders: agent != nil,
            previousUserContext: pageContext.context,
            hasPreviousUserMessage: pageContext.hasPreviousUser,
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
