import DahliaFoundation
import Observation

@MainActor
@Observable
package final class RecordingAudioLevelStore {
    package private(set) var levels: [RecordingAudioSource: Double] = [:]

    package func level(for source: RecordingAudioSource) -> Double {
        levels[source] ?? 0
    }

    package func update(source: RecordingAudioSource, level: Double) {
        let level = min(1, max(0, level))
        if levels[source] != level { levels[source] = level }
    }

    package func reset(source: RecordingAudioSource) {
        levels[source] = nil
    }

    package func retain(sources: Set<RecordingAudioSource>) {
        levels = levels.filter { sources.contains($0.key) }
    }

    package func reset() {
        levels.removeAll()
    }

    package init() {}
}
