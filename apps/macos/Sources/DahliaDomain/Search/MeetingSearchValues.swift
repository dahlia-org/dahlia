import Foundation

package struct MeetingSearchCriteria: Equatable, Hashable, Sendable {
    package var text: String
    package var projectIDs: Set<UUID>
    package var tagIDs: Set<Int64>
    package var startDate: Date?
    package var endDate: Date?

    package init(
        text: String = "",
        projectIDs: Set<UUID> = [],
        tagIDs: Set<Int64> = [],
        startDate: Date? = nil,
        endDate: Date? = nil
    ) {
        self.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        self.projectIDs = projectIDs
        self.tagIDs = tagIDs
        self.startDate = startDate
        self.endDate = endDate
    }

    package var isEmpty: Bool {
        text.isEmpty && projectIDs.isEmpty && tagIDs.isEmpty && startDate == nil && endDate == nil
    }

    package var identity: String {
        let components = [
            text,
            projectIDs.map(\.uuidString).sorted().joined(separator: ","),
            tagIDs.sorted().map(String.init).joined(separator: ","),
            startDate.map { String($0.timeIntervalSince1970) } ?? "",
            endDate.map { String($0.timeIntervalSince1970) } ?? "",
        ]
        return components
            .map { "\($0.utf8.count):\($0)" }
            .joined()
    }
}

package struct MeetingSearchMatchContext: Equatable, Hashable, Sendable {
    package enum Kind: Equatable, Hashable, Sendable {
        case title
        case description
        case summary
        case calendar
        case tag
        case project
    }

    package let kind: Kind
    package let text: String
    package let colorHex: String?

    package init(
        kind: Kind,
        text: String,
        colorHex: String? = nil
    ) {
        self.kind = kind
        self.text = text
        self.colorHex = colorHex
    }
}
