import Foundation
import Testing
@testable import DahliaNative

private func inDocuments(_ run: (URL, URL, ChatFileReply) throws -> Void) throws {
    let manager = FileManager.default
    let home = URL(filePath: "/private/tmp").appending(path: UUID().uuidString)
    let root = home.appending(path: "文書")
    try manager.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? manager.removeItem(at: home) }
    let selected = try ChatFileRequest(home: home.path, root: root.path, action: .select).perform()
    try run(home, root, selected)
}

@Test func chatFileAtomicCreateAndEdit() throws {
    try inDocuments { home, root, selected in
        let name = "議事録.md"
        let path = root.appending(path: name).path
        let prepare = ChatFileRequest(home: home.path, root: root.path, action: .prepare, identity: selected.identity, relative: name)
        let create = try ChatFileRequest(home: home.path, root: root.path, action: .create, identity: selected.identity,
                                         relative: name, version: prepare.perform().version, body: "draft")
        let created = try create.perform()
        #expect(throws: Error.self) { try create.perform() }
        let access = ChatFileRequest(home: home.path, root: path, action: .read, identity: created.identity)
        let document = try access.perform()
        #expect(document.body == "draft")
        let edit = ChatFileRequest(home: home.path, root: path, action: .replace, identity: created.identity,
                                   version: document.version, body: "承認済み\n")
        let replacement = try edit.perform()
        #expect(throws: Error.self) { try access.perform() }
        #expect(throws: Error.self) { try edit.perform() }
        #expect(try ChatFileRequest(home: home.path, root: path, action: .read, identity: replacement.identity).perform().body == "承認済み\n")
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == [name])
    }
}

@Test func chatFileChecksWriteAccessWithoutModifyingTheSelection() throws {
    try inDocuments { home, root, selected in
        let manager = FileManager.default
        let note = root.appending(path: "note.txt")
        try Data("original".utf8).write(to: note)
        let folder = ChatFileRequest(home: home.path, root: root.path, action: .checkWrite)
        let document = ChatFileRequest(home: home.path, root: note.path, action: .checkWrite)
        #expect(try folder.perform().identity == selected.identity)
        #expect(try document.perform().body == nil)
        try manager.setAttributes([.posixPermissions: 0o400], ofItemAtPath: note.path)
        #expect(throws: Error.self) { try document.perform() }
        #expect(try ChatFileRequest(home: home.path, root: note.path, action: .select).perform().directory == false)
        #expect(throws: Error.self) {
            try ChatFileRequest(home: home.path, root: root.path, action: .checkWrite, relative: "note.txt").perform()
        }
        #expect(try String(contentsOf: note, encoding: .utf8) == "original")
        #expect(try manager.contentsOfDirectory(atPath: root.path) == ["note.txt"])
    }
}

@Test func chatFileRejectsStaleApproval() throws {
    try inDocuments { home, root, selected in
        let manager = FileManager.default
        let note = root.appending(path: "note.txt")
        try Data("first".utf8).write(to: note)
        let read = ChatFileRequest(home: home.path, root: root.path, action: .read, identity: selected.identity, relative: "note.txt")
        let edit = try ChatFileRequest(home: home.path, root: root.path, action: .replace, identity: selected.identity,
                                       relative: "note.txt", version: read.perform().version, body: "changed")
        try Data("unrelated edit".utf8).write(to: note)
        #expect(throws: Error.self) { try edit.perform() }
        #expect(try String(contentsOf: note, encoding: .utf8) == "unrelated edit")
        try manager.moveItem(at: root, to: home.appending(path: "saved"))
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        try Data().write(to: note)
        #expect(throws: Error.self) { try read.perform() }
    }
}

@Test func chatFileLimitsAndProtection() throws {
    try inDocuments { home, root, selected in
        let manager = FileManager.default
        let note = root.appending(path: "note.txt")
        let folder = root.appending(path: "子")
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("note".utf8).write(to: note)
        try Data("memo".utf8).write(to: folder.appending(path: "notes.md"))
        try manager.createSymbolicLink(at: root.appending(path: "link"), withDestinationURL: folder)
        try manager.createSymbolicLink(at: root.appending(path: "link.txt"), withDestinationURL: note)
        try manager.linkItem(at: note, to: home.appending(path: "outside.txt"))
        for name in [".hidden.txt", "CLAUDE.md", "file.db"] { try Data().write(to: root.appending(path: name)) }
        let list = try ChatFileRequest(home: home.path, root: root.path, action: .list, identity: selected.identity).perform()
        #expect(list.entries == ["子/"])
        func read(_ relative: String) throws -> String? {
            try ChatFileRequest(home: home.path, root: root.path, action: .read, identity: selected.identity, relative: relative).perform().body
        }
        #expect(try read("子/notes.md") == "memo")
        for name in ["link/notes.md", "link.txt", "note.txt", "../outside.txt", ".hidden.txt", "CLAUDE.md", "file.db", "/note.txt", "子//notes.md"] {
            #expect(throws: Error.self) { try read(name) }
        }
        for name in ["Library", "Dahlia-Development", ".dahlia", "Dahlia/agents", "Applications", "Data.app"] {
            let path = home.appending(path: name)
            try manager.createDirectory(at: path, withIntermediateDirectories: true)
            #expect(throws: Error.self) { try ChatFileRequest(home: home.path, root: path.path, action: .select).perform() }
        }
        for data in [Data([0]), Data([0xFF]), Data(repeating: 65, count: DocumentHandle.limit + 1)] {
            try data.write(to: root.appending(path: "bad.txt"))
            #expect(throws: Error.self) { try read("bad.txt") }
        }
    }
}
