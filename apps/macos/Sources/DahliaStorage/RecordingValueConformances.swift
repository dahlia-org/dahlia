import DahliaFoundation
import GRDB

extension TranscriptionMode: DatabaseValueConvertible {}
extension BatchFailureKind: DatabaseValueConvertible {}
extension BatchLanguageDetectionMode: DatabaseValueConvertible {}
extension RecordingAudioSource: DatabaseValueConvertible {}
extension RecordingAudioSegmentState: DatabaseValueConvertible {}
extension RecordingAudioSourceCaptureState: DatabaseValueConvertible {}
extension SummaryExportType: DatabaseValueConvertible {}
