/// 逐次認識イベントを正本 transcript として保存するかを指定する。
package enum TranscriptPersistencePolicy {
    case streaming
    case deferred

    package var persistsStreamingSegments: Bool {
        self == .streaming
    }
}
