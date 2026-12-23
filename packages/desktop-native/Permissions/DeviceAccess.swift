import AVFoundation
import EventKit

package enum AppPermissionStatus: String, Encodable, Sendable {
    case notDetermined
    case requiresReview
    case granted
    case denied
    case restricted
}

enum DeviceAccess {
    static func microphone(_ status: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .audio)) -> AppPermissionStatus {
        switch status {
        case .notDetermined: .notDetermined
        case .authorized: .granted
        case .denied: .denied
        case .restricted: .restricted
        @unknown default: .restricted
        }
    }

    static func calendar(_ status: EKAuthorizationStatus = EKEventStore.authorizationStatus(for: .event)) -> AppPermissionStatus {
        switch status {
        case .notDetermined: .notDetermined
        case .fullAccess: .granted
        case .denied, .writeOnly: .denied
        case .restricted: .restricted
        @unknown default: .restricted
        }
    }
}
