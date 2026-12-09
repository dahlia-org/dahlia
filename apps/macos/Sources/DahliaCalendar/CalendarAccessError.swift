import Foundation

package struct CalendarAccessError: Error, LocalizedError, Equatable {
    package let message: String
    package init(message: String) { self.message = message }
    package var errorDescription: String? { message }
}
