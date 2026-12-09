import DahliaAI
import DahliaDomain
import DahliaFoundation
import SwiftUI

/// Context immediately before a page. Cache by boundary identity, so token updates never scan off-page history.
package struct ChatConversationPageContext {
    package struct Key: Equatable {
        package let firstMessageID: String?
        package let precedingMessageID: String?

    }

    package let key: Key
    package let context: ChatContext?
    package let hasPreviousUser: Bool

    package static func resolve(in messages: [ChatMessage], before index: Int, cached: Self?) -> Self {
        let key = Key(firstMessageID: messages.first?.id, precedingMessageID: index > 0 ? messages[index - 1].id : nil)
        if let cached, cached.key == key { return cached }
        let previous = messages[..<index].last { $0.role == .user }
        return Self(key: key, context: previous?.context, hasPreviousUser: previous != nil)
    }

}

/// The conversation of a chat, drawn by `ChatWebSurface`. This view gathers what the rows need (related threads and
/// their approvals) and carries out what the page asks for.
package struct ChatConversationView: View {
    @Environment(\.resourceLocator) private var resources
    package let conversationID: ChatSessionID
    @Bindable var session: ChatSessionController
    package let showsStandaloneThinking: Bool
    package let meetingNamesByID: [UUID: String]
    package let meetingReferencesByID: [UUID: ChatMeetingReference]
    package let contentMaxWidth: CGFloat?
    package let hasStoredEarlierMessages: Bool
    package let isLoadingEarlierMessages: Bool
    package let canLoadEarlierMessages: Bool
    package let onLoadEarlierMessages: () async -> Void
    package let parentThreadID: String?
    package let currentRunID: UUID?
    /// The agent whose thread this is; its runs get a header with its avatar.
    package var agent: AgentRecord?
    @Bindable var coordinator: ChatCoordinator
    package let onOpenThread: (ChatThreadSummary) -> Void
    package var meetingHoverCard: ((UUID) async -> MeetingSidebarHoverCard?)?

    @Preference(UIPreferenceKeys.interfaceTextSize) private var interfaceTextSize = Int(DahliaTypography.defaultBaseSize)
    @State private var cachedPageContext: ChatConversationPageContext?
    @State private var earlierMessagesTask: Task<Void, Never>?
    @State private var relatedThreads: [ChatThreadSummary] = []
    @State private var relatedThreadsError: String?
    @State private var relatedThreadAnchors: [String: [ChatThreadSummary]] = [:]
    @State private var deciding: Set<String> = []
    @State private var decisionError: String?

    private var messages: [ChatMessage] { session.timeline.conversationMessages }
    private var window: ChatConversationWindow {
        get { session.timeline.conversationWindow }
        nonmutating set { session.timeline.conversationWindow = newValue }
    }

    private var relatedThreadsRevision: String {
        (parentThreadID ?? "") + coordinator.runtimeStates.map {
            "\($0.threadID):\($0.turnID):\($0.status):\($0.approvals.map(\.id).joined())"
        }.sorted().joined(separator: ",")
    }

    package var body: some View {
        let range = window.range
        let visibleMessages = Array(messages[range])
        let pageContext = ChatConversationPageContext.resolve(in: messages, before: range.lowerBound, cached: cachedPageContext)
        VStack(spacing: 0) {
            if range.lowerBound > 0 || hasStoredEarlierMessages || range.upperBound < messages.count || !window.isFollowingLatest {
                HStack {
                    if range.lowerBound > 0 || hasStoredEarlierMessages {
                        Button(L10n.chatEarlierMessages, systemImage: "chevron.up") { showEarlier() }
                            .disabled(range.lowerBound == 0 && (!canLoadEarlierMessages || isLoadingEarlierMessages || earlierMessagesTask != nil))
                    }
                    if isLoadingEarlierMessages { ProgressView().controlSize(.small) }
                    Spacer()
                    if range.upperBound < messages.count {
                        Button(L10n.chatLaterMessages, systemImage: "chevron.down") {
                            window.later(in: messages)
                        }
                    }
                    if !window.isFollowingLatest {
                        Button(L10n.chatLatestMessages, systemImage: "arrow.down.to.line") { window.latest(in: messages) }
                            .labelStyle(.iconOnly)
                            .help(L10n.chatLatestMessages)
                    }
                }
                .padding(.horizontal, ChatDesign.contentHorizontalPadding)
                .padding(.vertical, 6)
            }
            ChatWebSurface(
                resourceLocator: resources,
                contentID: PageID(conversation: conversationID, revision: window.revision),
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
        package let conversation: ChatSessionID
        package let revision: Int

    }

    private func showEarlier() {
        if window.range.lowerBound > 0 {
            window.earlier(in: messages)
            return
        }
        guard hasStoredEarlierMessages, canLoadEarlierMessages, !isLoadingEarlierMessages, earlierMessagesTask == nil else { return }
        earlierMessagesTask = Task {
            await onLoadEarlierMessages()
            guard !Task.isCancelled else { return }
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
    package let messageCount: Int
    package let firstMessageID: String?
    package let lastMessageID: String?
    package let lastHasResponse: Bool
    package let relatedThreads: [ChatThreadSummary]
    package let currentRunID: UUID?

}

/// The meeting a context divider names, as the sidebar's hover card shows it.
private struct ChatMeetingPopover: View {
    package let id: UUID
    package let load: (UUID) async -> MeetingSidebarHoverCard?
    @State private var card: MeetingSidebarHoverCard?
    @State private var isLoaded = false

    package var body: some View {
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
