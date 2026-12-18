@preconcurrency import AVFoundation
import CoreGraphics
@preconcurrency import EventKit
import Foundation

@MainActor
package protocol AppPermissionProviding {
    func status(for permission: AppPermission) async -> AppPermissionStatus
    func request(_ permission: AppPermission) async -> AppPermissionStatus
}

@MainActor
package protocol CalendarPermissionRequesting {
    func requestFullAccess() async
}

@MainActor
package final class EventKitCalendarPermissionRequester: CalendarPermissionRequesting {
    private let eventStore = EKEventStore()

    package func requestFullAccess() async {
        _ = try? await eventStore.requestFullAccessToEvents()
    }
}

@MainActor
package final class SystemAppPermissionProvider: AppPermissionProviding {
    private let calendarPermissionRequester: any CalendarPermissionRequesting
    private let preflightSystemAudio: @Sendable () -> AppPermissionStatus
    private let preflightScreenCapture: @Sendable () -> Bool
    private let requestScreenCapture: () -> Bool
    private var screenCaptureDeniedInSession = false
    private var screenCaptureGeneration = 0

    package init(
        calendarPermissionRequester: any CalendarPermissionRequesting = EventKitCalendarPermissionRequester(),
        preflightSystemAudio: @escaping @Sendable () -> AppPermissionStatus = SystemAudioPermissionPreflight.readStatus,
        preflightScreenCapture: @escaping @Sendable () -> Bool = CGPreflightScreenCaptureAccess,
        requestScreenCapture: @escaping () -> Bool = CGRequestScreenCaptureAccess
    ) {
        self.calendarPermissionRequester = calendarPermissionRequester
        self.preflightSystemAudio = preflightSystemAudio
        self.preflightScreenCapture = preflightScreenCapture
        self.requestScreenCapture = requestScreenCapture
    }

    package func status(for permission: AppPermission) async -> AppPermissionStatus {
        switch permission {
        case .systemAudio:
            await Self.read(preflightSystemAudio)
        case .screenRecording:
            await screenCaptureStatus()
        case .microphone:
            await Self.microphoneStatus()
        case .calendar:
            await Self.calendarStatus()
        }
    }

    package func request(_ permission: AppPermission) async -> AppPermissionStatus {
        switch permission {
        case .systemAudio:
            return await Self.read(preflightSystemAudio)
        case .screenRecording:
            let granted = requestScreenCapture()
            screenCaptureGeneration += 1
            screenCaptureDeniedInSession = !granted
            return granted ? .granted : .denied
        case .microphone:
            if await Self.microphoneStatus() == .notDetermined {
                _ = await AVCaptureDevice.requestAccess(for: .audio)
            }
            return await Self.microphoneStatus()
        case .calendar:
            if await Self.calendarStatus() == .notDetermined {
                await calendarPermissionRequester.requestFullAccess()
            }
            return await Self.calendarStatus()
        }
    }

    @concurrent
    private static func read<T: Sendable>(_ preflight: @Sendable () -> T) async -> T {
        preflight()
    }

    private func screenCaptureStatus() async -> AppPermissionStatus {
        screenCaptureGeneration += 1
        let generation = screenCaptureGeneration
        if await Self.read(preflightScreenCapture) {
            guard generation == screenCaptureGeneration, !Task.isCancelled else { return .granted }
            screenCaptureDeniedInSession = false
            return .granted
        }
        // CoreGraphics exposes only a Boolean preflight result, so a false value
        // cannot reliably distinguish an initial request from a previous denial.
        return screenCaptureDeniedInSession ? .denied : .requiresReview
    }

    @concurrent
    private static func microphoneStatus() async -> AppPermissionStatus {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .notDetermined:
            .notDetermined
        case .authorized:
            .granted
        case .denied:
            .denied
        case .restricted:
            .restricted
        @unknown default:
            .restricted
        }
    }

    @concurrent
    private static func calendarStatus() async -> AppPermissionStatus {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .notDetermined:
            .notDetermined
        case .fullAccess:
            .granted
        case .denied, .writeOnly:
            .denied
        case .restricted:
            .restricted
        @unknown default:
            .restricted
        }
    }
}

/// Reads the TCC AudioCapture status without prompting. macOS has no public API for it, so this uses
/// TCC's `TCCAccessPreflight` SPI and falls back to `.requiresReview` when the symbol is unavailable.
enum SystemAudioPermissionPreflight {
    private typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int

    static func readStatus() -> AppPermissionStatus {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW) else {
            return .requiresReview
        }
        defer { dlclose(handle) }
        guard let symbol = dlsym(handle, "TCCAccessPreflight") else {
            return .requiresReview
        }
        return status(fromPreflightResult: unsafeBitCast(symbol, to: Preflight.self)("kTCCServiceAudioCapture" as CFString, nil))
    }

    static func status(fromPreflightResult result: Int) -> AppPermissionStatus {
        switch result {
        case 0: .granted
        case 1: .denied
        default: .notDetermined
        }
    }
}
