import DahliaFoundation
import Foundation

package struct ChatCompaction: Equatable, Sendable {
    package let tokensBefore: Int
    /// Pi's estimate of the rebuilt context, not a provider count.
    package let tokensAfter: Int

    package init(tokensBefore: Int, tokensAfter: Int) {
        self.tokensBefore = tokensBefore
        self.tokensAfter = tokensAfter
    }
}

package struct ChatMessage: Identifiable, Equatable, Sendable {
    package enum Role: Equatable, Sendable {
        case user
        case assistant
        case notice(ChatNoticeLevel)
        /// Pi summarized the context; nil while the summary is being written.
        case compaction(ChatCompaction?)
    }

    package let id: String
    package let role: Role
    package var text: String
    package var reasoning: String
    package var isStreaming: Bool
    package var context: ChatContext?
    package var images: [ChatImageAttachment]
    package var isSteer: Bool
    package var threadResults: [ChatThreadResult]
    package var toolActivities: [ChatToolActivity]
    package var runID: UUID?
    package var timestamp: Date?
    package var endsWithToolActivity = false
    /// The user message `/clear` sent: Pi saw nothing before it.
    package var startsFreshSession = false

    package init(
        id: String = UUID.v7().uuidString,
        role: Role,
        text: String,
        reasoning: String = "",
        isStreaming: Bool = false,
        context: ChatContext? = nil,
        images: [ChatImageAttachment] = [],
        isSteer: Bool = false,
        threadResults: [ChatThreadResult] = [],
        toolActivities: [ChatToolActivity] = [],
        runID: UUID? = nil,
        timestamp: Date? = nil
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.reasoning = reasoning
        self.isStreaming = isStreaming
        self.context = context
        self.images = images
        self.isSteer = isSteer
        self.threadResults = threadResults
        self.toolActivities = toolActivities
        endsWithToolActivity = !toolActivities.isEmpty
        self.runID = runID
        self.timestamp = timestamp
    }

    package var hasResponseContent: Bool {
        !text.isEmpty || !reasoning.isEmpty || !toolActivities.isEmpty
    }

    /// A page boundary can split a call and its result. Keep one row at the call's original position.
    package static func prependingHistory(_ earlier: [Self], to current: [Self]) -> [Self] {
        mergingEarlierHistory(earlier, into: current).messages
    }

    package struct HistoryMerge {
        package let messages: [ChatMessage]
        package let earlierCount: Int
        package let replacements: [String: String]

        package init(messages: [ChatMessage], earlierCount: Int, replacements: [String: String]) {
            self.messages = messages
            self.earlierCount = earlierCount
            self.replacements = replacements
        }
    }

    package static func mergingEarlierHistory(_ earlier: [Self], into current: [Self]) -> HistoryMerge {
        var earlier = earlier
        var replacements: [String: String] = [:]
        var positions: [UUID?: [String: (Int, Int)]] = [:]
        for message in earlier.indices {
            for tool in earlier[message].toolActivities.indices {
                if let id = earlier[message].toolActivities[tool].callID {
                    positions[earlier[message].runID, default: [:]][id] = (message, tool)
                }
            }
        }
        let current = current.compactMap { message -> Self? in
            var message = message
            let hadTools = !message.toolActivities.isEmpty
            var replacementID: String?
            let runID = message.runID
            message.toolActivities.removeAll { activity in
                guard let id = activity.callID, let (row, tool) = positions[runID]?[id] else { return false }
                if replacementID == nil { replacementID = earlier[row].id }
                earlier[row].toolActivities[tool] = activity.merging(earlier[row].toolActivities[tool])
                earlier[row].endsWithToolActivity = true
                return true
            }
            if hadTools, message.toolActivities.isEmpty, message.text.isEmpty, message.reasoning.isEmpty {
                replacements[message.id] = replacementID
                return nil
            }
            return message
        }
        return HistoryMerge(messages: earlier + current, earlierCount: earlier.count, replacements: replacements)
    }

    package mutating func recordToolActivity(_ activity: ChatToolActivity) {
        endsWithToolActivity = true
        if let index = toolActivities.lastIndex(where: {
            if let id = activity.callID { return $0.callID == id }
            return $0.name == activity.name && $0.status == .running
        }) {
            toolActivities[index] = activity.merging(toolActivities[index])
        } else {
            toolActivities.append(activity)
            // Older operations remain available through stored history pages.
            if toolActivities.count > 100 { toolActivities.removeFirst(toolActivities.count - 100) }
        }
    }
}
