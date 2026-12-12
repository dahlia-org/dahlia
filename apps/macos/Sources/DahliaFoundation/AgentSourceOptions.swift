import Foundation

/// A Source's per-service choices. A missing value narrows nothing.
package struct AgentSourceOptions: Codable, Equatable, Sendable {
    package enum SlackScope: String, Codable, CaseIterable, Sendable {
        case mentions, joined, all
    }

    /// Mail: only mail with the user in To or Cc, not mail through a list or group.
    package var addressedOnly: Bool?
    /// Mail: sender domains, lowercased and without `@`. A sender matches its domain or a subdomain of it.
    package var allowedDomains: [String]?
    package var slackScope: SlackScope?
    /// Slack channel names without `#`.
    package var includeChannels: [String]?
    package var excludeChannels: [String]?
    /// Calendar: the weekly check's time (`HH:mm`) and its weekday (1 is Sunday, as `Calendar`).
    package var weeklyAt: String?
    package var weekday: Int?
    /// Calendar: only meetings the user accepted, organizes, or has alone.
    package var acceptedOnly: Bool?
    /// Dahlia meetings: signals from a recording session on this Mac.
    package var meetingStarted: Bool?
    package var meetingEnded: Bool?
    package var waitForTranscript: Bool?

    package init(
        addressedOnly: Bool? = nil,
        allowedDomains: [String]? = nil,
        slackScope: SlackScope? = nil,
        includeChannels: [String]? = nil,
        excludeChannels: [String]? = nil,
        weeklyAt: String? = nil,
        weekday: Int? = nil,
        acceptedOnly: Bool? = nil,
        meetingStarted: Bool? = nil,
        meetingEnded: Bool? = nil
    ) {
        self.addressedOnly = addressedOnly
        self.allowedDomains = allowedDomains
        self.slackScope = slackScope
        self.includeChannels = includeChannels
        self.excludeChannels = excludeChannels
        self.weeklyAt = weeklyAt
        self.weekday = weekday
        self.acceptedOnly = acceptedOnly
        self.meetingStarted = meetingStarted
        self.meetingEnded = meetingEnded
    }
}
