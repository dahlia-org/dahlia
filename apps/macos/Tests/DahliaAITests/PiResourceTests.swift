#if canImport(Testing)
    import DahliaAI
    import DahliaFoundation
    import Testing

    struct PiResourceTests {
        @Test func missingThreatPatternsRejectLearningContent() {
            let learning = HermesLearning(resources: .unavailable)
            #expect(learning.prompts.isEmpty)
            #expect(throws: (any Error).self) {
                try learning.validate("Remember this preference.")
            }
        }

        @Test func missingExtensionCannotLaunchWithoutItsSandboxResources() {
            #expect(throws: PiRuntimeError.helperNotBundled) {
                try PiBundle.resourceURL("pi.sb", resources: .unavailable)
            }
        }
    }
#endif
