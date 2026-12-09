import Foundation
import GRDB

/// Owns SQLite connections and preserves released schema history independently of app services.
package final class DatabaseEngine: WriteDatabase {
    package var writer: any DatabaseWriter { dbQueue }
    package let dbQueue: any DatabaseWriter

    package init(
        path: String,
        usesDatabasePool: Bool = false,
        onMigration: (@Sendable () -> Void)? = nil
    ) throws {
        if path != ":memory:" {
            let dbURL = URL(fileURLWithPath: path)
            try FileManager.default.createDirectory(
                at: dbURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
        }
        let configuration = Self.configuration()
        dbQueue = if usesDatabasePool, path != ":memory:",
                     let pool = try? DatabasePool(path: path, configuration: configuration) {
            pool
        } else {
            try DatabaseQueue(path: path, configuration: configuration)
        }
        let copiesMigratedSchema = path == ":memory:" && onMigration == nil
        if copiesMigratedSchema {
            try Self.migratedInMemoryDatabase.get().backup(to: dbQueue)
        } else {
            if let onMigration,
               try dbQueue.read({
                   try !Self.migrator.hasCompletedMigrations($0) }) {
                onMigration()
            }
            let recoveryPath = URL(fileURLWithPath: path).appendingPathExtension("recovered-recordings").path
            if try dbQueue.read({
                try OrphanedRecordingRecovery.isNeeded(in: $0) }) {
                try dbQueue.write {
                    try OrphanedRecordingRecovery.prepare(in: $0, recoveryPath: recoveryPath)
                }
            }
            try Self.migrator.migrate(dbQueue)
            if try dbQueue.read({
                try OrphanedRecordingRecovery.needsFinalization(in: $0) }) {
                try dbQueue.write {
                    try OrphanedRecordingRecovery.finish(in: $0)
                }
            }
        }
        if path != ":memory:" {
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o600],
                ofItemAtPath: path
            )
        }
    }

    package func read<Value>(_ operation: (Database) throws -> Value) throws -> Value {
        try dbQueue.read(operation)
    }

    package func read<Value: Sendable>(_ operation: @Sendable (Database) throws -> Value) async throws -> Value {
        try await dbQueue.read(operation)
    }

    package func write<Value>(_ operation: (Database) throws -> Value) throws -> Value {
        try dbQueue.write(operation)
    }

    package func write<Value: Sendable>(_ operation: @Sendable (Database) throws -> Value) async throws -> Value {
        try await dbQueue.write(operation)
    }

    package static func configuration() -> Configuration {
        var configuration = Configuration()
        configuration.busyMode = .timeout(5)
        configuration.prepareDatabase { db in
            try SearchFTS5Tokenizer.register(in: db)

        }
        return configuration
    }

    static let migratedInMemoryDatabase: Result<any DatabaseWriter, Error> = Result {
        let database = try DatabaseQueue(configuration: configuration())
        try migrator.migrate(database)
        return database
    }

    /// Creates a database file by copying the migrated schema instead of replaying every migration.
    ///
    /// The copy replaces the whole file, so the path must be one the caller creates and nothing else opens,
    /// such as a temporary file. Every other file goes through `init(path:)`.
    package static func migratedFile(path: String, usesDatabasePool: Bool = false) throws -> DatabaseEngine {
        guard !FileManager.default.fileExists(atPath: path) else { throw CocoaError(.fileWriteFileExists) }
        try migratedInMemoryDatabase.get().backup(to: DatabaseQueue(path: path))
        return try DatabaseEngine(path: path, usesDatabasePool: usesDatabasePool)
    }

    package func close() throws {
        try dbQueue.close()
    }

}
