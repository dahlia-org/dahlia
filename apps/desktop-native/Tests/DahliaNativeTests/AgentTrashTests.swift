import Foundation
import Testing
@testable import DahliaNative

@Test func trashChecksHomeIdentityWithoutMovingFiles() throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let parent = root.appending(path: "agents")
    let id = UUID().uuidString.lowercased()
    let home = parent.appending(path: id, directoryHint: .isDirectory)
    let manager = FileManager.default
    try manager.createDirectory(at: home, withIntermediateDirectories: true)
    defer { try? manager.removeItem(at: root) }
    let attributes = try manager.attributesOfItem(atPath: home.path)
    let device = try #require(attributes[.systemNumber] as? UInt64)
    let inode = try #require(attributes[.systemFileNumber] as? UInt64)
    let target = AgentTrash(id: id, device: device, inode: inode)
    #expect(try target.checkedHome(in: parent) == home)
    #expect(throws: Error.self) { try target.checkedHome(in: root) }
    #expect(throws: Error.self) { try AgentTrash(id: "../agents", device: device, inode: inode).checkedHome(in: parent) }
    let moved = root.appending(path: "keep")
    try manager.moveItem(at: home, to: moved)
    try manager.createSymbolicLink(at: home, withDestinationURL: moved)
    #expect(throws: Error.self) { try target.checkedHome(in: parent) }
    #expect(manager.fileExists(atPath: moved.path))
}
