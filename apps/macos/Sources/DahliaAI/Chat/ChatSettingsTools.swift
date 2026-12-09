import DahliaFoundation

@MainActor
package protocol ChatSettingsTools: AnyObject, Sendable {
    func search(_ payload: JSONValue, approvalMethod: ChatApprovalMethod?) async -> JSONValue
    func prepare(_ payload: JSONValue, threadID: String) async -> JSONValue
    func commit(_ payload: JSONValue, threadID: String) async -> JSONValue
    func open(_ payload: JSONValue) async -> JSONValue
    func discard(threadID: String)
}
