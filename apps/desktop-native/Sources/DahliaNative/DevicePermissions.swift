import AVFoundation
import CoreGraphics
import EventKit

struct DevicePermissions: Encodable {
    let microphone: AppPermissionStatus
    let systemAudio: AppPermissionStatus
    let screen: AppPermissionStatus
    let calendar: AppPermissionStatus

    static func read(request: String?) async throws -> Self {
        switch request {
        case "microphone":
            if DeviceAccess.microphone() == .notDetermined {
                _ = await AVCaptureDevice.requestAccess(for: .audio)
            }
        case "calendar":
            if DeviceAccess.calendar() == .notDetermined {
                _ = try await EKEventStore().requestFullAccessToEvents()
            }
        case nil: break
        default: throw NativeError("Unsupported permission request")
        }
        return Self(
            microphone: DeviceAccess.microphone(),
            systemAudio: SystemAudioPermissionPreflight.readStatus(),
            screen: CGPreflightScreenCaptureAccess() ? .granted : .requiresReview,
            calendar: DeviceAccess.calendar()
        )
    }
}
