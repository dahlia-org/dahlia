import Foundation

/// JSON at the MCP boundary, preserving integer request IDs beyond Double's exact range.
enum MCPValue: Codable, Equatable, Sendable {
    case object([String: Self])
    case array([Self])
    case string(String)
    case number(Decimal)
    case bool(Bool)
    case null

    init(_ value: Self) { self = value }
    init(_ value: String) { self = .string(value) }
    init(_ value: Int) { self = .number(Decimal(value)) }
    init(_ value: Double) { self = .number(Decimal(value)) }
    init(_ value: Bool) { self = .bool(value) }
    init(_ value: [String: Self]) { self = .object(value) }
    init(_ value: [Self]) { self = .array(value) }
    init(_ value: [String]) { self = .array(value.map(Self.string)) }
    init(_ value: [[String: String]]) { self = .array(value.map { .object($0.mapValues(Self.string)) }) }
    init(_ value: [[String: Self]]) { self = .array(value.map(Self.object)) }

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() {
            self = .null
        } else if let bool = try? value.decode(Bool.self) {
            self = .bool(bool)
        } else if let number = try? value.decode(Decimal.self) {
            self = .number(number)
        } else if let string = try? value.decode(String.self) {
            self = .string(string)
        } else if let array = try? value.decode([Self].self) {
            self = .array(array)
        } else {
            self = try .object(value.decode([String: Self].self))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case let .object(value): try container.encode(value)
        case let .array(value): try container.encode(value)
        case let .string(value): try container.encode(value)
        case let .number(value): try container.encode(value)
        case let .bool(value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }

    var objectValue: [String: Self]? {
        guard case let .object(value) = self else { return nil }
        return value
    }

    var arrayValue: [Self]? {
        guard case let .array(value) = self else { return nil }
        return value
    }

    var stringValue: String? {
        guard case let .string(value) = self else { return nil }
        return value
    }

    var boolValue: Bool? {
        guard case let .bool(value) = self else { return nil }
        return value
    }

    var intValue: Int? {
        guard case let .number(value) = self else { return nil }
        let integer = NSDecimalNumber(decimal: value).intValue
        return Decimal(integer) == value ? integer : nil
    }

    var doubleValue: Double? {
        guard case let .number(value) = self else { return nil }
        return NSDecimalNumber(decimal: value).doubleValue
    }

    func data() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    /// The shared public-ID adapter still also serves non-MCP callers using Foundation JSON.
    init(foundation value: Any) throws {
        self = try JSONDecoder().decode(Self.self, from: JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed]))
    }

    func foundationValue() throws -> Any {
        try JSONSerialization.jsonObject(with: data(), options: [.fragmentsAllowed])
    }
}

extension MCPValue: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByFloatLiteral,
    ExpressibleByBooleanLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral {
    init(stringLiteral value: String) { self = .string(value) }
    init(integerLiteral value: Int64) { self = .number(Decimal(value)) }
    init(floatLiteral value: Double) { self = .number(Decimal(value)) }
    init(booleanLiteral value: Bool) { self = .bool(value) }
    init(arrayLiteral elements: Self...) { self = .array(elements) }
    init(dictionaryLiteral elements: (String, Self)...) { self = .object(Dictionary(uniqueKeysWithValues: elements)) }
}
