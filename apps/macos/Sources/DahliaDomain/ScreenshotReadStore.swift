import DahliaStorage
import Foundation
import GRDB

package struct ScreenshotReadStore: Sendable {
    let database: any ReadDatabase
    package init(database: any ReadDatabase) { self.database = database }
}
