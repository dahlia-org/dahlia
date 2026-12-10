import DahliaFoundation

package enum AppPermission: CaseIterable, Hashable, Identifiable {
    case systemAudio
    case microphone
    case screenRecording
    case calendar

    package var id: Self { self }

    package var title: String {
        switch self {
        case .systemAudio:
            L10n.systemAudioPermission
        case .microphone:
            L10n.microphonePermission
        case .screenRecording:
            L10n.screenRecordingPermission
        case .calendar:
            L10n.calendarPermission
        }
    }

    package var description: String {
        switch self {
        case .systemAudio:
            L10n.systemAudioPermissionDescription
        case .microphone:
            L10n.microphonePermissionDescription
        case .screenRecording:
            L10n.screenRecordingPermissionDescription
        case .calendar:
            L10n.calendarPermissionDescription
        }
    }

    package var systemImage: String {
        switch self {
        case .systemAudio:
            "speaker.wave.2"
        case .microphone:
            "mic"
        case .screenRecording:
            "rectangle.dashed.badge.record"
        case .calendar:
            "calendar"
        }
    }

    package var footer: String? {
        switch self {
        case .systemAudio:
            L10n.systemAudioPermissionFooter
        case .microphone:
            nil
        case .screenRecording:
            L10n.screenRecordingPermissionFooter
        case .calendar:
            L10n.calendarPermissionFooter
        }
    }

    /// macOS does not provide a non-intrusive API to prompt for System Audio Recording outside capture start,
    /// so the Permissions screen routes directly to System Settings.
    package var opensSystemSettingsDirectly: Bool {
        self == .systemAudio
    }
}

package enum AppPermissionStatus: Equatable, Sendable {
    case notDetermined
    case requiresReview
    case granted
    case denied
    case restricted

    package var label: String {
        switch self {
        case .notDetermined:
            L10n.permissionNotDetermined
        case .requiresReview:
            L10n.permissionRequiresReview
        case .granted:
            L10n.permissionGranted
        case .denied:
            L10n.permissionDenied
        case .restricted:
            L10n.permissionRestricted
        }
    }

    package var systemImage: String {
        switch self {
        case .notDetermined:
            "questionmark.circle"
        case .requiresReview:
            "eye.circle"
        case .granted:
            "checkmark.circle.fill"
        case .denied:
            "exclamationmark.triangle.fill"
        case .restricted:
            "lock.fill"
        }
    }
}

package extension AppPermission {
    func guidance(for status: AppPermissionStatus) -> String? {
        switch status {
        case .notDetermined, .granted:
            nil
        case .requiresReview:
            switch self {
            case .systemAudio:
                L10n.systemAudioPermissionReviewGuidance
            case .screenRecording:
                L10n.screenCapturePermissionReviewGuidance
            case .microphone, .calendar:
                nil
            }
        case .denied:
            switch self {
            case .systemAudio:
                L10n.systemAudioPermissionDeniedGuidance
            case .screenRecording:
                L10n.screenCapturePermissionDeniedGuidance
            case .microphone:
                L10n.microphonePermissionDeniedGuidance
            case .calendar:
                L10n.calendarPermissionDeniedGuidance
            }
        case .restricted:
            L10n.permissionRestrictedGuidance
        }
    }
}
