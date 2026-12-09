@testable import DahliaDomain
#if canImport(Testing)
    import Foundation
    import GRDB
    import Testing
    @testable import Dahlia
    @testable import DahliaUI

    /// Pins two properties of the migrated schema that otherwise regress silently as tables grow.
    struct SchemaIndexAuditTests {
        private struct Index {
            var name: String
            var unique: Bool
            var partial: Bool
            /// Key columns in order; nil for an expression.
            var columns: [String?]
        }

        private static func indexes(of table: String, in db: Database) throws -> [Index] {
            try Row.fetchAll(db, sql: "SELECT name, \"unique\", partial FROM pragma_index_list(?)", arguments: [table]).map { row in
                let name: String = row["name"]
                let columns = try Row.fetchAll(
                    db, sql: "SELECT name FROM pragma_index_xinfo(?) WHERE key = 1 ORDER BY seqno", arguments: [name]
                ).map { $0["name"] as String? }
                return Index(name: name, unique: row["unique"], partial: row["partial"], columns: columns)
            }
        }

        private static func tables(in db: Database) throws -> [String] {
            try String.fetchAll(db, sql: """
            SELECT name FROM sqlite_master
            WHERE type = 'table' AND name NOT LIKE 'sqlite_%' AND sql NOT LIKE 'CREATE VIRTUAL TABLE%'
            ORDER BY name
            """)
        }

        /// Deleting a parent row scans the child table when no index starts with the child's columns.
        @Test func everyForeignKeyHasAnIndex() throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let missing = try database.dbQueue.read { db in
                try Self.tables(in: db).flatMap { table -> [String] in
                    let primaryKey = try String.fetchAll(
                        db, sql: "SELECT name FROM pragma_table_info(?) WHERE pk > 0 ORDER BY pk", arguments: [table]
                    )
                    let leading = try Self.indexes(of: table, in: db).filter { !$0.partial }.map(\.columns) + [primaryKey]
                    let keys = try Dictionary(
                        grouping: Row.fetchAll(db, sql: "SELECT id, \"from\" FROM pragma_foreign_key_list(?) ORDER BY id, seq", arguments: [table]),
                        by: { $0["id"] as Int }
                    ).values.map { $0.map { $0["from"] as String } }
                    return keys.filter { columns in
                        !leading.contains { Set($0.prefix(columns.count).compactMap(\.self)) == Set(columns) }
                    }.map { "\(table)(\($0.joined(separator: ", ")))" }
                }
            }
            #expect(missing.isEmpty, Comment(rawValue: missing.sorted().joined(separator: "\n")))
        }

        /// An index whose columns begin another index's only costs writes.
        @Test func noIndexIsAPrefixOfAnother() throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let redundant = try database.dbQueue.read { db in
                try Self.tables(in: db).flatMap { table -> [String] in
                    let indexes = try Self.indexes(of: table, in: db).filter { !$0.partial }
                    return indexes.filter { index in
                        !index.unique && !index.columns.contains(nil) && indexes.contains { other in
                            other.name != index.name && other.columns.count >= index.columns.count
                                && Array(other.columns.prefix(index.columns.count)) == index.columns
                                && (other.columns.count > index.columns.count || other.unique || other.name < index.name)
                        }
                    }.map { "\(table).\($0.name)" }
                }
            }
            #expect(redundant.isEmpty, Comment(rawValue: redundant.sorted().joined(separator: "\n")))
        }
    }
#endif
