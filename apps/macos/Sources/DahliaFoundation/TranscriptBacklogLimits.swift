package struct TranscriptBacklogLimits: Sendable {
    package let maximumEventCount: Int
    package let maximumTextByteCount: Int

    package static let production = Self(maximumEventCount: 4096, maximumTextByteCount: 8 * 1024 * 1024)

    package init(maximumEventCount: Int, maximumTextByteCount: Int) {
        precondition(maximumEventCount > 0 && maximumTextByteCount > 0)
        self.maximumEventCount = maximumEventCount
        self.maximumTextByteCount = maximumTextByteCount
    }

    /// An oversized event is admitted alone so its content never needs truncation.
    package func admits(eventCount: Int, textByteCount: Int, addingEvents: Int, addingBytes: Int) -> Bool {
        eventCount == 0 || (eventCount + addingEvents <= maximumEventCount && textByteCount + addingBytes <= maximumTextByteCount)
    }
}
