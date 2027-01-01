import Foundation
import Synchronization

final class CaptionDelivery: Sendable {
    private struct State {
        var active: Bool
        var changing = false
        var scheduled = false
        var original: (@Sendable () -> Void)?
        var translation: (@Sendable () -> Void)?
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
                current.original = nil
                current.translation = nil
            } else { schedule(&current) }
        }
    }

    func submit(_ preview: CaptionProjection.Preview, projection: CaptionProjection, translation: Bool,
                _ send: @escaping @Sendable () -> Void) {
        state.withLock { current in
            guard !Task.isCancelled, projection.matches(preview) else { return }
            if translation { current.translation = send }
            else { current.original = send; current.translation = nil }
            schedule(&current)
        }
    }

    private func schedule(_ current: inout State) {
        guard current.active, !current.changing, !current.scheduled,
              current.original != nil || current.translation != nil else { return }
        current.scheduled = true
        queue.async { [self] in
            let events = state.withLock { current -> [@Sendable () -> Void] in
                current.scheduled = false
                guard !current.changing else { return [] }
                defer { current.original = nil; current.translation = nil }
                return [current.original, current.translation].compactMap { $0 }
            }
            for send in events { send() }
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

    static func send(_ event: some Encodable, unlessStopped stop: CaptureStop? = nil) {
        guard var bytes = try? JSONEncoder().encode(event) else { return }
        bytes.append(10)
        lock.withLock { _ in
            if stop?.stopped != true { FileHandle.standardOutput.write(bytes) }
        }
    }

    static func write(_ bytes: Data) {
        lock.withLock { _ in FileHandle.standardOutput.write(bytes) }
    }
}
