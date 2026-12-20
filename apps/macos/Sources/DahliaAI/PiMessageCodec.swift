import DahliaFoundation
import Foundation

package enum PiMessageCodec {
    package static func thinkingLevel(_ effort: String) -> String {
        effort == "none" ? "off" : effort.nilIfBlank ?? ReasoningEffortOption.defaultValue
    }

    /// Pi takes one text message with images attached in order, so image metadata is numbered in the text.
    package static func prompt(_ inputs: [AgentInput]) -> [String: JSONValue] { AgentInputCodec.prompt(inputs) }
    package static func piImage(dataURI: String) -> JSONValue? { AgentInputCodec.piImage(dataURI: dataURI) }

    /// Waits for `agent_settled` and returns the last assistant message's text.
    package static func finalAssistantText(_ events: AsyncThrowingStream<JSONValue, any Error>) async throws -> String {
        var message: [String: JSONValue]?
        for try await event in events {
            guard let object = event.objectValue else { continue }
            switch object["type"]?.stringValue {
            case "message_end":
                if let candidate = object["message"]?.objectValue, candidate["role"]?.stringValue == "assistant" {
                    message = candidate
                }
            case "agent_settled":
                return try assistantText(message)
            default:
                continue
            }
        }
        throw PiRuntimeError.processExited(nil)
    }

    package static func assistantText(_ message: [String: JSONValue]?, allowEmpty: Bool = false) throws -> String {
        guard let message else { throw PiRuntimeError.emptyResponse }
        switch message["stopReason"]?.stringValue {
        case "stop", "toolUse":
            break
        case "aborted":
            throw CancellationError()
        case "error":
            let detail = message["errorMessage"]?.stringValue
            if isAuthenticationFailure(detail) { throw signInError(provider: message["provider"]?.stringValue) }
            throw PiRuntimeError.turnFailed(detail)
        default:
            throw PiRuntimeError.turnFailed(message["stopReason"]?.stringValue)
        }
        let text = (message["content"]?.arrayValue ?? []).compactMap { block -> String? in
            guard block.objectValue?["type"]?.stringValue == "text" else { return nil }
            return block.objectValue?["text"]?.stringValue
        }.joined()
        guard allowEmpty || text.nilIfBlank != nil else { throw PiRuntimeError.emptyResponse }
        return text
    }

    /// Names the provider that answered as signed out, when Pi says which.
    package static func signInError(provider: String?) -> PiRuntimeError {
        provider?.nilIfBlank.map(PiRuntimeError.providerSignInRequired) ?? .notLoggedIn
    }

    /// Authentication failures exclude Gateway budget/permission errors even if their IDs happen to contain 401.
    package static func isAuthenticationFailure(_ detail: String?) -> Bool {
        guard let detail = detail?.lowercased() else { return false }
        if detail.contains("budget_exceeded") || detail.contains("permission_denied") { return false }
        return detail.contains("databricks token request failed (http 400)")
            || detail.range(of: #"(^|[^0-9])401([^0-9]|$)"#, options: .regularExpression) != nil
            || detail.contains("unauthorized") || detail.contains("no api key") || detail.contains("not logged in")
    }

    /// Accepts a bare JSON object or one wrapped in a Markdown code fence.
    package static func jsonObjectText(_ text: String) throws -> String {
        var candidate = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if candidate.hasPrefix("```"), candidate.hasSuffix("```"), let firstNewline = candidate.firstIndex(of: "\n") {
            candidate = String(candidate[candidate.index(after: firstNewline) ..< candidate.index(candidate.endIndex, offsetBy: -3)])
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard (try? JSONDecoder().decode(JSONValue.self, from: Data(candidate.utf8)))?.objectValue != nil else {
            throw PiRuntimeError.invalidProtocolResponse
        }
        return candidate
    }

}
