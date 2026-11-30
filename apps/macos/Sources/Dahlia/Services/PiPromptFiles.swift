import Foundation

/// Pi accepts prompt file paths. Keep private inputs out of argv and retain files for Pi's resource reloads.
struct PiPromptFiles: Sendable {
    let directoryURL: URL?
    let arguments: [String]

    init(system: String?, appending: String?) throws {
        guard system != nil || appending != nil else {
            directoryURL = nil
            arguments = []
            return
        }
        let directory = FileManager.default.temporaryDirectory.appending(path: "dahlia-prompts-\(UUID.v7())", directoryHint: .isDirectory)
        try PiAgentDirectoryLocator.createPrivateDirectory(directory)
        do {
            var arguments: [String] = []
            for (flag, text, name) in [("--system-prompt", system, "system.md"), ("--append-system-prompt", appending, "append.md")] {
                guard let text else { continue }
                let url = directory.appending(path: name)
                try text.write(to: url, atomically: true, encoding: .utf8)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                arguments += [flag, url.path]
            }
            directoryURL = directory
            self.arguments = arguments
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    func remove() {
        if let directoryURL { try? FileManager.default.removeItem(at: directoryURL) }
    }
}
