import Foundation
import Synchronization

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
