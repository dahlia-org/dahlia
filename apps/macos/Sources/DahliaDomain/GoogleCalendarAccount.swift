import Foundation

package struct GoogleCalendarAccount: Codable, Equatable, Sendable {
    package init(id: String, displayName: String, email: String) { self.id = id
        self.displayName = displayName
        self.email = email
    }

    package let id: String
    package let displayName: String
    package let email: String
}
