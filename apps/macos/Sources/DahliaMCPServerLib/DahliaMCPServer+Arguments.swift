import DahliaDomain
import DahliaFoundation
import Foundation

extension DahliaMCPServer {
    func requiredUUID(_ arguments: [String: Any], key: String) throws -> UUID {
        guard let value = try string(arguments, key: key), let uuid = UUID(uuidString: value) else {
            throw ParameterError("\(key) must be a TypeID string")
        }
        return uuid
    }

    func optionalUUID(_ arguments: [String: Any], key: String) throws -> UUID? {
        guard arguments[key] != nil else { return nil }
        return try requiredUUID(arguments, key: key)
    }

    func nullableUUID(_ arguments: [String: Any], key: String) throws -> UUID? {
        guard arguments.keys.contains(key) else {
            throw ParameterError("\(key) is required and may be null")
        }
        return arguments[key] is NSNull ? nil : try requiredUUID(arguments, key: key)
    }

    func requiredString(_ arguments: [String: Any], key: String) throws -> String {
        guard let value = try string(arguments, key: key) else {
            throw ParameterError("\(key) is required")
        }
        return value
    }

    /// `get_meetings` が `summary_format: structured` で返す `structured_summary` と同じ形状を受け取る。
    func requiredSummaryDocument(_ arguments: [String: Any], key: String) throws -> SummaryDocument {
        guard let object = arguments[key] as? [String: Any] else {
            throw ParameterError("\(key) must be an object matching the structured_summary returned by get_meetings")
        }
        do {
            let data = try JSONSerialization.data(withJSONObject: object)
            let value = try JSONDecoder().decode(JSONValue.self, from: data)
            return try StoredSummaryDocumentMarkdownRenderer.decode(toolJSON: value)
        } catch {
            throw ParameterError("\(key) does not match the structured_summary schema")
        }
    }

    func optionalNonNullString(_ arguments: [String: Any], key: String) throws -> String? {
        guard arguments.keys.contains(key) else { return nil }
        guard !(arguments[key] is NSNull) else { throw ParameterError("\(key) cannot be null") }
        return try requiredString(arguments, key: key)
    }

    func nullableString(_ arguments: [String: Any], key: String) throws -> String? {
        guard arguments.keys.contains(key), !(arguments[key] is NSNull) else { return nil }
        return try requiredString(arguments, key: key)
    }

    func optionalProjectType(
        _ arguments: [String: Any],
        key: String
    ) throws -> ProjectWorkspaceType? {
        guard arguments.keys.contains(key) else { return nil }
        guard !(arguments[key] is NSNull),
              let value = try string(arguments, key: key),
              let type = ProjectWorkspaceType(rawValue: value) else {
            throw ParameterError("\(key) must be customer, internal, personal, or undefined")
        }
        return type
    }

    func nonblankString(_ arguments: [String: Any], key: String) throws -> String? {
        guard let value = try string(arguments, key: key) else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ParameterError("\(key) must not be empty") }
        return trimmed
    }

    /// A malformed entry becomes nil so that only that ID fails; the public layer sends NSNull for an invalid TypeID.
    func screenshotIDs(_ arguments: [String: Any]) throws -> [UUID?] {
        let maximumCount = Self.maximumScreenshotCount
        guard let values = arguments["screenshot_ids"] as? [Any], (1 ... maximumCount).contains(values.count) else {
            throw ParameterError("screenshot_ids must be an array containing 1 to \(maximumCount) screenshot TypeID strings")
        }
        let ids = values.map { ($0 as? String).flatMap(UUID.init(uuidString:)) }
        let valid = ids.compactMap(\.self)
        guard Set(valid).count == valid.count else { throw ParameterError("screenshot_ids must not contain duplicates") }
        return ids
    }

    func validate(_ arguments: [String: Any], allowedKeys: Set<String>) throws {
        let unexpected = Set(arguments.keys).subtracting(allowedKeys)
        guard unexpected.isEmpty else {
            throw ParameterError("Unexpected parameters: \(unexpected.sorted().joined(separator: ", "))")
        }
    }

    func string(_ arguments: [String: Any], key: String) throws -> String? {
        guard let value = arguments[key] else { return nil }
        guard let string = value as? String else { throw ParameterError("\(key) must be a string") }
        return string
    }

    func integer(_ arguments: [String: Any], key: String) throws -> Int? {
        guard let value = arguments[key] else { return nil }
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else {
            throw ParameterError("\(key) must be an integer")
        }
        let integer = number.intValue
        guard number.doubleValue == Double(integer) else { throw ParameterError("\(key) must be an integer") }
        return integer
    }

    func boolean(_ arguments: [String: Any], key: String) throws -> Bool? {
        guard let value = arguments[key] else { return nil }
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
            throw ParameterError("\(key) must be a boolean")
        }
        return number.boolValue
    }

    func nonnegativeDouble(_ arguments: [String: Any], key: String) throws -> Double? {
        guard let value = arguments[key] else { return nil }
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else {
            throw ParameterError("\(key) must be a nonnegative number")
        }
        let result = number.doubleValue
        guard result.isFinite, result >= 0 else {
            throw ParameterError("\(key) must be a nonnegative number")
        }
        return result
    }

    func validateTimeRange(from: Double?, to: Double?) throws {
        if let from, let to, from >= to {
            throw ParameterError("from_elapsed_seconds must be less than to_elapsed_seconds")
        }
    }

    func date(_ arguments: [String: Any], key: String) throws -> Date? {
        guard let value = try string(arguments, key: key) else { return nil }
        let formatter = ISO8601DateFormatter()
        let date = formatter.date(from: value) ?? {
            formatter.formatOptions.insert(.withFractionalSeconds)
            return formatter.date(from: value)
        }()
        guard let date else {
            throw ParameterError("\(key) must be an ISO 8601 date")
        }
        return date
    }

    func toolResult(_ value: some Encodable) throws -> [String: Any] {
        let data = try encoded(value)
        let object = try JSONSerialization.jsonObject(with: data)
        guard let text = String(data: data, encoding: .utf8) else {
            throw ParameterError("Unable to encode the tool result")
        }
        return [
            "content": [["type": "text", "text": text]],
            "structuredContent": object,
            "isError": false,
        ]
    }

    func screenshotsToolResult(
        list: ScreenshotList,
        images: [MeetingScreenshotImage]
    ) throws -> [String: Any] {
        let data = try encoded(list)
        let object = try JSONSerialization.jsonObject(with: data)
        guard let text = String(data: data, encoding: .utf8) else {
            throw ParameterError("Unable to encode the screenshots")
        }
        var content: [[String: Any]] = [["type": "text", "text": text]]
        for image in images {
            content.append(["type": "text", "text": "Screenshot \(TypeID.encode(image.metadata.id, as: .attachment))"])
            content.append([
                "type": "image",
                "data": image.imageData.base64EncodedString(),
                "mimeType": image.mimeType,
            ])
        }
        return [
            "content": content,
            "structuredContent": object,
            "isError": false,
        ]
    }

    func toolError(_ message: String) -> [String: Any] {
        toolError(code: "unknown", message: message)
    }

    func toolError(code: String, message: String) -> [String: Any] {
        [
            "content": [["type": "text", "text": message]],
            "structuredContent": ["error": ["code": code, "message": message]],
            "isError": true,
        ]
    }

    func encoded(_ value: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(value)
    }

    func response(id: Any, result: Any) -> String {
        serialize(["jsonrpc": "2.0", "id": id, "result": result])
    }

    func response(id: Any, errorCode: Int, message: String) -> String {
        serialize(["jsonrpc": "2.0", "id": id, "error": ["code": errorCode, "message": message]])
    }

    func serialize(_ object: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else {
            return #"{"jsonrpc":"2.0","id":null,"error":{"code":-32603,"message":"Internal error"}}"#
        }
        return String(data: data, encoding: .utf8)
            ?? #"{"jsonrpc":"2.0","id":null,"error":{"code":-32603,"message":"Internal error"}}"#
    }

    struct ParameterError: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }
}
