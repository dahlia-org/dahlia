import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package struct SearchDictionarySettingsStore: Sendable {
    private let database: any DatabaseWriter
    package init(database: any DatabaseWriter) { self.database = database }

    package func configurations() async throws -> (preferred: SearchDictionaryConfiguration, active: SearchDictionaryConfiguration) {
        try await database.read { db in
            try (SearchDictionaryConfiguration.read(in: db, preferred: true), SearchDictionaryConfiguration.read(in: db))
        }
    }

    package func select(_ configuration: SearchDictionaryConfiguration) async throws {
        try await database.write { db in
            try db.execute(sql: """
            UPDATE search_dictionary_configuration
            SET dictionaryPath = ?, userDictionaryPath = ?, userDictionaryName = ? WHERE id = 2
            """, arguments: [configuration.dictionaryPath, configuration.userDictionaryPath, configuration.userDictionaryName])
        }
    }
}
