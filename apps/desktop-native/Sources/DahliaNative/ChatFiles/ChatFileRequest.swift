import Darwin
import Foundation

struct ChatFileReply: Encodable {
    let identity: String
    let directory: Bool
    var version: String?
    var body: String?
    var entries: [String]?
    var more: Bool?
}

struct ChatFileRequest: Decodable {
    enum Action: String, Decodable {
        case select, checkWrite, list, read, prepare, create, replace

        var selectsLocation: Bool { self == .select || self == .checkWrite }
    }

    let home: String
    let root: String
    let action: Action
    var identity: String?
    var relative: String?
    var version: String?
    var body: String?

    func perform() throws -> ChatFileReply {
        guard home.hasPrefix("/"), !home.contains("\0"), home != "/", root.hasPrefix(home + "/"),
              root.utf8.count < MAXPATHLEN, (relative ?? "").utf8.count < MAXPATHLEN else { throw DocumentHandle.invalid }
        let selected = String(root.dropFirst(home.count + 1)).components(separatedBy: "/")
        let children = (relative ?? "").isEmpty ? [] : (relative ?? "").components(separatedBy: "/")
        let names = selected + children
        guard let first = names.first?.lowercased(), names.count <= 32, names.allSatisfy(DocumentHandle.validName),
              !["library", "applications", "dahlia-development", "bin"].contains(first),
              !(first == "dahlia" && names.dropFirst().first?.lowercased() == "agents"),
              !action.selectsLocation || children.isEmpty else { throw DocumentHandle.invalid }
        let descriptor = open(home, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard descriptor >= 0 else { throw DocumentHandle.invalid }
        defer { close(descriptor) }
        let base = try DocumentHandle(descriptor: descriptor, path: home, info: DocumentHandle.status(descriptor))
        guard try DocumentHandle.location(descriptor) == home else { throw DocumentHandle.invalid }
        return try descend(base, names: names[...], grantDepth: selected.count)
    }

    private func descend(_ parent: DocumentHandle, names: ArraySlice<String>, grantDepth: Int) throws -> ChatFileReply {
        guard let name = names.first else { throw DocumentHandle.invalid }
        if names.count > 1 {
            return try DocumentHandle.openChild(of: parent, name: name, directory: true) { folder in
                if grantDepth == 1, folder.identity != identity { throw DocumentHandle.invalid }
                return try descend(folder, names: names.dropFirst(), grantDepth: grantDepth - 1)
            }
        }
        if action == .prepare || action == .create {
            guard grantDepth <= 0, DocumentHandle.document(name) else { throw DocumentHandle.invalid }
            return try prepareOrCreate(in: parent, name: name)
        }
        return try DocumentHandle.openChild(of: parent, name: name, editing: action == .replace) { target in
            if !action.selectsLocation, grantDepth == 1, target.identity != identity { throw DocumentHandle.invalid }
            switch action {
            case .select: return ChatFileReply(identity: target.identity, directory: target.directory)
            case .checkWrite:
                guard target.directory ? target.writableFolder : target.editableDocument && parent.writableFolder else {
                    throw DocumentHandle.invalid
                }
                return ChatFileReply(identity: target.identity, directory: target.directory)
            case .list: return try target.list()
            case .read: return try ChatFileReply(identity: target.identity, directory: false, version: target.version, body: target.readText())
            case .replace:
                guard target.editableDocument, parent.writableFolder, target.version == version else { throw DocumentHandle.invalid }
                return try save(in: parent, name: name, original: target)
            case .prepare, .create: throw DocumentHandle.invalid
            }
        }
    }

    private func prepareOrCreate(in parent: DocumentHandle, name: String) throws -> ChatFileReply {
        var existing = stat()
        guard parent.writableFolder, fstatat(parent.descriptor, name, &existing, AT_SYMLINK_NOFOLLOW) == -1, errno == ENOENT else {
            throw DocumentHandle.invalid
        }
        if action == .prepare { return ChatFileReply(identity: parent.identity, directory: true, version: parent.identity) }
        guard version == parent.identity else { throw DocumentHandle.invalid }
        return try save(in: parent, name: name, original: nil)
    }

    private func save(in parent: DocumentHandle, name: String, original: DocumentHandle?) throws -> ChatFileReply {
        guard let body, !body.contains("\0"), body.utf8.count <= DocumentHandle.limit else { throw DocumentHandle.invalid }
        let temporary = ".dahlia-\(UUID().uuidString)"
        let folder = parent.descriptor
        let descriptor: Int32
        if let original {
            guard fclonefileat(original.descriptor, folder, temporary, UInt32(CLONE_ACL)) == 0 else { throw DocumentHandle.invalid }
            descriptor = openat(folder, temporary, DocumentHandle.flags | O_WRONLY)
        } else {
            descriptor = openat(folder, temporary, DocumentHandle.flags | O_CREAT | O_EXCL | O_WRONLY, 0o600)
            guard descriptor >= 0 else { throw DocumentHandle.invalid }
        }
        defer { unlinkat(folder, temporary, 0) }
        guard descriptor >= 0 else { throw DocumentHandle.invalid }
        defer { close(descriptor) }
        let staged = try DocumentHandle(descriptor: descriptor, path: parent.path + "/" + temporary, info: DocumentHandle.status(descriptor))
        guard staged.info.st_nlink == 1, staged.info.st_mode & S_IFMT == S_IFREG,
              try DocumentHandle.location(descriptor) == staged.path else { throw DocumentHandle.invalid }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
        try handle.truncate(atOffset: 0)
        try handle.write(contentsOf: Data(body.utf8))
        try handle.synchronize()
        guard try DocumentHandle.location(descriptor) == staged.path,
              try DocumentHandle.location(folder) == parent.path else { throw DocumentHandle.invalid }
        if let original {
            guard try original.currentVersion() == version,
                  renameat(folder, temporary, folder, name) == 0 else { throw DocumentHandle.invalid }
        } else {
            guard renameatx_np(folder, temporary, folder, name, UInt32(RENAME_EXCL)) == 0 else { throw DocumentHandle.invalid }
        }
        return ChatFileReply(identity: staged.identity, directory: false)
    }
}
