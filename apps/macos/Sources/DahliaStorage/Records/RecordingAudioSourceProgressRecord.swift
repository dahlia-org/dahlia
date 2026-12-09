import DahliaFoundation
import Foundation
import GRDB

extension RecordingAudioSourceProgressRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "recording_audio_source_progress"
}
