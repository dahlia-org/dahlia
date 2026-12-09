import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

@MainActor
@Observable
package final class ChatTimelineState {
    package var messages: [ChatMessage] = [] {
        didSet { conversationWindow.update(in: conversationMessages) }
    }

    package var preparingUserMessage: ChatMessage? {
        didSet { conversationWindow.update(in: conversationMessages) }
    }

    package var conversationWindow = ChatConversationWindow()

    package var conversationMessages: [ChatMessage] {
        guard let preparingUserMessage else { return messages }
        return messages + [preparingUserMessage]
    }

    package var earlierMessagesCursor: String?

    package var lastLoadedItemSeq: Int64?

    package var isLoadingEarlierMessages = false

    package var earlierMessagesError: String?

    @ObservationIgnored var historySynchronizationGeneration = 0

    package init() {}

    package func completeTurnResponse(responseID: String, accumulator: ChatTurnAccumulator) {
        guard let index = messages.firstIndex(where: { $0.id == responseID }) else { return }
        messages[index].isStreaming = false
        // Saved responses are stamped when they end; the collapsed steps measure up to this.
        messages[index].timestamp = .now
        if !messages[index].hasResponseContent {
            messages.remove(at: index)
        } else if !messages[index].endsWithToolActivity, accumulator.responseParts.count > 1 {
            let steps = ChatMessage(
                id: responseID + "-steps", role: .assistant,
                text: accumulator.responseParts.dropLast().joined(separator: "\n\n"),
                runID: messages[index].runID
            )
            messages[index].text = accumulator.responseParts.last ?? ""
            messages.insert(steps, at: index)
        }
    }

    package func updateTurnResponse(id: String, from accumulator: ChatTurnAccumulator) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        ApplicationDiagnostics.measure(.chat) { applyTurnResponse(at: index, from: accumulator) }
    }

    package func applyTurnResponse(at index: Int, from accumulator: ChatTurnAccumulator) {
        let responseText = accumulator.responseText
        let reasoningText = accumulator.reasoningText
        if messages[index].text != responseText {
            messages[index].text = responseText
        }
        if messages[index].reasoning != reasoningText {
            messages[index].reasoning = reasoningText
        }
    }
}
