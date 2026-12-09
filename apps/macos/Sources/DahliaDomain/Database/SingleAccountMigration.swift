import DahliaFoundation
import Foundation

/// Moves this Mac to the app's one account, once. The account keeps the Local Account's key. When the workspace opened
/// last belonged to a Databricks account, that account's history, settings, and agent files move to it, and its
/// Databricks connection stays as a provider account. No workspace belongs to an account afterwards.
///
/// Rows are rewritten in place. After migration, retired folders and settings leave runtime locations only after
/// a private recovery archive preserves them, including files superseded by the destination.
/// Files and settings move once; until they have, the next launch copies them again and reaches the same result. The
/// rows move on every launch, which is cheap, so a backup restored from before the move ends the same way.
package struct SingleAccountMigration {
    package static let completedKey = "singleAccountMigration.completed"
    /// The Databricks connection whose data moves (empty for none), decided once so a later run moves the same one.
    package static let sourceKey = CalendarPreferences.originalConnectionKey
    package static let accountKey = AppAccount.key
    package static let providerIDsKey = "singleAccountMigration.providerIDs"

    package static func originalDatabricksConnectionID(in defaults: PreferencesAccess) -> UUID? {
        CalendarPreferences.originalDatabricksConnectionID(in: defaults)
    }

    package var dbQueue: any WriteDatabase
    package var locator: PiAgentDirectoryLocator
    package var defaults: PreferencesAccess
    package var loadSecret: (String) throws -> String?
    package var saveSecret: (String, String) throws -> Void
    package var moveLegacyItem: (URL, URL) throws -> Void = { try FileManager.default.moveItem(at: $0, to: $1) }
    package var copyItem: (URL, URL) throws -> Void = { try FileManager.default.copyItem(at: $0, to: $1) }

    /// Runs off MainActor: it copies files and reads the Keychain.
    @concurrent
    package static func runAtLaunch(dbQueue: any WriteDatabase, preferences: PreferencesAccess) async throws {
        try Self(
            dbQueue: dbQueue,
            locator: PiAgentDirectoryLocator(),
            defaults: preferences,
            loadSecret: { try KeychainService.loadOrThrow(key: $0) },
            saveSecret: { try KeychainService.save(key: $0, value: $1) }
        ).run()
    }

    package func run() throws {
        let source = try sourceConnectionID()
        if !defaults.bool(for: PreferenceKey(Self.completedKey)) {
            try copyAgentFiles(from: source)
            if let source {
                copySettings(from: source)
                try copySecrets(from: source)
            }
            // The copied settings name the legacy provider ID again, so it is renamed again.
            defaults.remove(for: PreferenceKey<Any>(Self.providerIDsKey))
        }
        do {
            let interval = ApplicationDiagnostics.performance.beginInterval("SingleAccountMoveRows")
            defer { ApplicationDiagnostics.performance.endInterval("SingleAccountMoveRows", interval) }
            try SingleAccountDataMigration(database: dbQueue).moveRows(source: source)
        }
        defaults.set(true, for: PreferenceKey(Self.completedKey))
        try renameLegacyProviderID(source: source)
        do { try archiveLegacyData(from: source) } catch {
            // Cleanup is retryable maintenance; its failure must not make migrated data unavailable.
            ApplicationDiagnostics.capture(error, context: ["source": "singleAccountLegacyCleanup"])
        }
    }

    /// The Databricks account of the workspace opened last, which is the account this Mac used.
    package func sourceConnectionID() throws -> UUID? {
        if let saved = defaults.string(for: PreferenceKey(Self.sourceKey)) { return UUID(uuidString: saved) }
        // The column is read here only; the app no longer models it.
        let source = try SingleAccountDataMigration(database: dbQueue).sourceConnectionID()
        defaults.set(source?.uuidString ?? "", for: PreferenceKey(Self.sourceKey))
        return source
    }

    // MARK: Agent files

    /// Copies the Databricks account's agent folder, then fills in what only the Local Account's had: its
    /// subscription sign-ins, its device ID, and sessions and skills the Databricks account lacked.
    private func copyAgentFiles(from source: UUID?) throws {
        let target = locator.piDirectoryURL
        let sources = ([source.map { $0.uuidString.lowercased() }].compactMap(\.self) + [Self.accountKey])
            .map { locator.legacyAgentURL(accountKey: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        try PiAgentDirectoryLocator.createPrivateDirectory(target)
        for directory in sources {
            try merge(directory, into: target)
        }
    }

    /// Copies what `target` lacks. Existing files win, so the first source wins and a run again changes nothing it
    /// already copied. A skill is one unit: a skill already there keeps all of its files.
    private func merge(_ source: URL, into target: URL, isSkills: Bool = false) throws {
        let fileManager = FileManager.default
        for item in try fileManager.contentsOfDirectory(at: source, includingPropertiesForKeys: [.isDirectoryKey]) {
            let destination = target.appending(path: item.lastPathComponent)
            let isDirectory = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            if !fileManager.fileExists(atPath: destination.path) {
                let temporary = target.appending(path: ".migration-copy-\(UUID.v7().uuidString)")
                defer { try? fileManager.removeItem(at: temporary) }
                try copyItem(item, temporary)
                try fileManager.moveItem(at: temporary, to: destination)
            } else if item.lastPathComponent == "auth.json", !isDirectory {
                try mergeSignIns(item, into: destination)
            } else if isDirectory, !isSkills {
                try merge(item, into: destination, isSkills: item.lastPathComponent == "skills")
            }
        }
    }

    /// Adds the sign-ins the target lacks; each top-level key is one provider's sign-in.
    private func mergeSignIns(_ source: URL, into target: URL) throws {
        guard case let .object(added) = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: source)),
              case var .object(signIns) = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: target))
        else { return }
        let missing = added.filter { signIns[$0.key] == nil }
        guard !missing.isEmpty else { return }
        signIns.merge(missing) { current, _ in current }
        try JSONEncoder().encode(JSONValue.object(signIns)).write(to: target, options: .atomic)
    }

    // MARK: Settings

    /// Copies each per-account setting of the Databricks account to the account's key; the account used it, so its
    /// values win.
    private func copySettings(from source: UUID) {
        let suffix = "." + source.uuidString.lowercased()
        for (key, value) in defaults.propertyListSnapshot where key.hasSuffix(suffix) {
            var base = String(key.dropLast(suffix.count))
            // Inference settings name a Databricks account `databricks.<id>`.
            if base == "accountInferenceSettings.databricks" { base = "accountInferenceSettings" }
            defaults.set(value, for: PreferenceKey(base + "." + Self.accountKey))
        }
        // The meeting settings in use belong to the account named here; the Databricks account's become the account's.
        let ownerKey = AppPreferences.meetingSettingsAccountUserDefaultsKey
        let owner = defaults.string(for: PreferenceKey(ownerKey))
        if owner != source.uuidString.lowercased(),
           let saved = defaults
           .optionalValue(for: PreferenceKey<[String: Any]>(AppPreferences.meetingSettingsUserDefaultsKey(for: source.uuidString.lowercased()))) {
            for key in AppPreferences.accountMeetingSettingKeys {
                defaults.set(saved[key], for: PreferenceKey(key))
            }
        }
        if owner != nil { defaults.set(Self.accountKey, for: PreferenceKey(ownerKey)) }
    }

    private func copySecrets(from source: UUID) throws {
        let databricks = source.uuidString.lowercased()
        for variable in PiLaunchSettings.load(accountKey: databricks, defaults: defaults).variables where variable.isSecret {
            guard let value = try loadSecret(PiLaunchSettings.secretKey(accountKey: databricks, id: variable.id)) else { continue }
            try saveSecret(PiLaunchSettings.secretKey(id: variable.id), value)
        }
    }

    // MARK: Provider IDs

    /// Every saved `databricks` provider ID named the one connection the account used; it becomes that connection's
    /// host, as Pi names every Databricks connection now. Once, after the rows and files moved.
    private func renameLegacyProviderID(source: UUID?) throws {
        guard !defaults.bool(for: PreferenceKey(Self.providerIDsKey)) else { return }
        let origin = try SingleAccountDataMigration(database: dbQueue).providerOrigin(source: source)
        if let host = origin.flatMap(URL.init(string:)).map(AgentMCPProvider.id(for:)) {
            let legacy = ProviderAccount.legacyDatabricksProviderID
            try SingleAccountDataMigration(database: dbQueue).renameModelReferences(from: legacy, to: host)
            for (key, value) in defaults.propertyListSnapshot where key.hasSuffix("." + Self.accountKey) {
                // The MCP registrations name the provider by ID alone.
                let renamed = Self.rename(value, from: legacy, to: host, wholeIDs: key.hasPrefix("agentMCPs."))
                if let renamed { defaults.set(renamed, for: PreferenceKey(key)) }
            }
            let saved = locator.piDirectoryURL.appending(path: "gateway-models.json")
            if let data = FileManager.default.contents(atPath: saved.path),
               case var .object(services) = try JSONDecoder().decode(JSONValue.self, from: data),
               let listed = services.removeValue(forKey: legacy) {
                services[host] = services[host] ?? listed
                try JSONEncoder().encode(JSONValue.object(services)).write(to: saved, options: .atomic)
            }
        }
        defaults.set(true, for: PreferenceKey(Self.providerIDsKey))
    }

    /// The value with `legacy/` model references (and, with `wholeIDs`, the bare `legacy` ID) named by `host`; nil
    /// when nothing changes. Values saved as JSON data are read and written as JSON.
    package static func rename(_ value: Any, from legacy: String, to host: String, wholeIDs: Bool) -> Any? {
        func renamed(_ string: String) -> String {
            if wholeIDs, string == legacy { return host }
            return string.hasPrefix(legacy + "/") ? host + string.dropFirst(legacy.count) : string
        }
        func walk(_ value: Any) -> Any {
            switch value {
            case let string as String:
                renamed(string)
            case let dictionary as [String: Any]:
                Dictionary(dictionary.map { (renamed($0.key), walk($0.value)) }, uniquingKeysWith: { first, _ in first })
            case let array as [Any]:
                array.map(walk)
            default:
                value
            }
        }
        if let data = value as? Data {
            guard let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
                  let rewritten = try? JSONSerialization.data(withJSONObject: walk(object), options: [.fragmentsAllowed]),
                  !NSDictionary(dictionary: ["v": object]).isEqual(to: ["v": walk(object)])
            else { return nil }
            return rewritten
        }
        let rewritten = walk(value)
        return NSDictionary(dictionary: ["v": value]).isEqual(to: ["v": rewritten]) ? nil : rewritten
    }

    // MARK: Rows

    // Every table that records an account moves the Databricks account's rows to the account. A row keyed by account
    // and name (a skill's state) replaces the account's own row of that name.

    package init(
        dbQueue: any WriteDatabase,
        locator: PiAgentDirectoryLocator,
        defaults: PreferencesAccess,
        loadSecret: @escaping (String) throws -> String?,
        saveSecret: @escaping (String, String) throws -> Void,
        moveLegacyItem: @escaping (URL, URL) throws -> Void = { try FileManager.default.moveItem(at: $0, to: $1) },
        copyItem: @escaping (URL, URL) throws -> Void = { try FileManager.default.copyItem(at: $0, to: $1) }
    ) {
        self.dbQueue = dbQueue
        self.locator = locator
        self.defaults = defaults
        self.loadSecret = loadSecret
        self.saveSecret = saveSecret
        self.moveLegacyItem = moveLegacyItem
        self.copyItem = copyItem
    }
}
