import DahliaFoundation
import Foundation
@testable import Dahlia
@testable import DahliaDomain
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    @MainActor
    struct AppBootstrapTests {
        private enum Failure: Error { case preparation, construction }

        @Test
        func terminationDuringPreparationDoesNotConstructAFeatureGraph() async throws {
            let suite = "AppBootstrapTermination.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let prepared = try PreparedAppDatabase(
                database: AppDatabaseManager(path: ":memory:"), restoreOutcome: .none, providerConnections: []
            )
            let entered = AsyncStream<Void>.makeStream()
            let release = AsyncStream<Void>.makeStream()
            var constructions = 0
            let bootstrap = AppBootstrap(
                preferences: PreferencesStore(defaults: defaults), ownsMutation: { true },
                prepare: { _, _ in
                    entered.continuation.yield(())
                    for await _ in release.stream {
                        return prepared
                    }
                    throw Failure.preparation
                },
                construct: { _, _, _ in
                    constructions += 1
                    throw Failure.construction
                }
            )
            let launch = Task { await bootstrap.start(appDelegate: AppDelegate()) }
            var events = entered.stream.makeAsyncIterator()
            _ = await events.next()
            let termination = Task { await bootstrap.startup.prepareForTermination() }
            #expect(await pollUntil { bootstrap.startup.isTerminating })
            release.continuation.yield(())
            release.continuation.finish()
            entered.continuation.finish()
            await launch.value
            await termination.value

            #expect(constructions == 0)
            #expect(bootstrap.presentation == nil)
        }

        @Test(arguments: [false, true])
        func failedPreparationNeverConstructsOrPublishesTheFeatureGraph(ownsMutation: Bool) async throws {
            let suite = "AppBootstrapTests.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            var preparations = 0
            var constructions = 0
            let bootstrap = AppBootstrap(
                preferences: PreferencesStore(defaults: defaults),
                ownsMutation: { ownsMutation },
                prepare: { _, _ in
                    preparations += 1
                    throw Failure.preparation
                },
                construct: { _, _, _ in
                    constructions += 1
                    throw Failure.construction
                }
            )
            let delegate = AppDelegate()

            await bootstrap.start(appDelegate: delegate)
            await bootstrap.start(appDelegate: delegate)

            #expect(preparations == (ownsMutation ? 1 : 0))
            #expect(constructions == 0)
            #expect(bootstrap.presentation == nil)
            #expect(delegate.notificationService == nil)
            #expect(delegate.windowOpener == nil)
            guard case .failed(_, canContinue: false) = bootstrap.startup.state else {
                Issue.record("Failed preparation must keep the error screen visible")
                return
            }
        }
    }
#endif
