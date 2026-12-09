import DahliaFoundation
import Foundation

package extension AgentMemoryService {
    init(database: AppDataStore, validateContent: @escaping @Sendable (String) throws -> Void) {
        self.init(database: database.writer, validateContent: validateContent)
    }
}
