import Foundation

struct AgentTrash: Decodable {
    let id: String
    let device: UInt64
    let inode: UInt64

    func checkedHome(in parent: URL) throws -> URL {
        guard parent.lastPathComponent == "agents", UUID(uuidString: id)?.uuidString.lowercased() == id else {
            throw NativeError("Invalid agent home")
        }
        let home = parent.appending(path: id, directoryHint: .isDirectory)
        let manager = FileManager.default
        let attributes = try manager.attributesOfItem(atPath: home.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory,
              attributes[.ownerAccountID] as? UInt32 == getuid(),
              attributes[.systemNumber] as? UInt64 == device,
              attributes[.systemFileNumber] as? UInt64 == inode else {
            throw NativeError("Agent home changed")
        }
        return home
    }

    func move() throws -> String {
        let home = try checkedHome(in: .currentDirectory())
        var destination: NSURL?
        try FileManager.default.trashItem(at: home, resultingItemURL: &destination)
        guard let path = destination?.path else { throw NativeError("Check the Trash for the agent home") }
        return path
    }
}
