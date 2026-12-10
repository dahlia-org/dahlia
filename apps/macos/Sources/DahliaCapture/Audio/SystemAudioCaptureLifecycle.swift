import DahliaFoundation

/// Generation-based lifecycle state for CoreAudio Process Tap system-audio capture.
///
/// The actor owner uses this value to reject stale start and delegate completions.
package struct SystemAudioCaptureLifecycle: Sendable {
    package enum StopRequest: Equatable, Sendable {
        case begin(generation: UInt64)
        case wait(generation: UInt64)
    }

    private(set) var activeGeneration: UInt64?
    private(set) var isStopRequested = false
    private(set) var isCompletionInProgress = false
    private var nextGeneration: UInt64 = 0
    private var completedResult: Result<Void, Error>?

    package mutating func beginStart() -> UInt64? {
        guard activeGeneration == nil else { return nil }
        completedResult = nil
        nextGeneration &+= 1
        activeGeneration = nextGeneration
        isStopRequested = false
        isCompletionInProgress = false
        return nextGeneration
    }

    package func canContinueStart(generation: UInt64) -> Bool {
        activeGeneration == generation && !isStopRequested && !isCompletionInProgress
    }

    package mutating func requestStop() throws -> StopRequest? {
        guard let activeGeneration else {
            try completedResult?.get()
            return nil
        }
        if isCompletionInProgress {
            return .wait(generation: activeGeneration)
        }
        isStopRequested = true
        isCompletionInProgress = true
        return .begin(generation: activeGeneration)
    }

    /// Claims completion ownership for an unexpected delegate callback.
    /// Returns whether the callback should be reported to the session owner.
    package mutating func beginDelegateCompletion(generation: UInt64) -> Bool? {
        guard activeGeneration == generation, !isCompletionInProgress else { return nil }
        isCompletionInProgress = true
        return !isStopRequested
    }

    package mutating func abandonStart(generation: UInt64) {
        guard activeGeneration == generation, !isCompletionInProgress else { return }
        clearActiveCapture()
    }

    package mutating func finishCompletion(generation: UInt64, result: Result<Void, Error> = .success(())) {
        guard activeGeneration == generation, isCompletionInProgress else { return }
        // Native resources can be gone before the owner receives the queued failure notification.
        completedResult = result
        clearActiveCapture()
    }

    private mutating func clearActiveCapture() {
        activeGeneration = nil
        isStopRequested = false
        isCompletionInProgress = false
    }
}
