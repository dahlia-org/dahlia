import DahliaFoundation
import Foundation

package struct ChatMeetingReference: Identifiable, Equatable {
    package let id: UUID
    package let name: String
    package let recordingStartedAt: Date

    package static func suggestions(
        from references: [Self],
        excluding selectedIDs: [UUID],
        query: String
    ) -> [Self] {
        let excluded = Set(selectedIDs)
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return references
            .filter { reference in
                !excluded.contains(reference.id)
                    && (trimmedQuery.isEmpty || reference.name.localizedStandardContains(trimmedQuery))
            }
            .sorted { lhs, rhs in
                if lhs.recordingStartedAt == rhs.recordingStartedAt {
                    return lhs.id.uuidString < rhs.id.uuidString
                }
                return lhs.recordingStartedAt > rhs.recordingStartedAt
            }
    }

    package static func serializedText(referenceIDs: [UUID], draft: String) -> String {
        let references = referenceIDs.map { "meeting:\(TypeID.encode($0, as: .meeting))" }
        let text = [draft.nilIfBlank].compactMap(\.self)
        let components = draft.hasPrefix("/") ? text + references : references + text
        return components.joined(separator: " ")
    }

    package static func meetingIDs(in text: String) -> [UUID] {
        tokens(in: text).compactMap(meetingID(from:))
    }

    package static func previewContent(in text: String) -> (referenceIDs: [UUID], instruction: String) {
        var referenceIDs: [UUID] = []
        var instruction = ""
        var index = text.startIndex
        var removedReference = false
        var lastWordWasReference = false

        while index < text.endIndex {
            let separatorEnd = text[index...].firstIndex(where: { !$0.isWhitespace }) ?? text.endIndex
            let separator = text[index ..< separatorEnd]
            guard separatorEnd < text.endIndex else {
                if !lastWordWasReference {
                    instruction.append(contentsOf: separator)
                }
                break
            }

            let wordEnd = text[separatorEnd...].firstIndex(where: \Character.isWhitespace) ?? text.endIndex
            let word = String(text[separatorEnd ..< wordEnd])
            if let meetingID = meetingID(from: word) {
                referenceIDs.append(meetingID)
                removedReference = true
                lastWordWasReference = true
            } else {
                if !instruction.isEmpty || !removedReference {
                    instruction.append(contentsOf: separator)
                } else if separator.count > 1 {
                    instruction.append(contentsOf: separator.dropFirst())
                }
                instruction.append(word)
                lastWordWasReference = false
            }
            index = wordEnd
        }

        return (referenceIDs, instruction)
    }

    package static func displayText(
        for text: String,
        namesByID: [UUID: String],
        unavailableName: String = L10n.meetingUnavailable
    ) -> String {
        guard text.range(of: meetingTokenPrefix, options: .caseInsensitive) != nil else { return text }
        var result = ""
        var searchStart = text.startIndex

        while let prefixRange = text.range(
            of: meetingTokenPrefix,
            options: .caseInsensitive,
            range: searchStart ..< text.endIndex
        ) {
            result.append(contentsOf: text[searchStart ..< prefixRange.lowerBound])
            let idLength = text[prefixRange.upperBound...].hasPrefix("mtg_") ? 30 : 36
            guard let idEnd = text.index(
                prefixRange.upperBound,
                offsetBy: idLength,
                limitedBy: text.endIndex
            ),
                let meetingID = decodeID(String(text[prefixRange.upperBound ..< idEnd])),
                idEnd == text.endIndex || !(text[idEnd].isLetter || text[idEnd].isNumber || text[idEnd] == "_" || text[idEnd] == "-")
            else {
                result.append(contentsOf: text[prefixRange.lowerBound ..< prefixRange.upperBound])
                searchStart = prefixRange.upperBound
                continue
            }

            result.append(namesByID[meetingID] ?? unavailableName)
            searchStart = idEnd
        }
        result.append(contentsOf: text[searchStart...])
        return result
    }

    package static func trailingMentionQuery(in text: String) -> String? {
        guard text.last?.isWhitespace == false else { return nil }
        let wordStart = text.lastIndex(where: \.isWhitespace)
            .map { text.index(after: $0) }
            ?? text.startIndex
        let lastWord = text[wordStart...]
        guard lastWord.first == "@" else { return nil }
        return String(lastWord.dropFirst())
    }

    package static func removingTrailingMentionQuery(from text: String) -> String {
        guard let query = trailingMentionQuery(in: text) else { return text }
        let mentionLength = query.count + 1
        return String(text.dropLast(mentionLength))
    }

    package static func draftAfterSelectingReference(_ text: String, consumesTrailingMention: Bool) -> String {
        consumesTrailingMention ? removingTrailingMentionQuery(from: text) : text
    }

    private static func tokens(in text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    private static func meetingID(from token: String) -> UUID? {
        guard token.hasPrefix(meetingTokenPrefix), token.count > meetingTokenPrefix.count else { return nil }
        return decodeID(String(token.dropFirst(meetingTokenPrefix.count)))
    }

    private static let meetingTokenPrefix = "meeting:"

    private static func decodeID(_ value: String) -> UUID? {
        (try? TypeID.decode(value, as: .meeting)) ?? UUID(uuidString: value)
    }

    package init(
        id: UUID,
        name: String,
        recordingStartedAt: Date
    ) {
        self.id = id
        self.name = name
        self.recordingStartedAt = recordingStartedAt
    }
}
