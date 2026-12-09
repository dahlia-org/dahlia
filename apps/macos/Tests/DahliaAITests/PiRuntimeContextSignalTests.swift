#if canImport(Testing)
    import DahliaFoundation
    import Testing
    @testable import DahliaAI

    struct PiRuntimeContextSignalTests {
        @Test func activationMayCompleteBeforeTheWaiterSubscribes() async throws {
            try await withThrowingTaskGroup(of: Void.self) { group in
                for _ in 0 ..< 100 {
                    let store = PiRuntimeContextStore()
                    store.beginActivation()
                    group.addTask { try await store.waitUntilActive() }
                    store.apply()
                }
                try await group.waitForAll()
            }
        }

        @Test func cancellingOneContextDoesNotActivateAnother() async throws {
            let first = PiRuntimeContextStore()
            let second = PiRuntimeContextStore()
            first.beginActivation()
            second.beginActivation()
            let waiter = Task { try await second.waitUntilActive() }
            first.apply()
            try await first.waitUntilActive()
            #expect(!second.isConfigured)
            waiter.cancel()
            do {
                try await waiter.value
                Issue.record("A cancelled activation waiter must throw")
            } catch is CancellationError {} catch {
                Issue.record("Unexpected activation failure: \(error)")
            }
        }
    }
#endif
