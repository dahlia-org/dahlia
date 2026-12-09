import DahliaFoundation
import SwiftUI

/// Mac-wide language, notification, audio input, and data protection preferences. How the app looks is in `AppearanceSettingsView`.
package struct GeneralSettingsView: View {
    @Environment(AppSettings.self) private var settings

    package var body: some View {
        Form {
            Section {
                AppLanguageSelectionRow()
            } header: {
                Text(L10n.appLanguages)
                    .font(.dahliaSectionHeader)
            } footer: {
                Text(L10n.appLanguagesDescription)
            }

            Section {
                Toggle(isOn: Bindable(settings).meetingDetectionEnabled) {
                    Text(L10n.meetingNotifications)
                    Text(L10n.meetingNotificationsDescription)
                }
                .toggleStyle(.dahliaSwitch)

                Picker(selection: Bindable(settings).meetingNotificationPresentation) {
                    ForEach(MeetingNotificationPresentation.allCases) { presentation in
                        Text(presentation.displayName)
                            .font(.dahliaBody)
                            .tag(presentation)
                    }
                } label: {
                    Text(L10n.notificationPresentation)
                    Text(L10n.notificationPresentationDescription)
                }
                .disabled(!settings.meetingDetectionEnabled)

                LabeledContent {
                    VStack(alignment: .leading) {
                        Toggle(
                            L10n.microphoneActivityNotification,
                            isOn: Bindable(settings).microphoneMeetingNotificationsEnabled
                        )
                        .toggleStyle(.dahliaCheckbox)

                        Toggle(
                            L10n.calendarEventNotification,
                            isOn: Bindable(settings).calendarEventMeetingNotificationsEnabled
                        )
                        .toggleStyle(.dahliaCheckbox)
                    }
                } label: {
                    Text(L10n.notificationConditions)
                    Text(L10n.notificationConditionsDescription)
                }
                .disabled(!settings.meetingDetectionEnabled)
            } header: {
                Text(L10n.notifications)
                    .font(.dahliaSectionHeader)
            } footer: {
                VStack(alignment: .leading) {
                    Text(L10n.notificationSettingsDescription)
                    if !settings.meetingDetectionEnabled {
                        Text(L10n.enableMeetingNotificationsToChooseConditions)
                    }
                }
            }

            Section {
                Toggle(isOn: Bindable(settings).forceEchoCancellationForExternalMicrophone) {
                    Text(L10n.externalMicrophoneEchoCancellation)
                    Text(L10n.externalMicrophoneEchoCancellationDescription)
                }
                .toggleStyle(.dahliaSwitch)
                Text(L10n.builtInMicrophoneEchoCancellationDescription).foregroundStyle(.secondary)
            } header: {
                Text(L10n.audioInput)
                    .font(.dahliaSectionHeader)
            }

            DataProtectionPreferencesView()

            Section {
                Toggle(isOn: Bindable(settings).artifactsBetaEnabled) {
                    Text(L10n.artifactsBeta)
                    Text(L10n.artifactsBetaDescription)
                }
                .toggleStyle(.dahliaSwitch)
            } header: {
                Text(L10n.betaFeatures)
                    .font(.dahliaSectionHeader)
            }
        }
        .formStyle(.grouped)
        .font(.dahliaBody)
    }
}
