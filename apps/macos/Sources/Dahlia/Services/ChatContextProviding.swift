import Foundation

@MainActor
protocol ChatContextProviding: AnyObject {
    func currentContext(workspaceID: UUID) async throws -> ChatContext?
}
