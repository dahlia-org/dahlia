@testable import DahliaUI

#if canImport(Testing)
    import Testing

    @MainActor
    struct PermissionGuideTests {
        @Test
        func refreshReadsEveryPermissionStatus() {
            let provider = StubAppPermissionProvider(statuses: [
                .systemAudio: .requiresReview,
                .screenRecording: .granted,
                .microphone: .denied,
                .calendar: .restricted,
            ])
            let model = PermissionGuideModel(provider: provider, settingsOpener: StubSystemSettingsOpener())

            model.refresh()

            #expect(model.status(for: .systemAudio) == .requiresReview)
            #expect(model.status(for: .screenRecording) == .granted)
            #expect(model.status(for: .microphone) == .denied)
            #expect(model.status(for: .calendar) == .restricted)
            #expect(provider.statusRequests == AppPermission.allCases + AppPermission.allCases)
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

            #expect(provider.status(for: .screenRecording) == .requiresReview)
            #expect(await provider.request(.screenRecording) == .denied)
            #expect(provider.status(for: .screenRecording) == .denied)
        }

        @Test
        func systemAudioStatusFollowsTCCPreflight() async {
            #expect(SystemAudioPermissionPreflight.status(fromPreflightResult: 0) == .granted)
            #expect(SystemAudioPermissionPreflight.status(fromPreflightResult: 1) == .denied)
            #expect(SystemAudioPermissionPreflight.status(fromPreflightResult: 2) == .notDetermined)

            let provider = SystemAppPermissionProvider(preflightSystemAudio: { .granted })
            #expect(provider.status(for: .systemAudio) == .granted)
            #expect(await provider.request(.systemAudio) == .granted)
        }

        @Test
        func resolvedPermissionOpensSystemSettings() async {
            let provider = StubAppPermissionProvider(statuses: [.calendar: .denied])
            let opener = StubSystemSettingsOpener()
            let model = PermissionGuideModel(provider: provider, settingsOpener: opener)
            model.refresh()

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
            return requestedStatuses[permission] ?? .denied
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
