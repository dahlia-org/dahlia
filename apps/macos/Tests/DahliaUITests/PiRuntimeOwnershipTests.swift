import DahliaFoundation
import DahliaUI
import Foundation
import Synchronization
@testable import DahliaAI
@testable import DahliaDomain
#if canImport(Testing)
    import Testing

    struct PiRuntimeOwnershipTests {
        @Test(arguments: [1, 2], [false, true])
        func stopDuringSettingsReadPreventsBackgroundLaunch(check: Int, shutdown: Bool) async throws {
            let reads = Mutex(0)
            let entered = Mutex(false)
            let (release, continuation) = AsyncStream<Void>.makeStream()
            let pi = TestPiRuntime(allowsBackgroundActivity: { _ in
                let count = reads.withLock { $0 += 1
                    return $0
                }
                guard count == check else { return true }
                entered.withLock { $0 = true }
                var iterator = release.makeAsyncIterator()
                _ = await iterator.next()
                return true
            }) { _ in TestPiTransport() }
            defer { try? FileManager.default.removeItem(at: pi.rootURL) }
            let launch = Task {
                try await pi.service.connect(.init(mode: .chat, cwd: pi.rootURL, profile: .review))
            }
            try #require(await pollUntil { entered.withLock { $0 } })
            if shutdown {
                await pi.service.shutdown()
            } else {
                pi.contextStore.recordingActivity.update(.active)
            }
            continuation.yield(())
            continuation.finish()
            await #expect(throws: CancellationError.self) { try await launch.value }
            #expect(pi.launches.all.isEmpty)
            await pi.service.shutdown()
        }

        @Test
        func backgroundPolicyReadsOnlyItsInjectedSuiteAndSeesLaterEdits() async throws {
            let firstSuite = "PiRuntimeFirst.\(UUID())"
            let secondSuite = "PiRuntimeSecond.\(UUID())"
            let firstDefaults = try #require(UserDefaults(suiteName: firstSuite))
            let secondDefaults = try #require(UserDefaults(suiteName: secondSuite))
            defer {
                firstDefaults.removePersistentDomain(forName: firstSuite)
                secondDefaults.removePersistentDomain(forName: secondSuite)
            }
            firstDefaults.set(false, forKey: AgentLearningSettings.skillReviewKey(AppAccount.key))
            firstDefaults.set(false, forKey: AgentLearningSettings.memoryReviewKey(AppAccount.key))
            let firstReader = PreferencesAccess(defaults: firstDefaults)
            let secondReader = PreferencesAccess(defaults: secondDefaults)
            let first = TestPiRuntime(preferences: firstReader) { _ in TestPiTransport() }
            let second = TestPiRuntime(preferences: secondReader) { _ in TestPiTransport() }
            defer {
                try? FileManager.default.removeItem(at: first.rootURL)
                try? FileManager.default.removeItem(at: second.rootURL)
            }
            #expect(AgentLearningStore.effectiveReviewKind("combined", account: AppAccount.key, preferences: firstReader) == nil)
            #expect(AgentLearningStore.effectiveReviewKind("combined", account: AppAccount.key, preferences: secondReader) == "combined")
            await #expect(throws: CancellationError.self) {
                try await first.service.connect(.init(mode: .chat, cwd: first.rootURL, profile: .review))
            }
            #expect(first.launches.all.isEmpty)
            let allowed = try await second.service.connect(.init(mode: .chat, cwd: second.rootURL, profile: .review))
            await second.service.close(allowed)
            firstDefaults.set(true, forKey: AgentLearningSettings.skillReviewKey(AppAccount.key))
            #expect(AgentLearningStore.effectiveReviewKind("combined", account: AppAccount.key, preferences: firstReader) == "skill")
            let changed = try await first.service.connect(.init(mode: .chat, cwd: first.rootURL, profile: .review))
            await first.service.close(changed)
            await first.service.shutdown()
            await second.service.shutdown()
        }

        @Test
        func credentialChangesReachOnlyTheChatOwnedByThatRuntime() async throws {
            let first = TestPiRuntime { _ in TestPiTransport() }
            let second = TestPiRuntime { _ in TestPiTransport() }
            defer {
                try? FileManager.default.removeItem(at: first.rootURL)
                try? FileManager.default.removeItem(at: second.rootURL)
            }
            let firstChat = ChatSessionEngine(runtime: first.service)
            let secondChat = ChatSessionEngine(runtime: second.service)
            await first.service.observeProviderChanges { await firstChat.providerAccountsDidChange() }
            await second.service.observeProviderChanges { await secondChat.providerAccountsDidChange() }

            try await first.service.signOut(.openai)
            #expect(await firstChat.providerGeneration == 1)
            #expect(await secondChat.providerGeneration == 0)
            try await second.service.signOut(.openai)
            #expect(await firstChat.providerGeneration == 1)
            #expect(await secondChat.providerGeneration == 1)
            await first.service.shutdown()
            await second.service.shutdown()
        }
    }
#endif
