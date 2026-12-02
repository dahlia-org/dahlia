import Foundation

/// A JSON Schema (2020-12) validator for the keywords the bundled desk-tools schema uses.
struct SlidesSchemaValidator {
    static let validationKeywords: Set = [
        "type", "properties", "required", "additionalProperties", "items", "prefixItems", "minItems", "maxItems",
        "uniqueItems", "minLength", "pattern", "enum", "const", "minimum", "maximum", "exclusiveMinimum",
        "$ref", "allOf", "anyOf", "oneOf",
    ]
    static let annotationKeywords: Set = ["$schema", "$id", "$defs", "title", "description"]

    let definitions: [String: JSONValue]

    func validate(_ value: JSONValue, definition name: String, at path: String) throws {
        try validate(value, against: .object(["$ref": .string("#/$defs/\(name)")]), at: path)
    }

    // swiftlint:disable:next cyclomatic_complexity
    private func validate(_ value: JSONValue, against schema: JSONValue, at path: String) throws {
        guard let schema = schema.objectValue else { return }
        if let ref = schema["$ref"]?.stringValue {
            guard ref.hasPrefix("#/$defs/"), let target = definitions[String(ref.dropFirst(8))] else {
                throw SlidesNotationError("\(path): the schema has an unknown reference \(ref)")
            }
            try validate(value, against: target, at: path)
        }
        for branch in schema["allOf"]?.arrayValue ?? [] {
            try validate(value, against: branch, at: path)
        }
        if let branches = schema["anyOf"]?.arrayValue {
            try choose(value, from: branches, exactlyOne: false, at: path)
        }
        if let branches = schema["oneOf"]?.arrayValue {
            try choose(value, from: branches, exactlyOne: true, at: path)
        }
        let at = Self.label(path, value)
        if let types = schema["type"].map({ $0.arrayValue?.compactMap(\.stringValue) ?? [$0.stringValue ?? ""] }),
           !types.contains(where: { Self.value(value, is: $0) }) {
            throw SlidesNotationError("\(at): must be \(types.joined(separator: " or "))")
        }
        if let constant = schema["const"], value != constant {
            throw SlidesNotationError("\(at): must be \(Self.text(constant))")
        }
        if let choices = schema["enum"]?.arrayValue, !choices.contains(value) {
            throw SlidesNotationError("\(at): must be one of \(choices.map(Self.text).joined(separator: ", "))")
        }
        if case let .number(number) = value {
            if let minimum = schema["minimum"].flatMap(Self.number), number < minimum {
                throw SlidesNotationError("\(at): must be at least \(Self.text(.number(minimum)))")
            }
            if let maximum = schema["maximum"].flatMap(Self.number), number > maximum {
                throw SlidesNotationError("\(at): must be at most \(Self.text(.number(maximum)))")
            }
            if let minimum = schema["exclusiveMinimum"].flatMap(Self.number), number <= minimum {
                throw SlidesNotationError("\(at): must be greater than \(Self.text(.number(minimum)))")
            }
        }
        if case let .string(string) = value {
            if let length = schema["minLength"]?.intValue, string.unicodeScalars.count < length {
                throw SlidesNotationError("\(at): must have at least \(length) characters")
            }
            if let pattern = schema["pattern"]?.stringValue, string.range(of: pattern, options: .regularExpression) == nil {
                throw SlidesNotationError("\(at): must match \(pattern)")
            }
        }
        if case let .object(object) = value {
            let properties = schema["properties"]?.objectValue ?? [:]
            if schema["additionalProperties"] == .bool(false), let key = object.keys.sorted().first(where: { properties[$0] == nil }) {
                throw SlidesNotationError("\(at): unknown key \"\(key)\" (allowed: \(properties.keys.sorted().joined(separator: ", ")))")
            }
            if let missing = schema["required"]?.arrayValue?.compactMap(\.stringValue).first(where: { object[$0] == nil }) {
                throw SlidesNotationError("\(at): \(missing) is required")
            }
            for key in object.keys.sorted() {
                if let property = properties[key], let item = object[key] {
                    try validate(item, against: property, at: "\(path).\(key)")
                }
            }
        }
        if case let .array(items) = value {
            if let minimum = schema["minItems"]?.intValue, items.count < minimum {
                throw SlidesNotationError("\(at): must have at least \(minimum) items")
            }
            if let maximum = schema["maxItems"]?.intValue, items.count > maximum {
                throw SlidesNotationError("\(at): must have at most \(maximum) items")
            }
            if schema["uniqueItems"] == .bool(true), Set(items.map(Self.text)).count < items.count {
                throw SlidesNotationError("\(at): items must be unique")
            }
            let prefix = schema["prefixItems"]?.arrayValue ?? []
            for (index, item) in items.enumerated() {
                if let itemSchema = index < prefix.count ? prefix[index] : schema["items"] {
                    try validate(item, against: itemSchema, at: "\(path)[\(index)]")
                }
            }
        }
    }

    /// Reports the branch for the value's own `type`, so a card is told what is wrong with it as a card.
    private func choose(_ value: JSONValue, from branches: [JSONValue], exactlyOne: Bool, at path: String) throws {
        var failures: [(branch: JSONValue, error: Error)] = []
        var passed = 0
        for branch in branches {
            do {
                try validate(value, against: branch, at: path)
                passed += 1
            } catch {
                failures.append((branch, error))
            }
        }
        if passed == 0 {
            let type = value.objectValue.map { $0["type"]?.stringValue ?? "page" }
            if let type, let match = failures.first(where: { typeConstant(of: $0.branch) == type }) { throw match.error }
            if type != nil, failures.contains(where: { typeConstant(of: $0.branch) != nil }) {
                let names = failures.compactMap { typeConstant(of: $0.branch) }
                throw SlidesNotationError("\(Self.label(path, value)): type must be one of \(names.joined(separator: ", "))")
            }
            throw failures.first?.error ?? SlidesNotationError("\(path): matches no allowed form")
        }
        if exactlyOne, passed > 1 {
            throw SlidesNotationError("\(Self.label(path, value)): matches more than one form")
        }
    }

    private func typeConstant(of branch: JSONValue) -> String? {
        guard let object = branch.objectValue else { return nil }
        if let ref = object["$ref"]?.stringValue, let target = definitions[String(ref.dropFirst(8))] {
            return typeConstant(of: target)
        }
        return object["properties"]?.objectValue?["type"]?.objectValue?["const"]?.stringValue
    }

    static func label(_ path: String, _ value: JSONValue) -> String {
        value.objectValue?["type"]?.stringValue.map { "\(path) (\($0))" } ?? path
    }

    private static func value(_ value: JSONValue, is type: String) -> Bool {
        switch (type, value) {
        case ("object", .object), ("array", .array), ("string", .string), ("boolean", .bool), ("null", .null), ("number", .number): true
        case let ("integer", .number(number)): number.rounded() == number
        default: false
        }
    }

    private static func number(_ value: JSONValue) -> Double? {
        guard case let .number(number) = value else { return nil }
        return number
    }

    static func text(_ value: JSONValue) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? "\(value)"
    }
}
