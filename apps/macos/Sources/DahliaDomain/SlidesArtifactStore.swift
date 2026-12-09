import DahliaFoundation
import Foundation
import GRDB

/// One slides artifact as `get_slides` returns it. Page bodies are present only for the pages asked for.
public struct SlidesArtifactState: Equatable, Sendable {
    public struct Page: Equatable, Sendable {
        public let id: UUID
        public let revision: Int
        public let body: JSONValue?
    }

    public let id: UUID
    public let title: String
    public let header: JSONValue
    public let revision: Int
    public let pages: [Page]
    public let meetingIDs: [UUID]
    public let updatedAt: Date
}

public struct SlidesArtifactSummary: Equatable, Sendable {
    public let id: UUID
    public let title: String
    public let pageCount: Int
    public let meetingIDs: [UUID]
    public let updatedAt: Date
}

public struct SlidesUpdateResult: Equatable, Sendable {
    public struct BrokenLink: Equatable, Sendable {
        public let pageID: UUID
        public let target: String
    }

    public let state: SlidesArtifactState
    /// Page IDs `insert` created, in operation order.
    public let insertedPageIDs: [UUID]
    /// `[name](#target)` links whose target page does not exist (yet). They are reported, not rejected.
    public let brokenLinks: [BrokenLink]
}

public enum SlidesArtifact {
    public static let kind = "slides"
    public static let maximumPages = 200
    public static let maximumPageBytes = 64 * 1024
    public static let maximumOperations = 50
    public static let maximumTitleLength = 200
    public static let maximumListLimit = 100
}

public extension MeetingAccessStore {
    func listSlides(meetingID: UUID?, limit: Int) throws -> [SlidesArtifactSummary] {
        try readAccess.read { db in
            try requireArtifactTables(in: db)
            if let meetingID { try requireArtifactMeeting(meetingID, in: db) }
            let rows = try Row.fetchAll(db, sql: """
            SELECT a.id, a.title, a.updatedAt, (SELECT COUNT(*) FROM artifact_pages p WHERE p.artifactId = a.id) AS pageCount
            FROM artifacts a
            WHERE a.workspace_id = ? AND a.kind = ?
                AND (? IS NULL OR EXISTS(SELECT 1 FROM meeting_artifacts m WHERE m.artifactId = a.id AND m.meetingId = ?))
            ORDER BY a.updatedAt DESC, a.id DESC LIMIT ?
            """, arguments: [workspaceID, SlidesArtifact.kind, meetingID, meetingID, limit])
            return try rows.map { row in
                let id: UUID = row["id"]
                return try SlidesArtifactSummary(
                    id: id, title: row["title"], pageCount: row["pageCount"],
                    meetingIDs: linkedMeetings(artifactID: id, in: db), updatedAt: row["updatedAt"]
                )
            }
        }
    }

    /// `nil` includes every body in the same read snapshot, for rendering; an empty array includes no bodies.
    func slides(artifactID: UUID, pageIDs: [UUID]?) throws -> SlidesArtifactState {
        try readAccess.read { db in
            try requireArtifactTables(in: db)
            let stored = try storedSlides(artifactID: artifactID, in: db)
            let pageIDs = pageIDs ?? stored.pages.map(\.id)
            let known = Set(stored.pages.map(\.id))
            if let index = pageIDs.firstIndex(where: { !known.contains($0) }) {
                throw SlidesNotationError(message: "page_ids[\(index)]: no page of this artifact has this id")
            }
            return stored.state(bodies: Set(pageIDs))
        }
    }

    /// Compiles before taking the writer, then saves the complete update atomically if its snapshot is still current.
    func updateSlides(artifactID: UUID?, meetingID: UUID?, operations: [JSONValue]) throws -> SlidesUpdateResult {
        try saveSlidesUpdate(prepareSlidesUpdate(artifactID: artifactID, meetingID: meetingID, operations: operations))
    }

    internal func prepareSlidesUpdate(artifactID: UUID?, meetingID: UUID?, operations: [JSONValue]) throws -> PreparedSlidesUpdate {
        try requireWriteAccess()
        let original = try readAccess.read { db in
            try requireArtifactTables(in: db)
            return try artifactID.map { try storedSlides(artifactID: $0, in: db) } ?? StoredSlides(
                id: UUID.v7(), title: "", header: .object([:]), revision: 0, pages: [], meetingIDs: [], updatedAt: .now
            )
        }
        var deck = original
        if artifactID == nil, let meetingID { deck.meetingIDs = [meetingID] }
        let check = try SlidesBuildCheck()
        let inserted = try deck.apply(operations, check: check, makeID: UUID.v7) { meetingID in
            try readAccess.read { db in try requireArtifactMeeting(meetingID, in: db) }
        }
        return PreparedSlidesUpdate(original: original, deck: deck, inserted: inserted)
    }

    internal func saveSlidesUpdate(_ prepared: PreparedSlidesUpdate) throws -> SlidesUpdateResult {
        try requireWriteAccess()
        let result = try writeAccess.write { db in
            try requireArtifactTables(in: db)
            let original = prepared.original
            if original.revision > 0 {
                guard try storedSlides(artifactID: original.id, in: db) == original else {
                    throw MeetingAccessError.slidesRevisionConflict
                }
            }
            let deck = prepared.deck
            for meetingID in deck.meetingIDs {
                try requireArtifactMeeting(meetingID, in: db)
            }
            try save(deck, replacing: original, in: db)
            let saved = try storedSlides(artifactID: deck.id, in: db)
            return SlidesUpdateResult(state: saved.state(bodies: []), insertedPageIDs: prepared.inserted, brokenLinks: deck.brokenLinks)
        }
        DahliaArtifactChangeNotification.post(artifactID: result.state.id, workspaceID: workspaceID)
        return result
    }

    private func requireArtifactTables(in db: Database) throws {
        _ = try fetchWorkspace(in: db)
        guard try db.tableExists("artifacts") else { throw MeetingAccessError.databaseUpgradeRequired }
    }

    private func requireArtifactMeeting(_ meetingID: UUID, in db: Database) throws {
        guard try Bool.fetchOne(
            db, sql: "SELECT EXISTS(SELECT 1 FROM meetings WHERE id = ? AND workspace_id = ?)", arguments: [meetingID, workspaceID]
        ) == true else { throw MeetingAccessError.meetingNotFound }
    }

    private func linkedMeetings(artifactID: UUID, in db: Database) throws -> [UUID] {
        try UUID.fetchAll(
            db,
            sql: "SELECT meetingId FROM meeting_artifacts WHERE artifactId = ? ORDER BY createdAt, meetingId",
            arguments: [artifactID]
        )
    }

    private func storedSlides(artifactID: UUID, in db: Database) throws -> StoredSlides {
        guard let row = try Row.fetchOne(db, sql: """
        SELECT title, header, revision, updatedAt FROM artifacts WHERE id = ? AND workspace_id = ? AND kind = ?
        """, arguments: [artifactID, workspaceID, SlidesArtifact.kind]) else { throw MeetingAccessError.artifactNotFound }
        let pages = try Row.fetchAll(
            db, sql: "SELECT id, revision, body FROM artifact_pages WHERE artifactId = ? ORDER BY position, id", arguments: [artifactID]
        ).map { row in
            try StoredSlides.Page(id: row["id"], revision: row["revision"], body: Self.decode(row["body"]))
        }
        return try StoredSlides(
            id: artifactID, title: row["title"], header: Self.decode(row["header"]), revision: row["revision"],
            pages: pages, meetingIDs: linkedMeetings(artifactID: artifactID, in: db), updatedAt: row["updatedAt"]
        )
    }

    private func save(_ deck: StoredSlides, replacing original: StoredSlides, in db: Database) throws {
        let now = Date()
        if original.revision == 0 {
            try db.execute(sql: """
            INSERT INTO artifacts (id, workspace_id, kind, apiVersion, title, header, revision, createdAt, updatedAt)
            VALUES (?, ?, ?, ?, ?, ?, 1, ?, ?)
            """, arguments: [deck.id, workspaceID, SlidesArtifact.kind, SlidesNotation.apiVersion, deck.title, Self.encode(deck.header), now, now])
        } else {
            try db.execute(sql: """
            UPDATE artifacts SET title = ?, header = ?, revision = revision + 1, updatedAt = ? WHERE id = ?
            """, arguments: [deck.title, Self.encode(deck.header), now, deck.id])
        }
        let before = Dictionary(uniqueKeysWithValues: original.pages.enumerated().map { ($1.id, (position: $0, page: $1)) })
        let kept = Set(deck.pages.map(\.id))
        for page in original.pages where !kept.contains(page.id) {
            try db.execute(sql: "DELETE FROM artifact_pages WHERE id = ?", arguments: [page.id])
        }
        for (position, page) in deck.pages.enumerated() {
            guard let previous = before[page.id] else {
                try db.execute(sql: """
                INSERT INTO artifact_pages (id, artifactId, position, body, revision, updatedAt) VALUES (?, ?, ?, ?, 1, ?)
                """, arguments: [page.id, deck.id, position, Self.encode(page.body), now])
                continue
            }
            if previous.page.body != page.body {
                try db.execute(sql: """
                UPDATE artifact_pages SET position = ?, body = ?, revision = revision + 1, updatedAt = ? WHERE id = ?
                """, arguments: [position, Self.encode(page.body), now, page.id])
            } else if previous.position != position {
                // Reordering keeps the page revision, so views move the page without redrawing it.
                try db.execute(sql: "UPDATE artifact_pages SET position = ? WHERE id = ?", arguments: [position, page.id])
            }
        }
        let linked = Set(original.meetingIDs)
        for meetingID in deck.meetingIDs where !linked.contains(meetingID) {
            try db.execute(
                sql: "INSERT INTO meeting_artifacts (meetingId, artifactId, createdAt) VALUES (?, ?, ?)",
                arguments: [meetingID, deck.id, now]
            )
        }
        for meetingID in linked.subtracting(deck.meetingIDs) {
            try db.execute(sql: "DELETE FROM meeting_artifacts WHERE meetingId = ? AND artifactId = ?", arguments: [meetingID, deck.id])
        }
    }

    private static func decode(_ string: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(string.utf8))
    }

    fileprivate static func encode(_ value: JSONValue) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try String(decoding: encoder.encode(value), as: UTF8.self)
    }
}

/// The artifact while operations apply; nothing is written until every operation succeeds.
private struct StoredSlides: Equatable {
    struct Page: Equatable {
        let id: UUID
        var revision: Int
        var body: JSONValue
    }

    let id: UUID
    var title: String
    var header: JSONValue
    let revision: Int
    var pages: [Page]
    var meetingIDs: [UUID]
    let updatedAt: Date

    func state(bodies: Set<UUID>) -> SlidesArtifactState {
        SlidesArtifactState(
            id: id, title: title, header: header, revision: revision,
            pages: pages.map { .init(id: $0.id, revision: $0.revision, body: bodies.contains($0.id) ? $0.body : nil) },
            meetingIDs: meetingIDs, updatedAt: updatedAt
        )
    }

    var brokenLinks: [SlidesUpdateResult.BrokenLink] {
        let targets = Set(pages.map { TypeID.encode($0.id, as: .page) })
        return pages.flatMap { page in
            SlidesNotation.pageLinks(in: page.body).filter { !targets.contains($0) }.map { .init(pageID: page.id, target: $0) }
        }
    }

    /// Returns the IDs `insert` created. `requireMeeting` checks a meeting belongs to this Workspace.
    mutating func apply(
        _ operations: [JSONValue], check: SlidesBuildCheck, makeID: () -> UUID, requireMeeting: (UUID) throws -> Void
    ) throws -> [UUID] {
        let count = operations.reduce(0) { $0 + ($1.objectValue?["insert"]?.arrayValue?.count ?? 1) }
        guard !operations.isEmpty, count <= SlidesArtifact.maximumOperations else {
            throw SlidesNotationError(
                message: "operations must contain 1 to \(SlidesArtifact.maximumOperations) operations (each inserted page counts)"
            )
        }
        var inserted: [UUID] = []
        for (index, operation) in operations.enumerated() {
            try apply(operation, at: "operations[\(index)]", inserted: &inserted, check: check, makeID: makeID, requireMeeting: requireMeeting)
        }
        guard pages.count <= SlidesArtifact.maximumPages else {
            throw SlidesNotationError(message: "The artifact would have more than \(SlidesArtifact.maximumPages) pages")
        }
        return inserted
    }

    private mutating func apply(
        _ operation: JSONValue,
        at path: String,
        inserted: inout [UUID],
        check: SlidesBuildCheck,
        makeID: () -> UUID,
        requireMeeting: (UUID) throws -> Void
    ) throws {
        let (object, name) = try Self.validatedOperation(operation, at: path)
        let value = object[name]!
        switch name {
        case "insert":
            guard let bodies = value.arrayValue,
                  !bodies.isEmpty else { throw SlidesNotationError(message: "\(path).insert: must be a non-empty array of pages") }
            let ids = bodies.map { _ in makeID() }
            for (offset, body) in bodies.enumerated() {
                try validate(body, check: check, at: "\(path).insert[\(offset)]")
            }
            let position = try anchorPosition(object, at: path, moving: nil) ?? pages.endIndex
            pages.insert(contentsOf: zip(ids, bodies).map { Page(id: $0, revision: 0, body: $1) }, at: position)
            inserted += ids
        case "update":
            guard var body = value.objectValue, let id = try body["id"].map({ try Self.pageID($0, at: "\(path).update.id") }) else {
                throw SlidesNotationError(message: "\(path).update: must be a page with the id of an existing page")
            }
            body.removeValue(forKey: "id")
            guard let index = pages.firstIndex(where: { $0.id == id }) else {
                throw SlidesNotationError(message: "\(path).update.id: no page of this artifact has this id")
            }
            try validate(.object(body), check: check, at: "\(path).update")
            pages[index].body = .object(body)
            try move(id, object, at: path)
        case "move":
            let id = try Self.pageID(value, at: "\(path).move")
            guard pages.contains(where: { $0.id == id })
            else { throw SlidesNotationError(message: "\(path).move: no page of this artifact has this id") }
            guard object["after"] != nil || object["before"] != nil else { throw SlidesNotationError(message: "\(path): move needs after or before") }
            try move(id, object, at: path)
        case "delete":
            let id = try Self.pageID(value, at: "\(path).delete")
            pages.removeAll { $0.id == id }
        case "title":
            guard let title = value.stringValue, title.count <= SlidesArtifact.maximumTitleLength else {
                throw SlidesNotationError(message: "\(path).title: must be a string of at most \(SlidesArtifact.maximumTitleLength) characters")
            }
            self.title = title
        case "header":
            try SlidesNotation.validateHeader(value, check: check, at: "\(path).header")
            header = value
        default:
            guard let string = value.stringValue, let meetingID = try? TypeID.decode(string, as: .meeting) else {
                throw SlidesNotationError(message: "\(path).\(name): must be a meeting TypeID (mtg_…)")
            }
            if name == "link_meeting" {
                try requireMeeting(meetingID)
                if !meetingIDs.contains(meetingID) { meetingIDs.append(meetingID) }
            } else {
                meetingIDs.removeAll { $0 == meetingID }
            }
        }
    }

    private static func validatedOperation(_ operation: JSONValue, at path: String) throws -> ([String: JSONValue], String) {
        guard let object = operation.objectValue, let name = [
            "insert",
            "update",
            "move",
            "delete",
            "title",
            "header",
            "link_meeting",
            "unlink_meeting",
        ].first(where: { object[$0] != nil })
        else {
            throw SlidesNotationError(
                message: "\(path): must be an object with one of insert, update, move, delete, title, header, link_meeting, unlink_meeting"
            )
        }
        let placed = ["insert", "update", "move"].contains(name)
        if let key = Set(object.keys).subtracting([name] + (placed ? ["after", "before"] : [])).min() {
            throw SlidesNotationError(message: "\(path): unknown key \"\(key)\"")
        }
        guard !(object["after"] != nil && object["before"] != nil) else { throw SlidesNotationError(message: "\(path): use either after or before") }
        return (object, name)
    }

    private mutating func move(_ id: UUID, _ object: [String: JSONValue], at path: String) throws {
        guard let position = try anchorPosition(object, at: path, moving: id), let index = pages.firstIndex(where: { $0.id == id }) else { return }
        let page = pages.remove(at: index)
        pages.insert(page, at: position > index ? position - 1 : position)
    }

    /// The insertion index `after` or `before` names, or nil when neither is written.
    private func anchorPosition(_ object: [String: JSONValue], at path: String, moving: UUID?) throws -> Int? {
        guard let key = ["after", "before"].first(where: { object[$0] != nil }) else { return nil }
        let anchor = try Self.pageID(object[key]!, at: "\(path).\(key)")
        guard anchor != moving, let index = pages.firstIndex(where: { $0.id == anchor }) else {
            throw SlidesNotationError(message: "\(path).\(key): no other page of this artifact has this id")
        }
        return key == "after" ? index + 1 : index
    }

    private static func pageID(_ value: JSONValue, at path: String) throws -> UUID {
        guard let string = value.stringValue, let id = try? TypeID.decode(string, as: .page) else {
            throw SlidesNotationError(message: "\(path): must be a page TypeID (page_…)")
        }
        return id
    }

    private func validate(_ body: JSONValue, check: SlidesBuildCheck, at path: String) throws {
        try SlidesNotation.validatePage(body, header: header, check: check, at: path)
        for source in SlidesNotation.imageSources(in: body) {
            let value = source.value.lowercased()
            // shortcut: images from files and screenshots arrive with the image import (plan stage 3); until then only URLs and desk-tools assets.
            guard value.hasPrefix("http://") || value.hasPrefix("https://") || value.hasPrefix("asset:") else {
                throw SlidesNotationError(message: "\(path).\(source.path): images must be http or https URLs or asset: paths for now")
            }
        }
        guard try MeetingAccessStore.encode(body).utf8.count <= SlidesArtifact.maximumPageBytes else {
            throw SlidesNotationError(message: "\(path): a page must be at most \(SlidesArtifact.maximumPageBytes) bytes")
        }
    }
}

struct PreparedSlidesUpdate {
    fileprivate let original: StoredSlides
    fileprivate let deck: StoredSlides
    fileprivate let inserted: [UUID]
}
