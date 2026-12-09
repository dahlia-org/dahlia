import DahliaFoundation
import Foundation
import GRDB

extension RecordingAudioSegmentRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "recording_audio_segments"
}
