import DahliaFoundation
import Foundation

package extension AgentSkillService {
    init(database: AppDataStore, presetSkillNames: Set<String>, validateContent: @escaping @Sendable (String) throws -> Void) {
        self.init(database: database.writer, presetSkillNames: presetSkillNames, validateContent: validateContent)
    }
}
