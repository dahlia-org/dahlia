import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

/// アプリ全体で単一の SQLite データベースを管理する。
/// 正アプリは `Application Support/Dahlia`、`run-dev.sh` は分離した開発プロファイルに配置する。
///
/// アプリは WAL の `DatabasePool` を使い、画面の読み取りと観測を確定文字起こしの書き込みや索引の再構築と並行させる。
/// 起動時に別プロセスとの競合で WAL へ切り替えられない場合は、起動を優先して 1 本の `DatabaseQueue` で動かし、次回起動で再試行する。
package final class AppDatabaseManager: Sendable {
    package var searchIndex: SearchIndexStore { SearchIndexStore(database: dbQueue) }
    package var agentInbox: AgentInboxService { AgentInboxService(dbQueue: dbQueue) }
    package var chatThreads: ChatThreadStore { ChatThreadStore(dbQueue: dbQueue) }

    private let engine: DatabaseEngine
    package let dataStore: AppDataStore
    var dbQueue: any DatabaseWriter { engine.dbQueue }

    /// アプリケーションサポートディレクトリに DB を作成・オープンする。
    package convenience init(onMigration: (@Sendable () -> Void)? = nil) throws {
        try self.init(path: Self.databaseURL.path, usesDatabasePool: true, onMigration: onMigration)
        let directory = DahliaApplicationSupport.currentDirectoryURL
        let writer = dbQueue
        Task(priority: .utility) { await Self.performLaunchMaintenance(writer: writer, directory: directory) }
    }

    package init(path: String, usesDatabasePool: Bool = false, onMigration: (@Sendable () -> Void)? = nil) throws {
        engine = try DatabaseEngine(path: path, usesDatabasePool: usesDatabasePool, onMigration: onMigration)
        dataStore = AppDataStore(writer: engine.dbQueue)
    }

    private init(engine: DatabaseEngine) {
        self.engine = engine
        dataStore = AppDataStore(writer: engine.dbQueue)
    }

    package static func configuration() -> Configuration { DatabaseEngine.configuration() }
    package static func migratedFile(path: String, usesDatabasePool: Bool = false) throws -> AppDatabaseManager {
        try AppDatabaseManager(engine: DatabaseEngine.migratedFile(path: path, usesDatabasePool: usesDatabasePool))
    }

    package func close() throws { try engine.close() }
    package static var migrator: DatabaseMigrator { DatabaseEngine.migrator }
    package static var releasedMigrator: DatabaseMigrator { DatabaseEngine.releasedMigrator }
    package static var migrationIdentifiers: [String] { DatabaseEngine.migrationIdentifiers }
    package static var currentMigrationIdentifier: String { DatabaseEngine.currentMigrationIdentifier }
    package static var currentSchemaVersion: Int { DatabaseEngine.currentSchemaVersion }
    package static func schemaVersion(from identifier: String) -> Int? { DatabaseEngine.schemaVersion(from: identifier) }
    package static func schemaMigrator(for identifier: String) -> DatabaseMigrator { DatabaseEngine.schemaMigrator(for: identifier) }
    package static func hasExpectedCurrentSchema(_ db: Database, excludingTableNames: Set<String> = []) throws -> Bool {
        try DatabaseEngine.hasExpectedCurrentSchema(db, excludingTableNames: excludingTableNames)
    }

    package static func hasExpectedSchema(_ db: Database, upTo identifier: String, excludingTableNames: Set<String> = []) throws -> Bool {
        try DatabaseEngine.hasExpectedSchema(db, upTo: identifier, excludingTableNames: excludingTableNames)
    }

    /// DB ファイルの URL。
    package nonisolated static var databaseURL: URL {
        DahliaApplicationSupport.currentDirectoryURL
            .appending(path: "dahlia.sqlite")
    }

    @concurrent
    private static func performLaunchMaintenance(writer: any DatabaseWriter, directory: URL) async {
        // SQLite's advice for long-lived connections: refresh planner statistics once after opening. The limit keeps
        // the scan of each index short, so the writer is held for milliseconds even on a large database.
        do {
            try await writer.writeWithoutTransaction { try $0.execute(sql: "PRAGMA analysis_limit=400; PRAGMA optimize=0x10002") }
        } catch {
            AppLogger(category: "Database").error("Planner statistics refresh failed; will retry on next launch")
        }
        do {
            try RetiredEmbeddingModelCleanup.remove(from: directory)
        } catch {
            AppLogger(category: "ModelCleanup")
                .error("Retired embedding model cleanup failed; will retry on next launch")
        }

    }

}
