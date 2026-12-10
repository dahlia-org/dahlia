@preconcurrency import AVFoundation
import CoreAudio
@preconcurrency import CoreMedia
import DahliaFoundation
import os
@testable import DahliaCapture

#if canImport(Testing)
    import Testing

    struct CoreAudioCaptureUtilitiesTests {
        @Test
        func bypassKeepsReferenceTapOwnedUntilCaptureStopFinishes() async throws {
            let manager = CoreAudioMicrophoneManager()
            let tap = CoreAudioSystemAudioTap(
                name: "Test",
                callbackQueue: DispatchQueue(label: "com.dahlia.tests.bypass-reference"),
                onBuffer: { _ in },
                onFailure: { _ in }
            )
            manager.lifecycleState.withLock { $0.systemAudioTap = tap }

            manager.disableSystemAudioCapture()
            let retainedTap = manager.lifecycleState.withLock { $0.systemAudioTap }
            #expect(retainedTap === tap)

            try await manager.stopCaptureAndWait()
            let stoppedState = manager.lifecycleState.withLock { $0 }
            #expect(stoppedState.requestedStop)
            #expect(stoppedState.systemAudioTap == nil)
            try await manager.stopCaptureAndWait()
        }

        @Test
        func stoppedMicrophoneStartCannotPublishANewReferenceTap() {
            let unit = CoreAudioMicrophoneInputUnit(
                audioQueue: DispatchQueue(label: "com.dahlia.tests.reference-attachment"),
                onBuffer: { _ in },
                onFailure: { _ in }
            )
            let tap = CoreAudioSystemAudioTap(
                name: "Test",
                callbackQueue: DispatchQueue(label: "com.dahlia.tests.reference-attachment.tap"),
                onBuffer: { _ in },
                onFailure: { _ in }
            )
            var state = CoreAudioMicrophoneManager.LifecycleState()
            let attachedWithoutInput = state.attachSystemAudioTap(tap, to: unit)
            #expect(!attachedWithoutInput)
            state.inputUnit = unit
            let attachedToCurrentInput = state.attachSystemAudioTap(tap, to: unit)
            #expect(attachedToCurrentInput)

            state.systemAudioTap = nil
            state.requestedStop = true
            let attachedAfterStop = state.attachSystemAudioTap(tap, to: unit)
            #expect(!attachedAfterStop)
            #expect(state.systemAudioTap == nil)

            state.requestedStop = false
            state.inputUnit = nil
            let attachedAfterDetach = state.attachSystemAudioTap(tap, to: unit)
            #expect(!attachedAfterDetach)
            #expect(state.systemAudioTap == nil)
        }

        @Test
        func tapFailureUsesSampleQueueAndIsIncludedInDrain() async {
            let queue = SystemAudioCallbackQueue(label: "com.dahlia.tests.tap-failure")
            let events = OSAllocatedUnfairLock(initialState: [String]())
            let tap = CoreAudioSystemAudioTap(
                name: "Test",
                callbackQueue: queue.sampleHandlerQueue,
                onBuffer: { _ in },
                onFailure: { _ in
                    dispatchPrecondition(condition: .onQueue(queue.sampleHandlerQueue))
                    events.withLock { $0.append("failure") }
                }
            )

            queue.sampleHandlerQueue.suspend()
            queue.sampleHandlerQueue.async {
                events.withLock { $0.append("sample") }
            }
            tap.reportFailure(SystemAudioCaptureError.ioStartFailed(-1))
            let deliveredBeforeResume = events.withLock(\.self)
            #expect(deliveredBeforeResume.isEmpty)
            queue.sampleHandlerQueue.resume()

            await queue.drain {}
            let deliveredAfterDrain = events.withLock(\.self)
            #expect(deliveredAfterDrain == ["sample", "failure"])
            await tap.stop()
        }

        @Test(arguments: [AVAudioChannelCount(1), AVAudioChannelCount(2)])
        func tapAdapterRejectsFormatTransitionsBeforeDecodingOldOrNewBuffers(channels: AVAudioChannelCount) throws {
            let received = OSAllocatedUnfairLock(initialState: [HostTimedAudioBuffer]())
            let failures = OSAllocatedUnfairLock(initialState: 0)
            let initialFormat = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2))
            let changedFormat = try #require(AVAudioFormat(standardFormatWithSampleRate: 16000, channels: channels))
            let currentFormat = OSAllocatedUnfairLock(initialState: initialFormat)
            let adapter = CoreAudioTapSampleAdapter(
                expectedFormat: initialFormat,
                formatProvider: { currentFormat.withLock(\.self) },
                onBuffer: { audio in received.withLock { $0.append(audio) } },
                onFailure: { _ in failures.withLock { $0 += 1 } }
            )
            let oldBuffer = try #require(AVAudioPCMBuffer(pcmFormat: initialFormat, frameCapacity: 480))
            oldBuffer.frameLength = 480
            adapter.receive(from: oldBuffer.audioBufferList, presentationTimeStamp: .zero, receivedHostTime: .zero)
            currentFormat.withLock { $0 = changedFormat }
            // Neither an old callback waiting on the queue nor a new-rate buffer may be decoded after transition.
            adapter.receive(from: oldBuffer.audioBufferList, presentationTimeStamp: .zero, receivedHostTime: .zero)
            let newBuffer = try #require(AVAudioPCMBuffer(pcmFormat: changedFormat, frameCapacity: 160))
            newBuffer.frameLength = 160
            adapter.receive(from: newBuffer.audioBufferList, presentationTimeStamp: .zero, receivedHostTime: .zero)
            #expect(received.withLock { $0.count } == 1)
            #expect(failures.withLock(\.self) == 2)
        }

        @Test(arguments: [false, true])
        func tapFormatReadOrCopyFailureSurfacesInsteadOfDroppingAudio(failQuery: Bool) throws {
            let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1))
            let sourceFormat = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2))
            let failures = OSAllocatedUnfairLock(initialState: 0)
            let adapter = CoreAudioTapSampleAdapter(
                expectedFormat: format,
                formatProvider: {
                    if failQuery { throw AudioCaptureError.invalidHardwareFormat }
                    return format
                },
                onBuffer: { _ in Issue.record("Decoded audio without a known format") },
                onFailure: { _ in failures.withLock { $0 += 1 } }
            )
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: 4))
            buffer.frameLength = 4
            adapter.receive(from: buffer.audioBufferList, presentationTimeStamp: .zero, receivedHostTime: .zero)
            #expect(failures.withLock(\.self) == 1)
        }

        @Test
        func outputSwitchFailsOnceAfterEarlierSamplesWithoutRestartingTheTimeline() async {
            let queue = SystemAudioCallbackQueue(label: "com.dahlia.tests.output-switch")
            let events = OSAllocatedUnfairLock(initialState: [String]())
            let tap = CoreAudioSystemAudioTap(
                name: "Test",
                callbackQueue: queue.sampleHandlerQueue,
                onBuffer: { _ in Issue.record("Output switch must not restart capture") },
                onFailure: { error in
                    dispatchPrecondition(condition: .onQueue(queue.sampleHandlerQueue))
                    #expect(error as? SystemAudioCaptureError == .outputDeviceChanged)
                    #expect(error.localizedDescription == L10n.systemAudioCaptureInterrupted)
                    events.withLock { $0.append("failure") }
                }
            )
            queue.sampleHandlerQueue.suspend()
            queue.sampleHandlerQueue.async { events.withLock { $0.append("earlier sample") } }
            tap.handleDefaultOutputDeviceChanged()
            tap.handleDefaultOutputDeviceChanged()
            queue.sampleHandlerQueue.resume()
            await queue.drain {}
            #expect(events.withLock(\.self) == ["earlier sample", "failure"])
            await tap.stop()
        }

        @Test
        func tapRetainsTheFirstFailureThroughRequestedStopAndDrainedNotification() async {
            let queue = SystemAudioCallbackQueue(label: "com.dahlia.tests.tap-stop-failure")
            let notifications = OSAllocatedUnfairLock(initialState: 0)
            let tap = CoreAudioSystemAudioTap(
                name: "Test", callbackQueue: queue.sampleHandlerQueue,
                onBuffer: { _ in }, onFailure: { _ in notifications.withLock { $0 += 1 } }
            )
            queue.sampleHandlerQueue.suspend()
            tap.reportFailure(SystemAudioCaptureError.outputDeviceChanged)
            tap.reportFailure(AudioCaptureError.invalidHardwareFormat)
            await tap.stop()
            #expect(notifications.withLock(\.self) == 0)
            #expect(tap.captureFailure as? SystemAudioCaptureError == .outputDeviceChanged)
            queue.sampleHandlerQueue.resume()
            await queue.drain {}
            #expect(notifications.withLock(\.self) == 1)
            #expect(tap.captureFailure as? SystemAudioCaptureError == .outputDeviceChanged)
        }

        @Test
        func aggregateDeviceDescriptionCreatesPrivateTapOnlyAggregate() throws {
            let description = CoreAudioSystemAudioTap.aggregateDeviceDescription(
                name: "Dahlia System Audio",
                aggregateUID: "agg-uid",
                tapUID: "tap-uid"
            )

            #expect(description[kAudioAggregateDeviceNameKey] as? String == "Dahlia System Audio")
            #expect(description[kAudioAggregateDeviceUIDKey] as? String == "agg-uid")
            #expect(description[kAudioAggregateDeviceIsPrivateKey] as? Bool == true)
            #expect(description[kAudioAggregateDeviceIsStackedKey] as? Bool == false)
            #expect(description[kAudioAggregateDeviceTapAutoStartKey] as? Bool == true)
            #expect(description[kAudioAggregateDeviceSubDeviceListKey] == nil)

            let taps = try #require(description[kAudioAggregateDeviceTapListKey] as? [[String: Any]])
            #expect(taps.count == 1)
            #expect(taps[0][kAudioSubTapUIDKey] as? String == "tap-uid")
            #expect(taps[0][kAudioSubTapDriftCompensationKey] as? Bool == true)
        }

        @Test
        func timeStampUsesHostTimeWhenValidAndFallsBackOtherwise() {
            let fallback = CMTime(seconds: 42.5, preferredTimescale: 1_000_000)

            var validTimeStamp = AudioTimeStamp()
            validTimeStamp.mFlags = .hostTimeValid
            validTimeStamp.mHostTime = AudioGetCurrentHostTime()
            let resolvedValid = CoreAudioTimeStamp.presentationTime(
                from: validTimeStamp,
                fallbackHostTime: fallback
            )
            #expect(resolvedValid == CMClockMakeHostTimeFromSystemUnits(validTimeStamp.mHostTime))

            var invalidTimeStamp = AudioTimeStamp()
            invalidTimeStamp.mFlags = []
            invalidTimeStamp.mHostTime = 12345
            let resolvedInvalid = CoreAudioTimeStamp.presentationTime(
                from: invalidTimeStamp,
                fallbackHostTime: fallback
            )
            #expect(resolvedInvalid == fallback)
        }

        @Test
        func clientFloatFormatPreservesHardwareSampleRateAndChannelCount() throws {
            let hardwareASBD = AudioStreamBasicDescription(
                mSampleRate: 44100,
                mFormatID: kAudioFormatLinearPCM,
                mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
                mBytesPerPacket: 8,
                mFramesPerPacket: 1,
                mBytesPerFrame: 8,
                mChannelsPerFrame: 4,
                mBitsPerChannel: 16,
                mReserved: 0
            )

            let clientASBD = CoreAudioPCMFormat.makeClientFloatFormat(matching: hardwareASBD)

            #expect(clientASBD.mSampleRate == 44100)
            #expect(clientASBD.mChannelsPerFrame == 4)
            #expect(clientASBD.mBitsPerChannel == 32)
            #expect(clientASBD.mFormatFlags == (kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved))

            let format = try #require(CoreAudioPCMFormat.makeFormat(from: clientASBD))
            #expect(format.sampleRate == 44100)
            #expect(format.channelCount == 4)
            #expect(!format.isInterleaved)
        }

        @Test
        func copiesInterleavedAndNonInterleavedPCMBufferLists() throws {
            let stereoFormat = try #require(AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: 48000,
                channels: 2,
                interleaved: false
            ))
            let source = try #require(AVAudioPCMBuffer(pcmFormat: stereoFormat, frameCapacity: 4))
            source.frameLength = 4
            let left = try #require(source.floatChannelData?[0])
            let right = try #require(source.floatChannelData?[1])
            for index in 0 ..< 4 {
                left[index] = Float(index + 1) * 0.1
                right[index] = Float(index + 1) * -0.2
            }

            let copied = try #require(CoreAudioPCMBufferCopy.makePCMBuffer(
                from: source.audioBufferList,
                format: stereoFormat
            ))
            #expect(copied.frameLength == 4)
            let copiedLeft = try #require(copied.floatChannelData?[0])
            let copiedRight = try #require(copied.floatChannelData?[1])
            for index in 0 ..< 4 {
                #expect(abs(copiedLeft[index] - left[index]) < 0.0001)
                #expect(abs(copiedRight[index] - right[index]) < 0.0001)
            }

            let interleavedFormat = try #require(AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: 48000,
                channels: 2,
                interleaved: true
            ))
            let interleavedSource = try #require(AVAudioPCMBuffer(pcmFormat: interleavedFormat, frameCapacity: 3))
            interleavedSource.frameLength = 3
            let interleavedData = try #require(interleavedSource.mutableAudioBufferList.pointee.mBuffers.mData?
                .assumingMemoryBound(to: Float.self))
            let expected: [Float] = [0.1, -0.1, 0.2, -0.2, 0.3, -0.3]
            for (index, sample) in expected.enumerated() {
                interleavedData[index] = sample
            }

            let interleavedCopied = try #require(CoreAudioPCMBufferCopy.makePCMBuffer(
                from: interleavedSource.audioBufferList,
                format: interleavedFormat
            ))
            #expect(interleavedCopied.frameLength == 3)
            let copiedInterleavedData = try #require(interleavedCopied.audioBufferList.pointee.mBuffers.mData?
                .assumingMemoryBound(to: Float.self))
            for (index, sample) in expected.enumerated() {
                #expect(abs(copiedInterleavedData[index] - sample) < 0.0001)
            }
        }
    }
#endif
