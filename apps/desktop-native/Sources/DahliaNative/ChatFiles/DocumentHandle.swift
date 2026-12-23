import Darwin
import Foundation

struct DocumentHandle {
    static let invalid = NativeError("ファイルの場所、種類、アクセス権を確認してください。")
    static let limit = 64 * 1024
    static let flags = O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW_ANY | O_RESOLVE_BENEATH
    let descriptor: Int32
    let path: String
    let info: stat

    var directory: Bool { info.st_mode & S_IFMT == S_IFDIR }
    var writableFolder: Bool { directory && faccessat(descriptor, ".", W_OK | X_OK, 0) == 0 }
    var editableDocument: Bool { !directory && info.st_uid == getuid() && info.st_mode & 0o200 != 0 }

    var identity: String {
        "\(info.st_dev):\(info.st_ino):\(info.st_birthtimespec.tv_sec):\(info.st_birthtimespec.tv_nsec)"
    }

    var version: String {
        "\(identity):\(info.st_ctimespec.tv_sec):\(info.st_ctimespec.tv_nsec):\(info.st_size)"
    }

    static func validName(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix(".") && !name.contains("/") && !name.contains(":") && !name.contains("\\") &&
            !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) &&
            !["agents.md", "skill.md", "claude.md"].contains(name.lowercased()) &&
            !["app", "bundle", "framework", "pkg", "plugin"].contains((name as NSString).pathExtension.lowercased())
    }

    static func document(_ name: String) -> Bool {
        validName(name) && ["txt", "md", "markdown", "csv", "tsv"].contains((name as NSString).pathExtension.lowercased())
    }

    static func status(_ descriptor: Int32) throws -> stat {
        var info = stat()
        guard fstat(descriptor, &info) == 0 else { throw invalid }
        return info
    }

    static func location(_ descriptor: Int32) throws -> String {
        var bytes = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(descriptor, F_GETPATH, &bytes) == 0,
              let path = bytes.withUnsafeBufferPointer({ String(validatingCString: $0.baseAddress!) }) else { throw invalid }
        return path
    }

    static func openChild<Result>(of parent: DocumentHandle, name: String, directory: Bool = false, editing: Bool = false,
                                  _ use: (DocumentHandle) throws -> Result) throws -> Result {
        var statusBeforeOpen = stat()
        guard validName(name), fstatat(parent.descriptor, name, &statusBeforeOpen, AT_SYMLINK_NOFOLLOW) == 0,
              statusBeforeOpen.st_mode & S_IFMT == S_IFDIR || (statusBeforeOpen.st_mode & S_IFMT == S_IFREG && document(name)) else {
            throw invalid
        }
        let mode = editing ? O_RDWR | O_EXLOCK : O_RDONLY
        let descriptor = openat(parent.descriptor, name, flags | mode | (directory ? O_DIRECTORY : 0))
        guard descriptor >= 0 else { throw invalid }
        defer { close(descriptor) }
        let child = try DocumentHandle(descriptor: descriptor, path: parent.path + "/" + name, info: status(descriptor))
        guard child.info.st_dev == parent.info.st_dev, child.info.st_ino == statusBeforeOpen.st_ino,
              try location(descriptor) == child.path,
              child.directory || (child.info.st_mode & S_IFMT == S_IFREG && child.info.st_nlink == 1 &&
                  child.info.st_mode & 0o7111 == 0 && document(name)) else { throw invalid }
        return try use(child)
    }

    func readText() throws -> String {
        guard !directory, info.st_size <= Self.limit else { throw Self.invalid }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
        let data = try handle.read(upToCount: Self.limit + 1) ?? Data()
        guard data.count == info.st_size, !data.contains(0), let text = String(data: data, encoding: .utf8),
              try currentVersion() == version else { throw Self.invalid }
        return text
    }

    func currentVersion() throws -> String {
        guard try Self.location(descriptor) == path else { throw Self.invalid }
        return try DocumentHandle(descriptor: descriptor, path: path, info: Self.status(descriptor)).version
    }

    func list() throws -> ChatFileReply {
        guard directory, let stream = fdopendir(dup(descriptor)) else { throw Self.invalid }
        defer { closedir(stream) }
        var entries: [String] = []
        var count = 0
        while let entry = readdir(stream) {
            count += 1
            if count > 2048 || entries.count == 200 { break }
            let name = withUnsafeBytes(of: entry.pointee.d_name) { String(bytes: $0.prefix { $0 != 0 }, encoding: .utf8) }
            guard let name, Self.validName(name) else { continue }
            var child = stat()
            guard fstatat(descriptor, name, &child, AT_SYMLINK_NOFOLLOW) == 0, child.st_dev == info.st_dev else { continue }
            if child.st_mode & S_IFMT == S_IFDIR { entries.append(name + "/") }
            else if child.st_mode & S_IFMT == S_IFREG, child.st_nlink == 1, child.st_mode & 0o7111 == 0,
                    Self.document(name) { entries.append(name) }
        }
        return ChatFileReply(identity: identity, directory: true, entries: entries.sorted(), more: count > 2048 || entries.count == 200)
    }
}
