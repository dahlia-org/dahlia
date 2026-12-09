@preconcurrency import AVFoundation
import DahliaFoundation
import os

/// capture callback からライブ変換処理を切り離す、モード別の認識 queue。
///
/// batch 音声が再処理の正本になる場合は bounded latest-wins、正本がない realtime
/// 録音では再生成不能なフレームを落とさないため、明示的に unbounded とする。
package final class LiveAudioFrameWorker: Sendable {
    package typealias Consumer = @Sendable (CapturedAudioChunk) -> Bool
    package typealias FailureHandler = @Sendable () -> Void

    package enum BufferingMode: Equatable {
        case lossless
        case lowLatency(maximumFrameCount: Int)
    }

    private struct State {
        package var isAcceptingFrames = true

        package init(isAcceptingFrames: Bool = true) {
            self.isAcceptingFrames = isAcceptingFrames
        }
    }

    private let continuation: AsyncStream<CapturedAudioChunk>.Continuation
    private let workerTask: Task<Void, Never>
    private let state = OSAllocatedUnfairLock(initialState: State())

    package init(
        bufferingMode: BufferingMode,
        consumer: @escaping Consumer,
        onFailure: @escaping FailureHandler
    ) {
        let bufferingPolicy: AsyncStream<CapturedAudioChunk>.Continuation.BufferingPolicy = switch bufferingMode {
        case .lossless:
            .unbounded
        case let .lowLatency(maximumFrameCount):
            .bufferingNewest(max(1, maximumFrameCount))
        }
        let pair = AsyncStream.makeStream(
            of: CapturedAudioChunk.self,
            bufferingPolicy: bufferingPolicy
        )
        continuation = pair.continuation
        workerTask = Task(priority: .userInitiated) { await Self.consume(pair.stream, consumer: consumer, onFailure: onFailure) }
    }

    package func enqueue(_ chunk: CapturedAudioChunk) {
        let isAcceptingFrames = state.withLock { $0.isAcceptingFrames }
        guard isAcceptingFrames else { return }

        continuation.yield(chunk)
    }

    package func finish() {
        let shouldFinish = state.withLock { state in
            guard state.isAcceptingFrames else { return false }
            state.isAcceptingFrames = false
            return true
        }
        if shouldFinish {
            continuation.finish()
        }
    }

    package func waitUntilFinished() async {
        await workerTask.value
    }

    @concurrent
    private static func consume(_ stream: AsyncStream<CapturedAudioChunk>, consumer: @escaping Consumer, onFailure: @escaping FailureHandler) async {
        for await chunk in stream {
            guard consumer(chunk) else {
                onFailure()
                return
            }
        }

    }

}
