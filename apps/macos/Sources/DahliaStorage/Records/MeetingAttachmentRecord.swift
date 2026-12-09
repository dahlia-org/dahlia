import DahliaFoundation
import Foundation
import GRDB

extension MeetingAttachmentRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "meeting_attachments"
}
