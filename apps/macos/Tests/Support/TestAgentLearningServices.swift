#if canImport(Testing)
    import DahliaAI
    import DahliaDomain
    import DahliaFoundation
    import Foundation

    extension AgentSkillService {
        init(dbQueue: any WriteDatabase) {
            self.init(
                database: dbQueue,
                presetSkillNames: Set(PiBundle.presetSkillNames),
                validateContent: HermesLearning(resources: .testApplication).validate
            )
        }
    }

    extension SkillProvenance {
        static func of(name: String, file: URL?, root: URL) -> Self {
            of(name: name, file: file, root: root, presetSkillNames: Set(PiBundle.presetSkillNames))
        }
    }

    extension ChatThreadStore {
        var skills: AgentSkillService { skills(
            presetSkillNames: Set(PiBundle.presetSkillNames),
            validateContent: HermesLearning(resources: .testApplication).validate
        ) }
    }

#endif
