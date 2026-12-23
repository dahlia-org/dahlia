import CryptoKit
import Foundation

struct CalendarMutation: Codable {
    enum Action: String, Codable { case create, update, delete, respond }
    enum Response: String, Codable { case accepted, tentative, declined }

    struct Fields: Codable {
        let title: String?
        let start: Int?
        let end: Int?
        let allDay: Bool?
        let location: String?
        let description: String?

        func validate(start originalStart: Int?, end originalEnd: Int?) throws {
            if let title, title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || title.utf16.count > 512 {
                throw NativeError("Invalid calendar title")
            }
            guard let from = start ?? originalStart, let until = end ?? originalEnd,
                  from >= -62_135_596_800_000, until <= 253_402_300_799_999, until > from,
                  (location?.utf16.count ?? 0) <= 1024, (description?.utf16.count ?? 0) <= 8192,
                  title != nil || start != nil || end != nil || allDay != nil || location != nil || description != nil
            else { throw NativeError("Invalid calendar fields") }
        }
    }

    let action: Action
    let calendarID: String
    let event: String?
    let eventStart: Int?
    let fields: Fields?
    let response: Response?

    func validate(currentStart: Int?, currentEnd: Int?) throws {
        let creating = action == .create
        guard !calendarID.isEmpty, creating == (event == nil), creating == (eventStart == nil),
              eventStart == currentStart, !creating || fields?.title != nil,
              (action == .respond) == (response != nil), (creating || action == .update) == (fields != nil)
        else { throw NativeError("Invalid calendar operation") }
        try fields?.validate(start: currentStart, end: currentEnd)
    }

    func revision(of state: some Encodable) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var data = try encoder.encode(self)
        try data.append(encoder.encode(state))
        return Data(SHA256.hash(data: data)).base64EncodedString()
    }
}
