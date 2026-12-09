import DahliaFoundation
import Foundation
import SwiftUI

package extension EnvironmentValues {
    /// Set once by the meeting list, so each row reads the setting without its own UserDefaults observer.
    @Entry var meetingSidebarRowStyle = MeetingSidebarRowStyle.standard
}

package enum MeetingSidebarRowStyle: String, CaseIterable, Identifiable, Sendable {
    case standard
    case compact

    package var id: Self { self }

    package static func resolved(rawValue: String) -> Self {
        Self(rawValue: rawValue) ?? .standard
    }

    package var label: String {
        switch self {
        case .standard: L10n.standard
        case .compact: L10n.compact
        }
    }
}
