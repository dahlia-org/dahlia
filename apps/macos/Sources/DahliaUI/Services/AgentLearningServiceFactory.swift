import DahliaDomain
import Foundation

package extension AgentMemoryService {
    init(dbQueue: AppDataStore) {
        self.init(database: dbQueue, validateContent: HermesLearning.validate)
    }
}

package extension AgentSkillService {
    init(dbQueue: AppDataStore) {
        self.init(database: dbQueue, presetSkillNames: Set(PiBundle.presetSkillNames), validateContent: HermesLearning.validate)
    }
}

package extension SkillProvenance {
    static func of(name: String, file: URL?, root: URL) -> Self {
        of(name: name, file: file, root: root, presetSkillNames: Set(PiBundle.presetSkillNames))
    }
}

package extension ChatThreadStore {
    var memory: AgentMemoryService { memory(validateContent: HermesLearning.validate) }
    var skills: AgentSkillService { skills(presetSkillNames: Set(PiBundle.presetSkillNames), validateContent: HermesLearning.validate) }
}
