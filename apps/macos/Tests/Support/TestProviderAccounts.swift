import DahliaFoundation
#if canImport(Testing)
    import Foundation
    import Testing

    enum TestProviderAccounts {
        @TaskLocal static var connections: [ProviderAccountDirectory.Connection] = []
        @TaskLocal static var googleAccounts: [GoogleProviderAccount] = []

        static var directory: ProviderAccountDirectory {
            ProviderAccountDirectory(connections: connections, googleAccounts: googleAccounts)
        }
    }

    /// Gives each test the Databricks connections it names, instead of the app database's.
    struct ProviderAccountsTrait: TestTrait, SuiteTrait, TestScoping {
        let connections: [ProviderAccountDirectory.Connection]

        var isRecursive: Bool { true }

        func provideScope(
            for _: Test, testCase _: Test.Case?, performing function: @Sendable () async throws -> Void
        ) async throws {
            try await TestProviderAccounts.$connections.withValue(connections) { try await function() }
        }
    }

    extension Trait where Self == ProviderAccountsTrait {
        static func providerAccounts(_ connections: [ProviderAccountDirectory.Connection]) -> Self {
            Self(connections: connections)
        }
    }
#endif
