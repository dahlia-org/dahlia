import DahliaFoundation
import Foundation
import GRDB

package struct FileTextBodyRecord: Codable, Sendable {
    package var fileId: UUID
    package var ocrText: String?
    package var caption: String?

    package init(
        fileId: UUID,
        ocrText: String? = nil,
        caption: String? = nil
    ) {
        self.fileId = fileId
        self.ocrText = ocrText
        self.caption = caption
    }
}

extension FileTextBodyRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "file_text_bodies"
}
