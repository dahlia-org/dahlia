import DahliaFoundation
import Foundation

/// Pinned upstream text. Changes belong in PiExtension/hermes/UPSTREAM.md and pi-hermes-skills/hermes/UPSTREAM.md.
package struct HermesLearning: Sendable {
    /// Memory and schedule prompts are Dahlia's; the skill review, Curator and skills guidance prompts are the package's.
    package let prompts: [String: String]
    private let threats: Threats?

    package init(resources: ResourceLocator) {
        prompts = ["hermes/prompts.json", "pi-hermes-skills/hermes/prompts.json"].reduce(into: [:]) { result, path in
            guard let data = try? Data(contentsOf: PiBundle.resourceURL(path, resources: resources)),
                  let prompts = try? JSONDecoder().decode([String: String].self, from: data) else { return }
            result.merge(prompts) { first, _ in first }
        }

        threats = Self.loadThreats(resources: resources)
    }

    private struct Threats: Decodable, Sendable {
        package var patterns: [[String]]
        package var invisible: [UInt32]

        package init(patterns: [[String]], invisible: [UInt32]) {
            self.patterns = patterns
            self.invisible = invisible
        }
    }

    private static func loadThreats(resources: ResourceLocator) -> Threats? {
        guard let data = try? Data(contentsOf: PiBundle.resourceURL("pi-hermes-skills/hermes/threat-patterns.json", resources: resources))
        else { return nil }
        return try? JSONDecoder().decode(Threats.self, from: data)
    }

    package func validate(_ content: String) throws {
        guard let threats else { throw AgentLearningText.failure("Hermes threat patterns are unavailable.") }
        // The upstream RGI emoji subdivision flags contain otherwise invisible tag characters.
        var raw = content
        for flag in ["gbeng", "gbsct", "gbwls"] {
            let scalars = [UnicodeScalar(0x1F3F4)!] + flag.unicodeScalars.map { UnicodeScalar($0.value + 0xE0000)! } + [UnicodeScalar(0xE007F)!]
            raw = raw.replacingOccurrences(of: String(String.UnicodeScalarView(scalars)), with: "")
        }
        let invisible = Set(threats.invisible)
        if raw.unicodeScalars.contains(where: { invisible.contains($0.value) }) {
            throw AgentLearningText.failure("Blocked: content contains invisible Unicode characters (possible injection).")
        }
        let normalized = content.precomposedStringWithCompatibilityMapping
        let whitespace = try NSRegularExpression(pattern: "\\s{2,}")
        let mutable = NSMutableString(string: normalized)
        for match in whitespace.matches(in: normalized, range: NSRange(normalized.startIndex..., in: normalized)).reversed() {
            let replacement = mutable.substring(with: match.range).contains("\n") ? "\n" : " "
            mutable.replaceCharacters(in: match.range, with: replacement)
        }
        let text = mutable as String
        for pattern in threats.patterns {
            // ICU and Python share these bounded expressions; inline Python flags are converted at vendoring time.
            let expression = try NSRegularExpression(pattern: pattern[0], options: [.caseInsensitive])
            if expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil {
                throw AgentLearningText.failure("Blocked: content matches threat pattern '\(pattern[1])'.")
            }
        }
    }

}
