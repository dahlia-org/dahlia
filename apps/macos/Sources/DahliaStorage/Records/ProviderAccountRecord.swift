import DahliaFoundation
import Foundation
import GRDB

extension ProviderAccountRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "provider_accounts"
    package static var databricksWorkspaces: QueryInterfaceRequest<Self> { filter(Column("kind") == databricksKind) }
}
