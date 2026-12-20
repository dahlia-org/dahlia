import DahliaDomain
import DahliaFoundation
import Foundation

/// The tools an agent's workers (its Tasks and the helpers they delegate) go without, as Pi tool-name patterns in which `*`
/// matches anything (`bash`, `mcp__slack__*`, `mcp__slack__post_*`). The agent row keeps the patterns; the settings'
/// switches only add or remove fixed ones. A tool no pattern matches, such as one of a server added later, stays allowed.
package enum AgentWorkerTools {
    /// One switch: on while not all of its patterns are denied.
    package struct Option: Identifiable, Equatable {
        package var title: String
        package var systemImage: String
        package var patterns: [String]
        package var id: String { patterns.joined(separator: ",") }

        package init(title: String, systemImage: String, patterns: [String]) {
            self.title = title
            self.systemImage = systemImage
            self.patterns = patterns
        }
    }

    package static let fileChanges = ["write", "edit"]
    package static let commands = ["bash"]
    package static let web = [serverPattern(AgentWebAccessSettings.serverName)]
    package static let dahlia = [serverPattern("dahlia")]

    /// Every tool of a server: the name `--tools` gives Pi, and the pattern a switch denies.
    package static func serverPattern(_ name: String) -> String { "mcp__\(name)__*" }

    /// Thread tools that reach threads outside the worker, whose own tools would not be limited. A limited worker does not
    /// get them.
    package static let escapeTools = ["thread_launch", "thread_send", "thread_interrupt", "thread_update"]

    /// The servers a worker could reach now, as the settings list them; web search has its own switch.
    package static func listedServers(_ settings: AgentMCPSettings) -> [AgentMCPServer] {
        let registered = settings.piServers
        return settings.servers.filter { registered[$0.name] != nil }
    }

    package static func options(servers: [AgentMCPServer]) -> [Option] {
        [
            Option(title: L10n.agentWorkerToolFiles, systemImage: "pencil.line", patterns: fileChanges),
            Option(title: L10n.agentWorkerToolCommands, systemImage: "terminal", patterns: commands),
            Option(title: L10n.agentWorkerToolWeb, systemImage: "globe", patterns: web),
            Option(title: L10n.agentWorkerToolDahlia, systemImage: "waveform", patterns: dahlia),
        ] + servers.map { Option(title: $0.name, systemImage: "puzzlepiece.extension", patterns: [serverPattern($0.name)]) }
    }

    /// The patterns written by hand, separated by commas or white space, without blanks or repeats.
    package static func patterns(_ text: String) -> [String] {
        var seen = Set<String>()
        return text.split { $0 == "," || $0.isWhitespace }.map(String.init).filter { seen.insert($0).inserted }
    }

    /// Whether a pattern matches `name` whole. The same rule as `worker-tools.ts`, which blocks what `--tools` cannot drop.
    package static func isDenied(_ name: String, by patterns: [String]) -> Bool {
        patterns.contains { pattern in
            let parts = pattern.split(separator: "*", omittingEmptySubsequences: false)
            let source = parts.map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: ".*")
            return (try? Regex(source)).map { name.wholeMatch(of: $0) != nil } ?? false
        }
    }

    /// The `--tools` names a worker keeps. A server's whole-server name goes with `servers`; a narrower pattern on its
    /// tools is blocked by the extension.
    package static func tools(_ tools: [String], denied: [String], allowed: [String]? = nil, worker: Bool = true) -> [String] {
        guard !denied.isEmpty || allowed != nil else { return tools }
        return tools.filter { name in
            guard !(worker && escapeTools.contains(name)), !isDenied(name, by: denied) else { return false }
            // MCP wildcard entries discover concrete tools; the extension checks each concrete name.
            return allowed.map { !$0.isEmpty && (name.contains("*") || isDenied(name, by: $0)) } ?? true
        }
    }

    /// The server names, out of `names`, a worker may start: those whose every tool is not denied.
    package static func servers(_ names: [String], denied: [String]) -> [String] {
        names.filter { !isDenied(serverPattern($0), by: denied) }
    }
}
