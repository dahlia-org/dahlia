import DahliaFoundation
import Foundation
import Synchronization
@testable import Dahlia
@testable import DahliaDomain
@testable import DahliaProviderAccounts
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    @MainActor
    struct OTelSettingsModelTests {
        @Test
        func stopJoinsTheRefreshAndRejectsItsLateResultWithoutChangingPreferences() async throws {
            let suite = "OTelSettings-\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let account = ProviderAccount.databricks(connectionID: UUID.v7())
            OTelDestinationSetting.save(account, defaults: defaults)
            let gate = LocationGate()
            let collector = OTelCollector(prepare: { _ in nil })
            let model = OTelSettingsModel(defaults: defaults, collector: collector, loadOptions: {
                _ = await gate.load()
                return [.init(account: account, name: "Late provider")]
            })
            model.requestRefresh()
            await gate.waitUntilLoading()
            var stopping = false
            var stopped = false
            let shutdown = Task {
                stopping = true
                await model.stop()
                stopped = true
            }
            #expect(await pollUntil { stopping })
            #expect(!stopped)
            gate.resume()
            await shutdown.value
            #expect(stopped)
            #expect(model.options.isEmpty)
            #expect(model.selection == nil)
            #expect(await collector.status.account == nil)
            #expect(OTelDestinationSetting.current(defaults: defaults, accounts: [account]) == account)
        }

        @Test
        func contentSwitchesStartOffAndAreSavedOnThisMac() throws {
            let suite = "OTelSettings-\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let model = OTelSettingsModel(defaults: defaults, collector: OTelCollector(prepare: { _ in nil }), loadOptions: { [] })
            #expect(model.content.isEmpty)
            model.setContent(.userPrompts, isOn: true)
            model.setContent(.toolDetails, isOn: true)
            model.setContent(.toolDetails, isOn: false)
            #expect(model.content == [.userPrompts])
            #expect(OTelContent.current(defaults: defaults) == [.userPrompts])
        }

        @Test
        func callerCancellationDoesNotCancelDestinationPreparation() async throws {
            let suite = "OTelSettings-\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let account = ProviderAccount.databricks(connectionID: UUID())
            let gate = LocationGate()
            let collector = OTelCollector(prepare: { _ in
                _ = await gate.load()
                try Task.checkCancellation()
                return OTLPDestination(account: account, endpoints: [:], accessToken: { _ in "test" }, resource: [:], summary: nil)
            }, exportInterval: .seconds(3600))
            let model = OTelSettingsModel(defaults: defaults, collector: collector, loadOptions: {
                [.init(account: account, name: "Databricks")]
            })
            let view = Task {
                await model.select(account)
                try? await Task.sleep(for: .seconds(3600))
            }
            await gate.waitUntilLoading()
            view.cancel()
            gate.resume()
            await view.value
            await collector.waitForPreparation()
            let status = await collector.status
            #expect(!status.isPreparing)
            #expect(status.error == nil)
            #expect(await collector.piLaunch(mode: "chat", profile: "interactive", managedPi: false) != nil)
            await collector.apply(nil)
        }

        @Test
        func sameConfigurationRefreshPreservesThePreparation() async throws {
            let suite = "OTelSettings-\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let account = ProviderAccount.databricks(connectionID: UUID())
            let preparation = PreparationGate()
            let collector = OTelCollector(prepare: { _ in try await preparation.prepare() })
            let model = OTelSettingsModel(defaults: defaults, collector: collector, loadOptions: {
                [.init(account: account, name: "Databricks")]
            }, loadLocation: { _ in nil })
            OTelDestinationSetting.save(account, defaults: defaults)
            let first = model.requestRefresh()
            await preparation.waitUntilPreparing()
            let replacement = model.requestRefresh()
            await first.value
            await replacement.value
            #expect(await preparation.attempts == 1)
            #expect(await collector.status.isPreparing)
            await collector.apply(nil)
            #expect(await collector.status.account == nil)
        }

        @Test
        func staleLocationCannotRestoreTracingAfterDisable() async throws {
            let suite = "OTelSettings-\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let account = ProviderAccount.databricks(connectionID: UUID())
            let prepared = Mutex<[ProviderAccount]>([])
            let collector = OTelCollector(prepare: { account in
                prepared.withLock { $0.append(account) }
                return nil
            })
            let gate = LocationGate()
            let model = OTelSettingsModel(defaults: defaults, collector: collector, loadOptions: {
                [.init(account: account, name: "Databricks")]
            }, loadLocation: { _ in await gate.load() })
            OTelDestinationSetting.save(account, defaults: defaults)
            let old = Task { await model.requestRefresh().value }
            await gate.waitUntilLoading()
            await model.select(nil)
            gate.resume()
            await old.value
            #expect(model.selection == nil)
            #expect(await collector.status.account == nil)
            #expect(prepared.withLock { $0 }.isEmpty)
        }

        @Test
        func reauthenticationPreparesTheSameAccountAgain() async throws {
            let suite = "OTelSettings-\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let account = ProviderAccount.databricks(connectionID: UUID())
            let prepared = Mutex<[ProviderAccount]>([])
            let collector = OTelCollector(prepare: { account in
                prepared.withLock { $0.append(account) }
                return nil
            })
            let model = OTelSettingsModel(defaults: defaults, collector: collector, loadOptions: {
                [.init(account: account, name: "Databricks")]
            })
            await model.select(account)
            await collector.waitForPreparation()
            await model.requestRefresh().value
            #expect(prepared.withLock { $0 } == [account])
            await model.requestRefresh(reprepare: true).value
            await collector.waitForPreparation()
            #expect(prepared.withLock { $0 } == [account, account])
        }

        @Test
        func everyDisplayedAccountCanBeSelected() async throws {
            let suite = "OTelSettings-\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let first = ProviderAccount.databricks(connectionID: UUID())
            let second = ProviderAccount.databricks(connectionID: UUID())
            let collector = OTelCollector(prepare: { _ in nil })
            let model = OTelSettingsModel(defaults: defaults, collector: collector, loadOptions: {
                [.init(account: first, name: "First"), .init(account: second, name: "Second")]
            })
            await model.select(second)
            #expect(model.selection == second)
            #expect(await collector.status.account == second)
        }
    }

    private actor PreparationGate {
        private(set) var attempts = 0
        private var waiting: CheckedContinuation<Void, Never>?

        func prepare() async throws -> OTLPDestination? {
            attempts += 1
            guard attempts == 1 else { return nil }
            waiting?.resume()
            waiting = nil
            // This preparation only ends by cancellation, not by waiting out the duration.
            try await Task.sleep(for: .seconds(3600))
            return nil
        }

        func waitUntilPreparing() async {
            if attempts > 0 { return }
            await withCheckedContinuation { waiting = $0 }
        }
    }

    @MainActor
    private final class LocationGate {
        private var result: CheckedContinuation<DatabricksCatalogSchema?, Never>?
        private var loading: CheckedContinuation<Void, Never>?

        func load() async -> DatabricksCatalogSchema? {
            await withCheckedContinuation { continuation in
                result = continuation
                loading?.resume()
                loading = nil
            }
        }

        func waitUntilLoading() async {
            if result != nil { return }
            await withCheckedContinuation { loading = $0 }
        }

        func resume() {
            result?.resume(returning: nil)
            result = nil
        }
    }
#endif
