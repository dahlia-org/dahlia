import DahliaDomain
import DahliaFoundation
import SwiftUI

/// The apps that open meeting links from the calendar, notifications, and meetings, for the open account.
package struct MeetingLinkSettingsView: View {
    @Environment(AppSettings.self) private var settings
    @State private var catalog = MeetingLinkApplicationCatalog.empty
    @State private var isLoading = true

    package var body: some View {
        Form {
            Section {
                MeetingLinkTargetPicker(
                    title: L10n.allMeetingLinks,
                    selection: Bindable(settings).defaultMeetingLinkOpenTargetRawValue,
                    applications: catalog.globalApplications,
                    allowsGlobalInheritance: false,
                    isLoading: isLoading
                )

                if isLoading {
                    ProgressView(L10n.loadingMeetingLinkApplications)
                        .controlSize(.small)
                }
            } header: {
                Text(L10n.meetingLinkApplications)
                    .font(.dahliaSectionHeader)
            } footer: {
                Text(L10n.meetingLinkApplicationsDescription)
            }

            Section {
                MeetingLinkTargetPicker(
                    title: MeetingLinkService.googleMeet.displayName,
                    selection: Bindable(settings).googleMeetMeetingLinkOpenTargetRawValue,
                    applications: catalog.applications(for: .googleMeet),
                    allowsGlobalInheritance: true,
                    isLoading: isLoading
                )
                MeetingLinkTargetPicker(
                    title: MeetingLinkService.zoom.displayName,
                    selection: Bindable(settings).zoomMeetingLinkOpenTargetRawValue,
                    applications: catalog.applications(for: .zoom),
                    allowsGlobalInheritance: true,
                    isLoading: isLoading
                )
                MeetingLinkTargetPicker(
                    title: MeetingLinkService.teams.displayName,
                    selection: Bindable(settings).teamsMeetingLinkOpenTargetRawValue,
                    applications: catalog.applications(for: .teams),
                    allowsGlobalInheritance: true,
                    isLoading: isLoading
                )
                MeetingLinkTargetPicker(
                    title: MeetingLinkService.slack.displayName,
                    selection: Bindable(settings).slackMeetingLinkOpenTargetRawValue,
                    applications: catalog.applications(for: .slack),
                    allowsGlobalInheritance: true,
                    isLoading: isLoading
                )
            } header: {
                Text(L10n.meetingLinkServiceOverrides)
                    .font(.dahliaSectionHeader)
            } footer: {
                Text(L10n.meetingLinkServiceOverridesDescription)
            }
        }
        .formStyle(.grouped)
        .font(.dahliaBody)
        .task {
            settings.values.normalizeMeetingLinkOpenTargets()
            catalog = await MeetingLinkApplicationCatalog.load()
            isLoading = false
        }
    }
}
