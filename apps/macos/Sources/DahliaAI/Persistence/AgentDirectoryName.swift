import DahliaDomain
import DahliaFoundation
import Foundation

package enum AgentDirectoryName {
    package static func make(for name: String, taken: Set<String>) -> String {
        let cleaned = name.lowercased().unicodeScalars
            .filter { !CharacterSet.controlCharacters.contains($0) && !"/:".unicodeScalars.contains($0) }
            .map { CharacterSet.whitespacesAndNewlines.contains($0) ? "-" : String($0) }
            .joined()
        let base = String(cleaned.drop { $0 == "." }.prefix(64)).nilIfBlank ?? "agent"
        let used = Set(taken.map { $0.lowercased() })
        guard used.contains(base) else { return base }
        return (2...).lazy.map { "\(base)-\($0)" }.first { !used.contains($0) }!
    }
}
