import Foundation

package enum Formatters {
    /// 録音開始からの経過時間を "00:12:34" 固定幅(HH:mm:ss)で整形する。
    package static func elapsedHHmmss(from start: Date, to date: Date) -> String {
        elapsedHHmmss(duration: date.timeIntervalSince(start))
    }

    /// 経過秒数を "00:12:34" 固定幅(HH:mm:ss)で整形する。
    package static func elapsedHHmmss(duration: TimeInterval) -> String {
        let totalSeconds = max(0, Int(duration))
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        return String(format: "%02d:%02d:%02d", hours, minutes, seconds)
    }

    package static func elapsedSeconds(
        at date: Date,
        sessionId: UUID?,
        sessions: [RecordingSessionTimeline],
        fallbackTimeBase: Date
    ) -> TimeInterval {
        if let sessionId,
           let session = sessions.first(where: { $0.id == sessionId }) {
            return session.offsetSeconds + date.timeIntervalSince(session.startedAt)
        }

        return date.timeIntervalSince(fallbackTimeBase)
    }

    package static func elapsedHHmmss(
        at date: Date,
        sessionId: UUID?,
        sessions: [RecordingSessionTimeline],
        fallbackTimeBase: Date
    ) -> String {
        elapsedHHmmss(
            duration: elapsedSeconds(
                at: date,
                sessionId: sessionId,
                sessions: sessions,
                fallbackTimeBase: fallbackTimeBase
            )
        )
    }
}

package extension Sequence<Locale> {
    func sortedByLocalizedName() -> [Locale] {
        sorted {
            ($0.localizedString(forIdentifier: $0.identifier) ?? $0.identifier)
                < ($1.localizedString(forIdentifier: $1.identifier) ?? $1.identifier)
        }
    }
}

/// Speech フレームワークで文字起こしされた1発話区間を表すデータモデル。
package struct TranscriptSegment: Identifiable, Equatable, Sendable {
    package let id: UUID
    package var sessionId: UUID?
    package let startTime: Date
    package var endTime: Date?
    package var text: String
    package var createdAt: Date?
    package var translatedText: String?
    package var isConfirmed: Bool
    package var audioSource: String?
    package var speakerLabel: String?
    package var audioFeatures: TranscriptAudioFeatures?

    /// 表示用テキスト。
    package var displayText: String { text }

    package var displayTranslatedText: String? {
        translatedText?.nilIfBlank
    }

    package func visibleTranslatedText(isEnabled: Bool) -> String? {
        guard isEnabled else { return nil }
        return displayTranslatedText
    }

    /// セグメントの長さ（秒）。endTime が未設定なら nil。
    package var duration: TimeInterval? {
        guard let end = endTime else { return nil }
        return end.timeIntervalSince(startTime)
    }

    package init(
        id: UUID = .v7(),
        sessionId: UUID? = nil,
        startTime: Date,
        endTime: Date? = nil,
        text: String,
        translatedText: String? = nil,
        isConfirmed: Bool = false,
        audioSource: String? = nil,
        speakerLabel: String? = nil,
        audioFeatures: TranscriptAudioFeatures? = nil,
        createdAt: Date? = .now
    ) {
        self.id = id
        self.sessionId = sessionId
        self.startTime = startTime
        self.endTime = endTime
        self.text = text
        self.createdAt = isConfirmed ? createdAt : nil
        self.translatedText = translatedText
        self.isConfirmed = isConfirmed
        self.audioSource = audioSource
        self.speakerLabel = speakerLabel
        self.audioFeatures = audioFeatures
    }

}
