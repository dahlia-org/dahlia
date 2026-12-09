import DahliaFoundation
import SwiftUI

package enum GoogleOAuthDisclosure: String, Identifiable {
    case calendar
    case drive

    package nonisolated static let privacyPolicyURL = URL(string: "https://dahlia-ai.org/privacy/")!
    package nonisolated static let japanesePrivacyPolicyURL = URL(string: "https://dahlia-ai.org/ja/privacy/")!

    package nonisolated static func privacyPolicyURL(for locale: Locale) -> URL {
        locale.language.languageCode?.identifier == "ja" ? japanesePrivacyPolicyURL : privacyPolicyURL
    }

    package var id: String { rawValue }

    package var title: String { self == .drive ? L10n.googleDriveOAuthDisclosureTitle : L10n.googleCalendarOAuthDisclosureTitle }

    package var overview: String { self == .drive ? L10n.googleDriveOAuthDisclosureOverview : L10n.googleCalendarOAuthDisclosureOverview }

    package var accessedData: String { self == .drive ? L10n.googleDriveOAuthDisclosureAccess : L10n.googleCalendarOAuthDisclosureAccess }

    package var useAndStorage: String {
        self == .drive ? L10n.googleDriveOAuthDisclosureUseAndStorage : L10n.googleCalendarOAuthDisclosureUseAndStorage
    }

    package var externalSharing: String {
        self == .drive ? L10n.googleDriveOAuthDisclosureExternalSharing : L10n.googleCalendarOAuthDisclosureExternalSharing
    }

    package var deletion: String { self == .drive ? L10n.googleDriveOAuthDisclosureDeletion : L10n.googleCalendarOAuthDisclosureDeletion }
}

package struct GoogleOAuthConsentState {
    package var pendingDisclosure: GoogleOAuthDisclosure?
    private var isConsentGranted = false

    package mutating func request(_ disclosure: GoogleOAuthDisclosure) {
        pendingDisclosure = disclosure
        isConsentGranted = false
    }

    package mutating func grantConsent() {
        isConsentGranted = true
    }

    package mutating func consumeConsent() -> Bool {
        defer { isConsentGranted = false }
        return isConsentGranted
    }
}

package struct GoogleOAuthConsentSheet: View {
    package let disclosure: GoogleOAuthDisclosure
    package var onClose: (() -> Void)?
    package let onConsent: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(AppSettings.self) private var settings

    private func close() {
        if let onClose { onClose() } else { dismiss() }
    }

    package var body: some View {
        VStack(spacing: 0) {
            DahliaSheetHeader(title: disclosure.title)

            Form {
                Section {
                    Text(disclosure.overview)
                }

                Section {
                    Text(disclosure.accessedData)
                } header: {
                    Text(L10n.googleOAuthDisclosureDataAccess)
                        .font(.dahliaSectionHeader)
                }

                Section {
                    Text(disclosure.useAndStorage)
                } header: {
                    Text(L10n.googleOAuthDisclosureUseAndStorage)
                        .font(.dahliaSectionHeader)
                }

                Section {
                    Text(disclosure.externalSharing)
                } header: {
                    Text(L10n.googleOAuthDisclosureExternalSharing)
                        .font(.dahliaSectionHeader)
                }

                Section {
                    Text(disclosure.deletion)
                    Link(
                        L10n.viewPrivacyPolicy,
                        destination: GoogleOAuthDisclosure.privacyPolicyURL(for: settings.appLanguage.locale)
                    )
                } header: {
                    Text(L10n.googleOAuthDisclosureManageAndDelete)
                        .font(.dahliaSectionHeader)
                }
            }
            .formStyle(.grouped)
            .font(.dahliaBody)

            DahliaSheetActionBar {
                Button(L10n.cancel) {
                    close()
                }
                .keyboardShortcut(.cancelAction)
                Button(L10n.continueToGoogle) {
                    onConsent()
                    close()
                }
                .buttonStyle(.dahlia(.primary))
                .keyboardShortcut(.defaultAction)
            }
        }
        .dahliaSimpleWindowStyle()
    }

}
