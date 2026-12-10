@preconcurrency import AVFoundation
import CoreAudio
@preconcurrency import CoreMedia
import DahliaFoundation
import Foundation
import os

package enum SystemAudioCaptureError: Error, LocalizedError, Equatable {
    case systemAudioPermissionDenied
    case outputDeviceChanged
    case tapCreationFailed(OSStatus)
    case aggregateDeviceCreationFailed(OSStatus)
    case ioStartFailed(OSStatus)

    package var errorDescription: String? {
        switch self {
        case .systemAudioPermissionDenied:
            L10n.systemAudioCaptureDenied
        case .outputDeviceChanged:
            L10n.systemAudioCaptureInterrupted
        case let .tapCreationFailed(status),
             let .aggregateDeviceCreationFailed(status),
             let .ioStartFailed(status):
            L10n.systemAudioCaptureFailed(status)
        }
    }
}

/// Serial callback lane whose drain is part of the capture-stop contract.
package struct SystemAudioCallbackQueue: Sendable {
    package let sampleHandlerQueue: DispatchQueue

    package init(label: String = "com.dahlia.systemaudio") {
        self.sampleHandlerQueue = DispatchQueue(label: label, qos: .userInitiated)
    }

    package func drain(_ cleanup: @escaping @Sendable () -> Void) async {
        await withCheckedContinuation { continuation in
            sampleHandlerQueue.async {
                cleanup()
                continuation.resume()
            }
        }
    }
}

/// Closes admission for callbacks that have not started while allowing an already
/// admitted callback to finish conversion and routing before the queue is drained.
package struct SystemAudioSampleAdmission: Sendable {
    private let isAcceptingSamples = OSAllocatedUnfairLock(initialState: true)

    package func deactivate() {
        isAcceptingSamples.withLock { $0 = false }
    }

    package func performIfAccepting(_ operation: () -> Void) {
        guard isAcceptingSamples.withLock(\.self) else { return }
        operation()
    }
}

/// Owns the mutable CoreAudio Process Tap lifecycle for system-audio capture.
/// Callbacks enter through a generation-scoped adapter and can only mutate this actor by reporting failures.
package actor SystemAudioCaptureManager {
    package typealias AudioBufferHandler = @Sendable (AVAudioPCMBuffer) -> Void
    package typealias StreamStoppedHandler = @Sendable (Error?) -> Void

    private struct ActiveCapture {
        package let generation: UInt64
        package let tap: CoreAudioSystemAudioTap
        package let adapter: SystemAudioTapAdapter

        package init(generation: UInt64, tap: CoreAudioSystemAudioTap, adapter: SystemAudioTapAdapter) {
            self.generation = generation
            self.tap = tap
            self.adapter = adapter
        }
    }

    private let onAudioBuffer: AudioBufferHandler
    private let onStreamStopped: StreamStoppedHandler
    private let audioQueue = SystemAudioCallbackQueue()
    private var lifecycle = SystemAudioCaptureLifecycle()
    private var activeCapture: ActiveCapture?
    private var completionWaiters: [
        UInt64: [CheckedContinuation<Result<Void, Error>, Never>]
    ] = [:]

    package init(
        onAudioBuffer: @escaping AudioBufferHandler,
        onStreamStopped: @escaping StreamStoppedHandler
    ) {
        self.onAudioBuffer = onAudioBuffer
        self.onStreamStopped = onStreamStopped
    }

    /// システム音声キャプチャを開始する。
    package func startCapture(targetFormat: AVAudioFormat) async throws {
        guard let generation = lifecycle.beginStart() else {
            throw CancellationError()
        }

        let adapter = SystemAudioTapAdapter(
            generation: generation,
            targetFormat: targetFormat,
            onAudioBuffer: onAudioBuffer
        ) { [weak self] generation, error in
            Task {
                await self?.streamDidStop(generation: generation, error: error)
            }
        }
        let tap = CoreAudioSystemAudioTap(
            name: "Dahlia System Audio",
            callbackQueue: audioQueue.sampleHandlerQueue,
            onBuffer: { [adapter] timedBuffer in
                adapter.receive(timedBuffer.buffer)
            },
            onFailure: { [adapter] error in
                adapter.fail(error)
            }
        )

        activeCapture = ActiveCapture(
            generation: generation,
            tap: tap,
            adapter: adapter
        )

        do {
            try await tap.start()
            try ensureStartCanContinue(generation: generation)
        } catch {
            let startError = error
            adapter.deactivate()
            if lifecycle.activeGeneration == generation {
                try? await stopCaptureAndWait()
            }
            throw startError
        }
    }

    /// capture 停止の完了を待ち、要求停止に伴う失敗通知は行わない。
    package func stopCaptureAndWait() async throws {
        guard let request = try lifecycle.requestStop() else { return }
        let generation: UInt64
        switch request {
        case let .wait(waitingGeneration):
            try await waitForCompletion(generation: waitingGeneration)
            return
        case let .begin(startedGeneration):
            generation = startedGeneration
        }

        guard let capture = activeCapture, capture.generation == generation else {
            finishCapture(generation: generation, result: .success(()))
            return
        }

        capture.adapter.deactivate()
        await capture.tap.stop()
        await drainAudioCallbacks(for: capture.adapter)
        let result: Result<Void, Error> = capture.tap.captureFailure.map { .failure($0) } ?? .success(())
        finishCapture(generation: generation, result: result)
        try result.get()
    }

    private func streamDidStop(generation: UInt64, error: Error?) async {
        guard let capture = activeCapture,
              capture.generation == generation,
              let shouldReport = lifecycle.beginDelegateCompletion(generation: generation)
        else { return }

        capture.adapter.deactivate()
        await capture.tap.stop()
        await drainAudioCallbacks(for: capture.adapter)
        let failure = capture.tap.captureFailure ?? error
        let result: Result<Void, Error> = failure.map { .failure($0) } ?? .success(())
        finishCapture(generation: generation, result: result)
        if shouldReport {
            onStreamStopped(failure)
        }
    }

    private func waitForCompletion(generation: UInt64) async throws {
        let result = await withCheckedContinuation { continuation in
            completionWaiters[generation, default: []].append(continuation)
        }
        try result.get()
    }

    private func finishCapture(generation: UInt64, result: Result<Void, Error>) {
        if activeCapture?.generation == generation {
            activeCapture = nil
        }
        lifecycle.finishCompletion(generation: generation, result: result)
        let waiters = completionWaiters.removeValue(forKey: generation) ?? []
        waiters.forEach { $0.resume(returning: result) }
    }

    private func drainAudioCallbacks(for adapter: SystemAudioTapAdapter) async {
        await audioQueue.drain {
            adapter.finishDeactivationOnAudioQueue()
        }
    }

    private func ensureStartCanContinue(generation: UInt64) throws {
        guard lifecycle.canContinueStart(generation: generation) else {
            throw CancellationError()
        }
    }
}

/// Confines format conversion state to the serial sample-handler queue;
/// a small lock only closes admission from lifecycle methods running on other executors.
private final class SystemAudioTapAdapter: @unchecked Sendable {
    package typealias StopHandler = @Sendable (UInt64, Error?) -> Void

    private let generation: UInt64
    private let targetFormat: AVAudioFormat
    private let onAudioBuffer: SystemAudioCaptureManager.AudioBufferHandler
    private let onStopped: StopHandler
    private let sampleAdmission = SystemAudioSampleAdmission()
    private var sourceFormat: AVAudioFormat?
    private var converter: AVAudioConverter?

    package init(
        generation: UInt64,
        targetFormat: AVAudioFormat,
        onAudioBuffer: @escaping SystemAudioCaptureManager.AudioBufferHandler,
        onStopped: @escaping StopHandler
    ) {
        self.generation = generation
        self.targetFormat = targetFormat
        self.onAudioBuffer = onAudioBuffer
        self.onStopped = onStopped
    }

    package func deactivate() {
        sampleAdmission.deactivate()
    }

    /// Called only by the serial sample-handler queue after all earlier callbacks drained.
    package func finishDeactivationOnAudioQueue() {
        sourceFormat = nil
        converter = nil
    }

    package func receive(_ inputBuffer: AVAudioPCMBuffer) {
        sampleAdmission.performIfAccepting {
            guard let outputBuffer = convertedBuffer(from: inputBuffer) else { return }
            onAudioBuffer(outputBuffer)
        }
    }

    package func fail(_ error: Error) {
        deactivate()
        onStopped(generation, error)
    }

    private func convertedBuffer(from inputBuffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if inputBuffer.format == targetFormat {
            return inputBuffer
        }
        if sourceFormat != inputBuffer.format {
            sourceFormat = inputBuffer.format
            converter = AudioConverter.makeConverter(from: inputBuffer.format, to: targetFormat)
            converter?.sampleRateConverterQuality = AVAudioQuality.medium.rawValue
        }
        guard let converter else { return nil }
        return AudioConverter.convert(inputBuffer, to: targetFormat, using: converter)
    }
}
