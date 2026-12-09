import Foundation

package enum AgentLearningText {
    package static func failure(_ message: String)
        -> NSError { NSError(domain: "DahliaAgentLearning", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
    package static func count(_ text: String) -> Int { text.unicodeScalars.count }
    package static func json(_ value: some Encodable) throws -> String {
        try String(decoding: JSONEncoder().encode(value), as: UTF8.self)
    }
}
