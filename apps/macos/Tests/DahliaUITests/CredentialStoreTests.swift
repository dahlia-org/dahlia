import DahliaFoundation
import DahliaUI
#if canImport(Testing)
    import Foundation
    import Synchronization
    import Testing
    @testable import DahliaDomain

    struct CredentialStoreTests {
        enum Failure: Error { case locked }

        final class Memory: Sendable {
            struct State {
                var values: [String: String] = [:]
                var reads = 0
                var locked = false
            }

            let state = Mutex(State())
            var storage: CredentialStore.Storage {
                .init(load: { key in
                    try self.state.withLock {
                        $0.reads += 1
                        guard !$0.locked else { throw Failure.locked }
                        return $0.values[key]
                    }
                }, save: { key, value in
                    try self.state.withLock {
                        guard !$0.locked else { throw Failure.locked }
                        $0.values[key] = value
                    }
                }, delete: { key in
                    try self.state.withLock {
                        guard !$0.locked else { throw Failure.locked }
                        $0.values[key] = nil
                    }
                })
            }
        }

        @Test
        func readsUseCacheAndExplicitRefreshObservesExternalChanges() async throws {
            let memory = Memory()
            memory.state.withLock { $0.values["test"] = "synthetic" }
            let store = CredentialStore(storage: memory.storage)
            #expect(try await store.value(for: "test") == "synthetic")
            #expect(try await store.value(for: "test") == "synthetic")
            #expect(memory.state.withLock { $0.reads } == 1)
            try await store.save("replacement", for: "test")
            #expect(try await store.value(for: "test") == "replacement")
            memory.state.withLock { $0.values["test"] = nil }
            #expect(try await store.storedKeys(["test"]).isEmpty)
            try await store.save("again", for: "test")
            try await store.remove("test")
            #expect(try await store.value(for: "test") == nil)
        }

        @Test
        func denialIsNotCachedAsAMissingCredential() async throws {
            let memory = Memory()
            memory.state.withLock { $0.locked = true
                $0.values["test"] = "synthetic"
            }
            let store = CredentialStore(storage: memory.storage)
            await #expect(throws: Failure.self) { try await store.value(for: "test") }
            memory.state.withLock { $0.locked = false }
            #expect(try await store.value(for: "test") == "synthetic")
            #expect(memory.state.withLock { $0.reads } == 2)
        }

        @MainActor
        @Test
        func failedSecretDeletionKeepsItsSettingsRowAndValue() async throws {
            let suite = "CredentialDeletion.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let memory = Memory()
            let model = PiLaunchSettingsModel(preferences: PreferencesAccess(defaults: defaults), secrets: memory.storage)
            model.addVariable()
            let id = try #require(model.settings.variables.first?.id)
            model.setName("API_KEY", of: id)
            model.setValue("synthetic", of: id)
            try await model.setSecret(true, of: id)
            memory.state.withLock { $0.locked = true }
            await #expect(throws: Failure.self) { try await model.removeVariable(id) }
            #expect(model.settings.variables.map(\.id) == [id])
            #expect(model.settings.variables.first?.isSecret == true)
            #expect(model.storedSecretIDs == [id])
            #expect(PiLaunchSettings.load(defaults: PreferencesAccess(defaults: defaults)) == model.settings)
            await #expect(throws: Failure.self) { try await model.setSecret(false, of: id) }
            #expect(model.settings.variables.first?.isSecret == true)
            memory.state.withLock { $0.locked = false }
            try await model.removeVariable(id)
            #expect(model.settings.variables.isEmpty)
            #expect(memory.state.withLock { $0.values.isEmpty })
        }
    }
#endif
