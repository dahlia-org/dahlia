import Foundation
import Testing
@testable import DahliaNative

@Test func backupArchiveRoundTrip() throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let target = root.appending(path: "out")
    try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let database = Data(repeating: 42, count: (1 << 20) + 10)
    try database.write(to: root.appending(path: "database.sqlite"))
    try Data("{}".utf8).write(to: root.appending(path: "manifest.json"))
    try BackupArchive(directory: root).pack()
    try FileManager.default.copyItem(at: root.appending(path: "backup.tar.gz"), to: target.appending(path: "backup.tar.gz"))
    try BackupArchive(directory: target).unpack()
    #expect(try Data(contentsOf: target.appending(path: "database.sqlite")) == database)
    #expect(throws: TarGzipArchive.Failure.self) { try BackupArchive(directory: target).unpack() }
}

@Test(arguments: [["../other"], ["manifest.json"], ["database.sqlite", "database.sqlite"]])
func rejectsInvalidBackupContents(names: [String]) throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    let writer = try TarGzipArchive(url: root.appending(path: "backup.tar.gz"), writing: true)
    for name in names {
        try writer.writeHeader(path: name, size: 1)
        try writer.writeBlob(Data([1]))
    }
    try writer.close()
    #expect(throws: TarGzipArchive.Failure.self) { try BackupArchive(directory: root).unpack() }
}
