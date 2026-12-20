#if canImport(Testing)
    import DahliaAI
    import DahliaFoundation
    import Foundation
    import Testing

    struct PiModelsChangedTests {
        @Test func modelChangesBelongToTheRuntimeThatChanged() async {
            let first = runtime()
            let second = runtime()
            var updates = first.modelChanges.updates().makeAsyncIterator()
            #expect(await updates.next() == 0)
            await first.subscriptionModelChoicesDidChange()
            #expect(await updates.next() == 1)
            #expect(second.modelChanges.current == 0)
        }

        private func runtime() -> PiRuntimeService {
            PiRuntimeService(
                adapters: PiRuntimeAdapters(
                    launcher: { _, _ in throw CancellationError() }, tracing: TestTracing(), prepareTracing: { _ in nil },
                    allowsBackgroundActivity: { _ in true }, resourceURL: { _ in throw CancellationError() },
                    presetSkillURLs: { [] }, removeSecrets: {}
                ), directory: ProviderAccountDirectory(), tokenResolver: { _, _ in "unused" }
            )
        }

        private struct TestTracing: PiRuntimeTracing {
            func revoke(_: String) async {}
            func isCurrentChatLaunch(secret _: String?) async -> Bool { true }
            func isCurrentTraceGeneration(_: UUID) async -> Bool { true }
        }
    }
#endif
