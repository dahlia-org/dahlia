import DahliaAI
import DahliaDomain
import DahliaFoundation

package extension ChatThreadSummary {
    var modelDisplayName: String? {
        guard let model = model?.nilIfBlank else { return nil }
        var name = model.split(separator: "/").last.map(String.init) ?? model
        if name.hasPrefix("system.ai.") { name = String(name.dropFirst("system.ai.".count)) }
        if name.hasPrefix("claude-") { name = String(name.dropFirst("claude-".count)) }
        return PiProviderConfiguration.displayName(name)
    }

}
