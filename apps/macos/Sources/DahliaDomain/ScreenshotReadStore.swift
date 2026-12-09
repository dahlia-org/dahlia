import Foundation
import GRDB

package struct ScreenshotReadStore: Sendable {
    let database: any DatabaseReader
    package init(database: any DatabaseReader) { self.database = database }
}
