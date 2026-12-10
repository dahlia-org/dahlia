import AudioToolbox
@preconcurrency import AVFoundation
import CoreMedia
import Foundation
import os
@testable import DahliaCapture

#if canImport(Testing)
    import Testing

    struct MicrophoneRenderFailureTests {
        @Test(arguments: [false, true])
        func stalledHandoffFailsOnceAtBufferOrByteLimit(exhaustBytes: Bool) async throws {
            let queue = SystemAudioCallbackQueue(label: "com.dahlia.tests.microphone-backlog")
            let admission = SystemAudioSampleAdmission()
            let events = OSAllocatedUnfairLock(initialState: [String]())
            let delivery = MicrophoneSampleDelivery(
                admission: admission,
                audioQueue: queue.sampleHandlerQueue,
                onBuffer: { _ in events.withLock { $0.append("sample") } },
                onFailure: { status in
                    dispatchPrecondition(condition: .onQueue(queue.sampleHandlerQueue))
                    #expect(status == kAudioUnitErr_TooManyFramesToProcess)
                    events.withLock { $0.append("failure") }
                }
            )
            let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1))
            let frames = exhaustBytes ? AVAudioFrameCount(MicrophoneSampleDelivery.maximumPendingBytes / 4) : 1
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
            buffer.frameLength = frames
            let timed = HostTimedAudioBuffer(buffer: buffer, presentationTimeStamp: .zero, receivedHostTime: .zero)
            let acceptedCount = exhaustBytes ? 1 : MicrophoneSampleDelivery.maximumPendingBuffers

            queue.sampleHandlerQueue.suspend()
            for _ in 0 ..< acceptedCount {
                delivery.submit(timed)
            }
            delivery.submit(timed)
            delivery.submit(timed)
            var acceptedAfterOverflow = false
            admission.performIfAccepting { acceptedAfterOverflow = true }
            #expect(!acceptedAfterOverflow)
            queue.sampleHandlerQueue.resume()
            await queue.drain {}
            #expect(events.withLock(\.self) == Array(repeating: "sample", count: acceptedCount) + ["failure"])
        }

        @Test
        func completedHandoffReleasesItsBudgetAndDrainsAcceptedSamplesAfterStop() async throws {
            let queue = SystemAudioCallbackQueue(label: "com.dahlia.tests.microphone-budget")
            let admission = SystemAudioSampleAdmission()
            let count = OSAllocatedUnfairLock(initialState: 0)
            let delivery = MicrophoneSampleDelivery(
                admission: admission,
                audioQueue: queue.sampleHandlerQueue,
                onBuffer: { _ in count.withLock { $0 += 1 } },
                onFailure: { _ in Issue.record("Budget was not released") }
            )
            let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1))
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1))
            buffer.frameLength = 1
            let timed = HostTimedAudioBuffer(buffer: buffer, presentationTimeStamp: .zero, receivedHostTime: .zero)
            for _ in 0 ..< 2 {
                for _ in 0 ..< MicrophoneSampleDelivery.maximumPendingBuffers {
                    admission.performIfAccepting { delivery.submit(timed) }
                }
                await queue.drain {}
            }
            queue.sampleHandlerQueue.suspend()
            admission.performIfAccepting { delivery.submit(timed) }
            admission.deactivate()
            admission.performIfAccepting { delivery.submit(timed) }
            queue.sampleHandlerQueue.resume()
            await queue.drain {}
            #expect(count.withLock(\.self) == MicrophoneSampleDelivery.maximumPendingBuffers * 2 + 1)
        }

        @Test(arguments: [kAudioUnitErr_CannotDoInCurrentContext, kAudio_MemFullError])
        func firstLostCallbackReportsOnceDespiteInterveningSuccess(_ status: OSStatus) async {
            let queue = SystemAudioCallbackQueue(label: "com.dahlia.tests.microphone-render-failure")
            let admission = SystemAudioSampleAdmission()
            let events = OSAllocatedUnfairLock(initialState: [OSStatus]())
            let reporter = MicrophoneSampleDelivery(
                admission: admission,
                audioQueue: queue.sampleHandlerQueue,
                onBuffer: { _ in },
                onFailure: { failure in
                    dispatchPrecondition(condition: .onQueue(queue.sampleHandlerQueue))
                    events.withLock { $0.append(failure) }
                }
            )

            reporter.fail(noErr)
            var acceptsSuccessfulInput = false
            admission.performIfAccepting { acceptsSuccessfulInput = true }
            #expect(acceptsSuccessfulInput)
            queue.sampleHandlerQueue.async {
                events.withLock { $0.append(noErr) }
            }

            admission.performIfAccepting { reporter.fail(status) }
            reporter.fail(noErr)
            reporter.fail(status)
            reporter.fail(kAudio_ParamError)
            var acceptsInputAfterLoss = false
            admission.performIfAccepting { acceptsInputAfterLoss = true }
            #expect(!acceptsInputAfterLoss)

            await queue.drain {}
            let delivered = events.withLock(\.self)
            #expect(delivered == [noErr, status])
        }
    }
#endif
