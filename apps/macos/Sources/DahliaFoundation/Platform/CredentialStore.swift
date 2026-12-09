/// Serializes native credential I/O off MainActor and caches only successful reads.
package actor CredentialStore {
    package struct Storage: Sendable {
        package let load: @Sendable (String) throws -> String?
        package let save: @Sendable (String, String) throws -> Void
        package let delete: @Sendable (String) throws -> Void

        package init(
            load: @escaping @Sendable (String) throws -> String?,
            save: @escaping @Sendable (String, String) throws -> Void,
            delete: @escaping @Sendable (String) throws -> Void
        ) {
            self.load = load
            self.save = save
            self.delete = delete
        }
    }

    private let storage: Storage
    private var values: [String: String] = [:]

    package init(storage: Storage) { self.storage = storage }

    package func value(for key: String) throws -> String? {
        if let cached = values[key] { return cached }
        let value = try storage.load(key)
        values[key] = value
        return value
    }

    package func save(_ value: String, for key: String) throws {
        values[key] = nil
        try storage.save(key, value)
        values[key] = value
    }

    package func remove(_ key: String) throws {
        values[key] = nil
        try storage.delete(key)
    }

    /// Explicit refresh also observes credentials changed by another owner or a Keychain unlock.
    package func storedKeys(_ keys: [String]) throws -> Set<String> {
        var stored = Set<String>()
        for key in keys {
            values[key] = nil
            if try value(for: key) != nil { stored.insert(key) }
        }
        return stored
    }
}
