import DahliaFoundation

@MainActor
package protocol MeetingLinkOpenSettingsProviding: AnyObject {
    var defaultMeetingLinkOpenTarget: MeetingLinkOpenTarget { get }
    func meetingLinkOpenTarget(for service: MeetingLinkService) -> MeetingLinkOpenTarget
}

extension AppSettings: MeetingLinkOpenSettingsProviding {
    package var defaultMeetingLinkOpenTarget: MeetingLinkOpenTarget {
        get { values.defaultMeetingLinkOpenTarget }
        set { values.defaultMeetingLinkOpenTarget = newValue }
    }

    package func meetingLinkOpenTarget(for service: MeetingLinkService) -> MeetingLinkOpenTarget {
        values.meetingLinkOpenTarget(for: service)
    }
}
