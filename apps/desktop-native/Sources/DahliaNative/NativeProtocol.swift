import Foundation
import Synchronization

struct CaptionEvent: Encodable {
    let source: String
    let revision: String
    let lines: [CaptionLine]
}

final class CaptionDelivery: Sendable {
    private struct State {
        var active: Bool
        var changing = false
        var scheduled = false
        var pending: (@Sendable () -> Void)?
    }

    private let state: Mutex<State>
    private let queue = DispatchQueue(label: "dahlia.caption-delivery", qos: .utility)

    init(active: Bool = false) { state = Mutex(State(active: active)) }

    func activate() {
        state.withLock { current in
            current.active = true
            schedule(&current)
        }
    }

    func changing(_ changing: Bool) {
        state.withLock { current in
            current.changing = changing
            if changing {
                current.pending = nil
            } else { schedule(&current) }
        }
    }

    func submit(_ preview: CaptionProjection.Preview, projection: CaptionProjection,
                _ send: @escaping @Sendable () -> Void) {
        state.withLock { current in
            guard !Task.isCancelled, projection.matches(preview) else { return }
            current.pending = send
            schedule(&current)
        }
    }

    private func schedule(_ current: inout State) {
        guard current.active, !current.changing, !current.scheduled, current.pending != nil else { return }
        current.scheduled = true
        queue.async { [self] in
            let send = state.withLock { current -> (@Sendable () -> Void)? in
                current.scheduled = false
                guard !current.changing else { return nil }
                defer { current.pending = nil }
                return current.pending
            }
            send?()
        }
    }
}

struct NativeError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

struct TranscriptLine: Encodable {
    let startMs: Int
    let endMs: Int
    let source: String
    let text: String
}

enum RecordingOutput {
    private static let lock = Mutex(())
    private static let previews = DispatchQueue(label: "dahlia.recording-preview", qos: .utility)
    private static let slots = DispatchSemaphore(value: 8)

    static func preview(_ event: some Encodable & Sendable, stop: CaptureStop) {
        guard slots.wait(timeout: .now()) == .success else { return }
        previews.async {
            defer { slots.signal() }
            send(event, unlessStopped: stop)
        }
    }

    @discardableResult
    static func send(_ event: some Encodable, unlessStopped stop: CaptureStop? = nil, ifCurrent: () -> Bool = { true }) -> Bool {
        guard var bytes = try? JSONEncoder().encode(event) else { return false }
        bytes.append(10)
        return lock.withLock { _ in
            // Input acknowledgements must not overtake a validated caption.
            guard stop?.stopped != true, ifCurrent() else { return false }
            FileHandle.standardOutput.write(bytes)
            return true
        }
    }

    static func write(_ bytes: Data) {
        lock.withLock { _ in FileHandle.standardOutput.write(bytes) }
    }
}
