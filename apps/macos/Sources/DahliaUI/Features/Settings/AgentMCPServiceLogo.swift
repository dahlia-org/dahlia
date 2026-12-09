import DahliaAI
import DahliaFoundation
import SwiftUI

package enum AgentMCPServiceLogo {
    /// The service's brand logo by keyword; services with no brand of their own show a symbol.
    @MainActor package static func image(for service: String, resources: ResourceLocator) -> Image {
        let name = service.lowercased()
        let logos = [
            ("slack", "IntegrationSlack"), ("gmail", "IntegrationGmail"), ("drive", "IntegrationGoogleDrive"),
            ("github", "IntegrationGitHub"), ("atlassian", "IntegrationAtlassian"), ("jira", "IntegrationAtlassian"),
            ("confluence", "IntegrationAtlassian"), ("calendar", "IntegrationGoogleCalendar"),
            ("microsoft", "IntegrationMicrosoft365"), ("genie", "IntegrationGenie"),
            ("omnigent", "IntegrationOmnigent"), ("sql", "IntegrationDBSQL"),
        ]
        if let logo = logos.first(where: { name.contains($0.0) }), let image = resources.image(forResource: logo.1) {
            // The GitHub mark is black, so it takes the text color to show in dark mode.
            return Image(nsImage: image).renderingMode(logo.1 == "IntegrationGitHub" ? .template : .original)
        }
        if name.contains("search") { return Image(systemName: "magnifyingglass") }
        if name.contains("sandbox") { return Image(systemName: "apple.terminal") }
        return Image(systemName: "puzzlepiece.extension")
    }
}
