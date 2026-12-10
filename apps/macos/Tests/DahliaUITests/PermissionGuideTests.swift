@testable import DahliaUI
import Foundation

#if canImport(Testing)
    import Testing

    @MainActor
    struct PermissionGuideTests {
        @Test
        func refreshReadsEveryPermissionStatus() async {
            let provider = StubAppPermissionProvider(statuses: [
                .systemAudio: .requiresReview,
                .screenRecording: .granted,
                .microphone: .denied,
                .calendar: .restricted,
            ])
            let model = PermissionGuideModel(provider: provider, settingsOpener: StubSystemSettingsOpener())

            #expect(provider.statusRequests.isEmpty)
            #expect(model.status(for: .systemAudio) == .requiresReview)
            await model.refresh()

            #expect(model.status(for: .systemAudio) == .requiresReview)
            #expect(model.status(for: .screenRecording) == .granted)
            #expect(model.status(for: .microphone) == .denied)
            #expect(model.status(for: .calendar) == .restricted)
            #expect(Set(provider.statusRequests) == Set(AppPermission.allCases))
            #expect(provider.statusRequests.count == AppPermission.allCases.count)
        }

        @Test
        func notDeterminedPermissionRequestsAccess() async {
            let provider = StubAppPermissionProvider(
                statuses: [.microphone: .notDetermined],
                requestedStatuses: [.microphone: .granted]
            )
            let opener = StubSystemSettingsOpener()
            let model = PermissionGuideModel(provider: provider, settingsOpener: opener)

            await model.performPrimaryAction(for: .microphone)

            #expect(provider.permissionRequests == [.microphone])
            #expect(opener.openedPermissions.isEmpty)
            #expect(model.status(for: .microphone) == .granted)
        }

        @Test
        func systemAudioOpensSystemSettingsDirectlyWithoutPrompting() async {
            let provider = StubAppPermissionProvider(statuses: [.systemAudio: .requiresReview])
            let opener = StubSystemSettingsOpener()
            let model = PermissionGuideModel(provider: provider, settingsOpener: opener)

            await model.performPrimaryAction(for: .systemAudio)

            #expect(provider.permissionRequests.isEmpty)
            #expect(opener.openedPermissions == [.systemAudio])
        }

        @Test
        func screenCaptureDenialSurvivesStatusRefreshInTheSameSession() async {
            let provider = SystemAppPermissionProvider(
                preflightScreenCapture: { false },
                requestScreenCapture: { false }
            )

            #expect(await provider.status(for: .screenRecording) == .requiresReview)
            #expect(await provider.request(.screenRecording) == .denied)
            #expect(await provider.status(for: .screenRecording) == .denied)
        }

        @Test
        func systemAudioStatusFollowsTCCPreflight() async {
            #expect(SystemAudioPermissionPreflight.status(fromPreflightResult: 0) == .granted)
            #expect(SystemAudioPermissionPreflight.status(fromPreflightResult: 1) == .denied)
            #expect(SystemAudioPermissionPreflight.status(fromPreflightResult: 2) == .notDetermined)

            let provider = SystemAppPermissionProvider(preflightSystemAudio: {
                #expect(!Thread.isMainThread)
                return .granted
            })
            #expect(await provider.status(for: .systemAudio) == .granted)
            #expect(await provider.request(.systemAudio) == .granted)
        }

        @Test(arguments: [false, true])
        func suspendedRefreshCannotPublishAfterReplacementOrCancellation(cancel: Bool) async throws {
            let provider = PendingSystemAudioProvider()
            let model = PermissionGuideModel(provider: provider, settingsOpener: StubSystemSettingsOpener())
            var started = provider.started.makeAsyncIterator()
            let oldRefresh = Task { await model.refresh() }
            await started.next()

            // MainActor stays available while the permission read is pending.
            #expect(model.status(for: .systemAudio) == .requiresReview)
            #expect(model.status(for: .microphone) == .granted)
            #expect(model.status(for: .screenRecording) == .granted)
            #expect(model.status(for: .calendar) == .granted)
            if cancel {
                oldRefresh.cancel()
            } else {
                let newRefresh = Task { await model.refresh() }
                await started.next()
                try #require(provider.pending.count == 2)
                provider.pending.removeLast().resume(returning: .granted)
                await newRefresh.value
            }

            try #require(provider.pending.count == 1)
            provider.pending.removeFirst().resume(returning: .denied)
            await oldRefresh.value

            #expect(model.status(for: .systemAudio) == (cancel ? .requiresReview : .granted))
        }

        @Test
        func pendingRefreshCannotReplaceAPermissionRequest() async throws {
            let provider = PendingSystemAudioProvider(microphoneStatus: .notDetermined)
            let model = PermissionGuideModel(provider: provider, settingsOpener: StubSystemSettingsOpener())
            var started = provider.started.makeAsyncIterator()
            let refresh = Task { await model.refresh() }
            await started.next()

            let request = Task { await model.performPrimaryAction(for: .microphone) }
            await started.next()
            try #require(provider.pending.count == 2)
            provider.pending.removeLast().resume(returning: .granted)
            await request.value
            try #require(provider.pending.count == 1)
            provider.pending.removeFirst().resume(returning: .denied)
            await refresh.value

            #expect(model.status(for: .microphone) == .granted)
            #expect(model.status(for: .systemAudio) == .granted)
        }

        @Test
        func resolvedPermissionOpensSystemSettings() async {
            let provider = StubAppPermissionProvider(statuses: [.calendar: .denied])
            let opener = StubSystemSettingsOpener()
            let model = PermissionGuideModel(provider: provider, settingsOpener: opener)
            await model.refresh()

            await model.performPrimaryAction(for: .calendar)

            #expect(provider.permissionRequests.isEmpty)
            #expect(opener.openedPermissions == [.calendar])
        }

        @Test
        func failedSettingsOpenIsVisibleToTheView() {
            let opener = StubSystemSettingsOpener(result: false)
            let model = PermissionGuideModel(
                provider: StubAppPermissionProvider(),
                settingsOpener: opener
            )

            model.openSystemSettings(for: .screenRecording)

            #expect(model.settingsOpenFailed)
        }

        @Test
        func systemSettingsRoutesIncludeSpecificAndFallbackURLs() {
            let expectedAnchors: [AppPermission: String] = [
                .systemAudio: "Privacy_AudioCapture",
                .screenRecording: "Privacy_ScreenCapture",
                .microphone: "Privacy_Microphone",
                .calendar: "Privacy_Calendars",
            ]

            for (permission, expectedAnchor) in expectedAnchors {
                let urls = SystemSettingsOpener.urls(for: permission)
                #expect(urls.count >= 2)
                #expect(urls[0].absoluteString.contains(expectedAnchor))
                #expect(urls.last?.absoluteString == "x-apple.systempreferences:com.apple.preference.security")
            }
        }

        @Test
        func soundInputSettingsRoutesIncludeSpecificAndFallbackURLs() throws {
            let urls = SystemSettingsOpener.soundInputURLs

            #expect(urls.count == 2)
            #expect(try #require(urls.first).absoluteString.hasSuffix("?input"))
            #expect(try #require(urls.last).absoluteString ==
                "x-apple.systempreferences:com.apple.Sound-Settings.extension")
        }
    }

    @MainActor
    private final class PendingSystemAudioProvider: AppPermissionProviding {
        let started: AsyncStream<Void>
        private let events: AsyncStream<Void>.Continuation
        var pending: [CheckedContinuation<AppPermissionStatus, Never>] = []
        private var microphoneStatus: AppPermissionStatus

        init(microphoneStatus: AppPermissionStatus = .granted) {
            (started, events) = AsyncStream.makeStream()
            self.microphoneStatus = microphoneStatus
        }

        func status(for permission: AppPermission) async -> AppPermissionStatus {
            if permission == .microphone { return microphoneStatus }
            guard permission == .systemAudio else { return .granted }
            return await withCheckedContinuation {
                pending.append($0)
                events.yield(())
            }
        }

        func request(_ permission: AppPermission) async -> AppPermissionStatus {
            if permission == .microphone { microphoneStatus = .granted }
            return .granted
        }
    }

    @MainActor
    private final class StubAppPermissionProvider: AppPermissionProviding {
        var statuses: [AppPermission: AppPermissionStatus]
        var requestedStatuses: [AppPermission: AppPermissionStatus]
        private(set) var statusRequests: [AppPermission] = []
        private(set) var permissionRequests: [AppPermission] = []

        init(
            statuses: [AppPermission: AppPermissionStatus] = [:],
            requestedStatuses: [AppPermission: AppPermissionStatus] = [:]
        ) {
            self.statuses = statuses
            self.requestedStatuses = requestedStatuses
        }

        func status(for permission: AppPermission) -> AppPermissionStatus {
            statusRequests.append(permission)
            return statuses[permission] ?? .notDetermined
        }

        func request(_ permission: AppPermission) async -> AppPermissionStatus {
            permissionRequests.append(permission)
            let result = requestedStatuses[permission] ?? .denied
            statuses[permission] = result
            return result
        }
    }

    @MainActor
    private final class StubSystemSettingsOpener: SystemSettingsOpening {
        private let result: Bool
        private(set) var openedPermissions: [AppPermission] = []

        init(result: Bool = true) {
            self.result = result
        }

        func openSettings(for permission: AppPermission) -> Bool {
            openedPermissions.append(permission)
            return result
        }
    }
#endif
