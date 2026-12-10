import DahliaFoundation
@testable import DahliaCapture

#if canImport(Testing)
    import os
    import Testing

    struct DefaultAudioCaptureSessionFactoryTests {
        @Test
        func microphonePermissionRequiresOnlyMicrophone() async throws {
            let requests = OSAllocatedUnfairLock(initialState: [String]())
            let factory = DefaultAudioCaptureSessionFactory(
                requestMicrophonePermission: {
                    requests.withLock { $0.append("microphone") }
                    return true
                },
                requestSystemAudioPermission: {
                    requests.withLock { $0.append("systemAudio") }
                    return true
                }
            )

            try await factory.requestPermission(for: .microphone)

            #expect(requests.withLock { $0 } == ["microphone"])
        }

        @Test
        func microphoneDenialThrowsMicrophonePermissionDenied() async {
            let systemRequestCount = OSAllocatedUnfairLock(initialState: 0)
            let factory = DefaultAudioCaptureSessionFactory(
                requestMicrophonePermission: { false },
                requestSystemAudioPermission: {
                    systemRequestCount.withLock { $0 += 1 }
                    return true
                }
            )

            await #expect(throws: AudioCaptureError.self) {
                try await factory.requestPermission(for: .microphone)
            }
            #expect(systemRequestCount.withLock { $0 } == 0)
        }

        @Test
        func systemAudioDenialThrowsSystemAudioPermissionDenied() async {
            let factory = DefaultAudioCaptureSessionFactory(
                requestMicrophonePermission: { true },
                requestSystemAudioPermission: { false }
            )

            await #expect(throws: SystemAudioCaptureError.systemAudioPermissionDenied) {
                try await factory.requestPermission(for: .system)
            }
        }
    }
#endif
