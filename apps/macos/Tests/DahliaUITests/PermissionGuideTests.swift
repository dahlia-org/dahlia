@testable import DahliaUI
import Foundation

#if canImport(Testing)
    import AppKit
    import SwiftUI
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
            let provider = StubAppPermissionProvider(statuses: [.systemAudio: .notDetermined])
            let opener = StubSystemSettingsOpener()
            let model = PermissionGuideModel(provider: provider, settingsOpener: opener)

            await model.performPrimaryAction(for: .systemAudio)

            #expect(provider.permissionRequests.isEmpty)
            #expect(opener.openedPermissions == [.systemAudio])
            #expect(model.guidedPermission == .systemAudio)
            #expect(await model.checkGuide(.systemAudio) == .wait)
            provider.statuses[.systemAudio] = .granted
            #expect(await model.checkGuide(.systemAudio) == .returnToDahlia)
            #expect(model.status(for: .systemAudio) == .granted)
            #expect(provider.statusRequests == [.systemAudio, .systemAudio])
        }

        @Test(arguments: [AppPermissionStatus.granted, .restricted])
        func reviewingAccessDoesNotPromptForAGrant(status: AppPermissionStatus) async {
            let provider = StubAppPermissionProvider(statuses: [.microphone: status])
            let model = PermissionGuideModel(provider: provider, settingsOpener: StubSystemSettingsOpener())
            await model.refresh()
            await model.performPrimaryAction(for: .microphone)
            #expect(model.guidedPermission == nil)
        }

        @Test(arguments: [false, true])
        func openingSettingsDuringInitialRefreshDoesNotReclaimFocus(refreshFinishesFirst: Bool) async throws {
            let provider = PendingSystemAudioProvider()
            let model = PermissionGuideModel(provider: provider, settingsOpener: StubSystemSettingsOpener())
            var started = provider.started.makeAsyncIterator()
            let refresh = Task { await model.refresh() }
            await started.next()
            model.openSystemSettings(for: .systemAudio)
            let check = Task { await model.checkGuide(.systemAudio) }
            await started.next()
            try #require(provider.pending.count == 2)
            if refreshFinishesFirst {
                provider.pending.removeFirst().resume(returning: .granted)
                await refresh.value
            }
            provider.pending.removeLast().resume(returning: .granted)
            #expect(await check.value == .dismiss)
            if !refreshFinishesFirst {
                provider.pending.removeFirst().resume(returning: .denied)
                await refresh.value
            }
            #expect(model.status(for: .systemAudio) == .granted)
        }

        @Test
        func dismissedGuideIgnoresPendingGrant() async throws {
            let provider = PendingSystemAudioProvider()
            let model = PermissionGuideModel(provider: provider, settingsOpener: StubSystemSettingsOpener())
            model.openSystemSettings(for: .systemAudio)
            var started = provider.started.makeAsyncIterator()
            let check = Task { await model.checkGuide(.systemAudio) }
            await started.next()
            model.guidedPermission = nil
            try #require(provider.pending.count == 1)
            let pending = provider.pending.removeLast()
            pending.resume(returning: .granted)
            #expect(await check.value == .dismiss)
            #expect(model.status(for: .systemAudio) == .requiresReview)
        }

        @Test
        func liftedPermissionKeepsItsPlace() {
            let content = Text("Dahlia").frame(width: 400, height: 60)
            let card = NSHostingView(rootView: content.permissionCard())
            let placeholder = NSHostingView(rootView: content.permissionCard(isLifted: true))
            #expect(card.fittingSize == placeholder.fittingSize)
        }

        @Test
        func guideDoesNotActivateDahliaAndSizesToItsContent() {
            _ = NSApplication.shared
            let audio = PermissionGuidePanel.makePanel(.systemAudio) {}
            let microphone = PermissionGuidePanel.makePanel(.microphone) {}
            #expect(audio.styleMask.contains(.nonactivatingPanel))
            #expect(!audio.hidesOnDeactivate)
            #expect(audio.frame.height > microphone.frame.height)
            #expect(microphone.frame.height > 0)
        }

        @Test
        func guideMovesFromSelectedRowUnlessMotionIsReduced() {
            let target = CGRect(x: 120, y: 70, width: 410, height: 124)
            let source = CGPoint(x: 750, y: 600)
            let start = PermissionGuidePanel.revealOrigin(source: source, target: target, reduceMotion: false)
            #expect(start.x + target.width / 2 == source.x)
            #expect(start.y + target.height / 2 > source.y)
            #expect(PermissionGuidePanel.revealOrigin(source: source, target: target, reduceMotion: true) == target.origin)
        }

        @Test
        func guideFitsOnSecondaryScreenAtBottomEdge() {
            let screen = CGRect(x: -1440, y: 100, width: 1440, height: 900)
            let window = CGRect(x: -640, y: 100, width: 720, height: 800)
            let size = CGSize(width: 410, height: 130)
            let origin = PermissionGuidePanel.origin(window: window, visible: screen, size: size)
            #expect(screen.contains(CGRect(origin: origin, size: size)))
            #expect(!window.intersects(CGRect(origin: origin, size: size)))
            let raised = window.offsetBy(dx: -100, dy: 200)
            let below = PermissionGuidePanel.origin(window: raised, visible: screen, size: size)
            #expect(below.y + size.height < raised.minY)
        }

        @Test
        func screenPromptCanOpenSettingsWithoutASecondLaunch() async {
            let provider = StubAppPermissionProvider(requestedStatuses: [.screenRecording: .denied])
            let opener = StubSystemSettingsOpener()
            let model = PermissionGuideModel(provider: provider, settingsOpener: opener)
            await model.performPrimaryAction(for: .screenRecording)
            #expect(model.guidedPermission == .screenRecording)
            #expect(opener.openedPermissions.isEmpty)
        }

        @Test
        func screenCaptureDenialSurvivesStatusRefreshInTheSameSession() async {
            let provider = SystemAppPermissionProvider(
                preflightScreenCapture: {
                    #expect(!Thread.isMainThread)
                    return false
                },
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
            #expect(model.guidedPermission == nil)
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
