import Foundation

package enum CanonicalPath {
    package static func realPath(_ url: URL) -> String {
        var visited: Set<String> = []
        func resolve(_ url: URL) -> String {
            if let resolved = realpath(url.path, nil) {
                defer { free(resolved) }
                return String(cString: resolved)
            }
            guard visited.insert(url.path).inserted else { return url.path }
            let parent = url.deletingLastPathComponent()
            if let target = try? FileManager.default.destinationOfSymbolicLink(atPath: url.path) {
                return resolve(URL(fileURLWithPath: target, relativeTo: URL(fileURLWithPath: parent.path, isDirectory: true)))
            }
            guard parent.path != url.path else { return url.path }
            return URL(fileURLWithPath: resolve(parent), isDirectory: true).appending(path: url.lastPathComponent).path
        }
        return resolve(url)
    }
}
