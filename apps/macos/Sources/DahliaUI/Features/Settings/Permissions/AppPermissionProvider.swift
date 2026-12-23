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

    package init(
        calendarPermissionRequester: any CalendarPermissionRequesting = EventKitCalendarPermissionRequester(),
        preflightSystemAudio: @escaping @Sendable () -> AppPermissionStatus = SystemAudioPermissionPreflight.readStatus,
        preflightScreenCapture: @escaping @Sendable () -> Bool = CGPreflightScreenCaptureAccess
    ) {
        self.calendarPermissionRequester = calendarPermissionRequester
        self.preflightSystemAudio = preflightSystemAudio
        self.preflightScreenCapture = preflightScreenCapture
    }

    package func status(for permission: AppPermission) async -> AppPermissionStatus {
        switch permission {
        case .systemAudio:
            await Self.read(preflightSystemAudio)
        case .screenRecording:
            await Self.read(preflightScreenCapture) ? .granted : .denied
        case .microphone:
            await Self.microphoneStatus()
        case .calendar:
            await Self.calendarStatus()
        }
    }

    package func request(_ permission: AppPermission) async -> AppPermissionStatus {
        switch permission {
        case .systemAudio, .screenRecording:
            return await status(for: permission)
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

    @concurrent
    private static func microphoneStatus() async -> AppPermissionStatus {
        DeviceAccess.microphone()
    }

    @concurrent
    private static func calendarStatus() async -> AppPermissionStatus {
        DeviceAccess.calendar()
    }
}
