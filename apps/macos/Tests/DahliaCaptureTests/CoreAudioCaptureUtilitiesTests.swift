@preconcurrency import AVFoundation
import CoreAudio
@preconcurrency import CoreMedia
import os
@testable import DahliaCapture

#if canImport(Testing)
    import Testing

    struct CoreAudioCaptureUtilitiesTests {
        @Test
        func bypassKeepsReferenceTapOwnedUntilCaptureStopFinishes() async {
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

            await manager.stopCaptureAndWait()
            let stoppedState = manager.lifecycleState.withLock { $0 }
            #expect(stoppedState.requestedStop)
            #expect(stoppedState.systemAudioTap == nil)
            await manager.stopCaptureAndWait()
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

        @Test
        func tapAdapterUsesUpdatedRateAndChannelLayoutWithoutDeviceChange() throws {
            let received = OSAllocatedUnfairLock(initialState: [HostTimedAudioBuffer]())
            let initialFormat = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2))
            let adapter = CoreAudioTapSampleAdapter(format: initialFormat) { audio in
                received.withLock { $0.append(audio) }
            }

            for (rate, channels) in [(48000.0, AVAudioChannelCount(2)), (16000.0, 1), (48000.0, 2)] {
                let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels))
                let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: UInt32(rate / 100)))
                buffer.frameLength = buffer.frameCapacity
                for channel in 0 ..< Int(channels) {
                    let data = try #require(buffer.floatChannelData?[channel])
                    data.initialize(repeating: 0.25, count: Int(buffer.frameLength))
                }
                adapter.updateFormat(format)
                adapter.receive(
                    from: buffer.audioBufferList,
                    presentationTimeStamp: CMTime(seconds: 10, preferredTimescale: 48000),
                    receivedHostTime: CMTime(seconds: 11, preferredTimescale: 48000)
                )
            }

            let output = received.withLock(\.self)
            #expect(output.map(\.buffer.format.sampleRate) == [48000, 16000, 48000])
            #expect(output.map(\.buffer.format.channelCount) == [2, 1, 2])
            for audio in output {
                #expect(abs((audio.endPresentationTimeStamp - audio.presentationTimeStamp).seconds - 0.01) < 0.00001)
                #expect(audio.receivedHostTime.seconds == 11)
                #expect(audio.buffer.floatChannelData?[0][0] == 0.25)
            }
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
