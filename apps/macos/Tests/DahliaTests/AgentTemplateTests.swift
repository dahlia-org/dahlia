#if canImport(Testing)
    import Testing
    @testable import Dahlia

    struct AgentTemplateTests {
        /// A template fills the New agent sheet, so it must save as is, and its agent must get all of its SOUL.md.
        @Test(arguments: AgentTemplate.all)
        func templateSavesAndItsSoulReachesTheAgentWhole(template: AgentTemplate) {
            #expect(AgentAvatar.isValid(avatar: template.avatar, color: template.color))
            #expect((1 ... 80).contains(template.name.count))
            #expect(template.soul.count <= AgentHome.guidanceLimit)
            #expect(AgentTemplate.all.count { $0.id == template.id } == 1)
        }
    }
#endif
