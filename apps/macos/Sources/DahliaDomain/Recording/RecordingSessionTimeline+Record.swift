import DahliaFoundation
import DahliaStorage

package extension RecordingSessionTimeline {
    init(from record: RecordingSessionRecord) {
        self.init(
            id: record.id,
            startedAt: record.startedAt,
            endedAt: record.endedAt,
            offsetSeconds: record.offsetSeconds
        )
    }
}
