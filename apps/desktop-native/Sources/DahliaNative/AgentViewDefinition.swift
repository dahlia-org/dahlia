import DahliaFoundation
import Foundation

enum AgentViews {
    static let invalid = NativeError("アプリの設定、フォルダ、Node.js のインストールを確認してください。")
}

enum PiWorkingDirectory {
    static func existingDirectory(_ url: URL) throws -> URL {
        let descriptor = open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard descriptor >= 0 else { throw AgentViews.invalid }
        defer { close(descriptor) }
        return url
    }
}

package struct AgentViewDefinition: Decodable, Sendable {
    let project: String
    let title: String
    let command: String?
    let preview: String?

    var isApp: Bool { command?.nilIfBlank != nil }

    var valid: Bool {
        let route = preview ?? "/"
        guard project.hasPrefix("/"), !project.contains("\0"), let command, isApp, command.utf8.count <= 2048,
              !command.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              !route.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return false }
        return route.hasPrefix("/") && !route.hasPrefix("//") && !route.contains("\\") && !route.contains("#")
    }
}
