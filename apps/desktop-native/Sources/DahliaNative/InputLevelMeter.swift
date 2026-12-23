@preconcurrency import AVFoundation

struct InputLevel: Encodable, Sendable {
    let source: String
    let level: Int
}

final class InputLevelMeter: Sendable {
    private let samples: AsyncStream<AVAudioPCMBuffer>.Continuation
    private let worker: Task<Void, Never>

    init(source: String, publish: @escaping @Sendable (InputLevel) -> Void) {
        let pair = AsyncStream<AVAudioPCMBuffer>.makeStream(bufferingPolicy: .bufferingNewest(1))
        samples = pair.continuation
        worker = Task(priority: .utility) {
            for await buffer in pair.stream {
                guard !Task.isCancelled else { return }
                let level = AudioLevelCalculator.normalizedLevel(in: buffer)
                guard !Task.isCancelled else { return }
                publish(InputLevel(source: source, level: Int((level * 100).rounded())))
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    func submit(_ buffer: AVAudioPCMBuffer) {
        samples.yield(buffer)
    }

    func cancel() {
        samples.finish()
        worker.cancel()
    }

    deinit { cancel() }
}
