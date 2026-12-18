import DahliaDomain
import DahliaFoundation
import Foundation

package enum AgentDirectoryName {
    package static func workspace(for name: String, taken: Set<String>) -> String {
        // Leave space for a collision suffix even for extended grapheme clusters.
        let scalars = name.lowercased().unicodeScalars.lazy.filter { $0 != "\\" }.prefix(56)
        let base = make(for: String(String.UnicodeScalarView(scalars)), taken: [])
        return available(base, taken: taken, key: workspaceKey)
    }

    static func workspaceKey(_ folder: String) -> String {
        folder.folding(options: .caseInsensitive, locale: nil)
    }

    package static func make(for name: String, taken: Set<String>) -> String {
        let cleaned = name.lowercased().unicodeScalars
            .filter { !CharacterSet.controlCharacters.contains($0) && !"/:".unicodeScalars.contains($0) }
            .map { CharacterSet.whitespacesAndNewlines.contains($0) ? "-" : String($0) }
            .joined()
        let base = String(cleaned.drop { $0 == "." }.prefix(64)).nilIfBlank ?? "agent"
        return available(base, taken: taken) { $0.lowercased() }
    }

    private static func available(_ base: String, taken: Set<String>, key: (String) -> String) -> String {
        let used = Set(taken.map(key))
        var candidate = base
        var suffix = 2
        while used.contains(key(candidate)) {
            candidate = "\(base)-\(suffix)"
            suffix += 1
        }
        return candidate
    }
}
