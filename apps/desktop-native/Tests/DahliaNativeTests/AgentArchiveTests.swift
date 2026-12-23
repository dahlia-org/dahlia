import Foundation
import Testing
@testable import DahliaNative

@Test func agentArchiveRoundTrip() throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    let archive = AgentArchive(directory: root)
    let path = "views/" + String(repeating: "資料", count: 20) + ".png"
    let files = ["agent.json": Data("{}".utf8), "SOUL.md": Data(), path: Data([0, 255, 1])]
    try archive.pack(files.merging(["__MACOSX/._junk": Data()]) { original, _ in original })
    #expect(try archive.unpack() == files)
    #expect(!FileManager.default.fileExists(atPath: root.appending(path: "views").path))
    #expect(throws: TarGzipArchive.Failure.self) { try archive.pack(files) }
}

@Test(arguments: [["../bad"], ["/bad"], ["./agent.json", "agent.json"], ["a/../x"], ["a\\x"]])
func agentArchiveRejectsInvalidPaths(paths: [String]) throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    let writer = try TarGzipArchive(url: root.appending(path: "agent.tar.gz"), writing: true)
    for path in paths { try writer.writeHeader(path: path, size: 0) }
    try writer.close()
    #expect(throws: TarGzipArchive.Failure.self) { try AgentArchive(directory: root).unpack() }
}
