import DahliaFoundation
import Foundation
import GRDB

extension RecordingAudioSegmentRangeRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "recording_audio_segment_ranges"
}
