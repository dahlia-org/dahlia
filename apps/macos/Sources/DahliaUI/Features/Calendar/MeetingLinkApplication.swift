package struct MeetingLinkApplication: Hashable, Identifiable, Sendable {
    package let bundleIdentifier: String
    package let displayName: String

    package var id: String { bundleIdentifier }

    package init(bundleIdentifier: String, displayName: String) {
        self.bundleIdentifier = bundleIdentifier
        self.displayName = displayName
    }
}
