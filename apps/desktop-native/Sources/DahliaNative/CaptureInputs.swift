import Foundation

struct CaptureInputs {
    struct Range: Sendable {
        let source: RecordingSource
        let captions = CaptionDelivery()
        let stop: CaptureStop
        let position: RecordingPosition
        let resumed: Bool
        let microphone: String
        let change: InputChange?
    }

    private(set) var active: [RecordingSource: Range]
    private var running: Set<RecordingSource> = []
    private var positions: [RecordingSource: RecordingPosition] = [:]
    private var interrupted: Set<RecordingSource> = []
    private var microphone: String
    private var stopping = false
    private(set) var retiring: InputChange?
    private(set) var cutoff: CaptureStop?

    init(source: RecordingSource, microphone: String = "") {
        self.microphone = microphone
        let sources: [RecordingSource] = source == .both ? [.mic, .system] : [source]
        active = Dictionary(uniqueKeysWithValues: sources.map {
            ($0, Range(source: $0, stop: CaptureStop(), position: RecordingPosition(), resumed: false,
                       microphone: microphone, change: nil))
        })
    }

    private mutating func begin(_ source: RecordingSource, change: InputChange?) -> Range {
        let range = Range(source: source, stop: CaptureStop(), position: positions[source] ?? RecordingPosition(),
                          resumed: true, microphone: change?.microphone ?? microphone, change: change)
        active[source] = range
        interrupted.remove(source)
        return range
    }

    mutating func began(_ range: Range) {
        guard active[range.source]?.stop === range.stop else { return }
        running.insert(range.source)
        if range.source == .mic { microphone = range.microphone }
    }

    mutating func resume(_ source: RecordingSource) -> Range? {
        guard !stopping, retiring == nil, interrupted.contains(source),
              active.values.contains(where: { !$0.stop.stopped }) else { return nil }
        return begin(source, change: nil)
    }

    mutating func change(_ request: InputChange) throws -> Range? {
        let invalid = NativeError("録音元の状態が変わりました。")
        guard !stopping, retiring == nil, request.isValid,
              running.contains(where: { active[$0]?.stop.stopped == false }) else { throw invalid }
        guard let current = active[request.source] else {
            guard request.enabled else { throw invalid }
            return begin(request.source, change: request)
        }
        guard running.contains(request.source), !current.stop.stopped else { throw invalid }
        if request.enabled {
            guard request.source == .mic, request.microphone != microphone else { throw invalid }
        } else {
            guard running.contains(where: { $0 != request.source && active[$0]?.stop.stopped == false }) else { throw invalid }
        }
        retiring = request
        current.stop.request()
        return nil
    }

    @discardableResult
    mutating func finish(_ range: Range, position: RecordingPosition, failed: Bool = false) -> Range? {
        guard active[range.source]?.stop === range.stop else { return nil }
        running.remove(range.source)
        active[range.source] = nil
        positions[range.source] = position
        if range.stop.ended > (cutoff?.ended ?? 0) { cutoff = range.stop }
        if let request = retiring, request.source == range.source {
            retiring = nil
            if !failed && !stopping {
                return request.enabled ? begin(range.source, change: request) : nil
            }
        }
        interrupted.insert(range.source)
        return nil
    }

    mutating func stop(_ error: Error? = nil) {
        stopping = true
        retiring = nil
        for range in active.values { range.stop.request(error) }
    }
}
