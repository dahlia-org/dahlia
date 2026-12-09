import Foundation
import GRDB

/// Root-owned domain capability. UI can construct typed stores but cannot execute database closures or SQL.
package final class AppDataStore: Sendable {
    let writer: any DatabaseWriter
    package var identity: ObjectIdentifier { ObjectIdentifier(writer) }
    package var path: String { writer.path }

    init(writer: any DatabaseWriter) { self.writer = writer }
}
