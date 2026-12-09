import DahliaFoundation
import Foundation

@MainActor
package protocol ChatContextProviding: AnyObject {
    func currentContext(workspaceID: UUID) async throws -> ChatContext?
}
