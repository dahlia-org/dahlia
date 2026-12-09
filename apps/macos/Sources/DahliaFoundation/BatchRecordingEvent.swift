import Foundation

package enum BatchRecordingEvent {
    case finalizationDelayed(source: RecordingAudioSource)
    case finalizationRecovered(source: RecordingAudioSource)
    case failed(source: RecordingAudioSource, error: RecordingAudioStoreError)
}
