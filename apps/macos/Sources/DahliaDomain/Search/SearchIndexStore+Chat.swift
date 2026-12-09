import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package func indexChatDocument(id: UUID, in db: Database) throws {
    guard let thread = try ChatThreadRecord.fetchOne(db, key: id.uuidString.lowercased()) else { return }
    try upsertChatDocument(threadID: thread.id, itemID: nil, title: thread.title, body: "", in: db)
}

package func indexChatItemDocument(id: UUID, in db: Database) throws {
    guard let item = try ChatItemRecord.fetchOne(db, key: id),
          let message = try JSONDecoder().decode(JSONValue.self, from: Data(item.data.utf8)).objectValue,
          message["type"]?.stringValue == "message",
          ["user", "assistant"].contains(message["role"]?.stringValue ?? "") else { return }
    let body = ChatPromptCodec.decodeTextBlocks([message["content"]?.stringValue ?? ""]).text
    try upsertChatDocument(threadID: item.threadID, itemID: id, title: "", body: body, in: db)
}

/// A Thread's title is the document without an Item. Re-indexing replaces the postings in place.
private func upsertChatDocument(threadID: String, itemID: UUID?, title: String, body: String, in db: Database) throws {
    var id = try Int64.fetchOne(
        db,
        sql: "SELECT id FROM search_chat_documents WHERE threadID = ? AND itemID IS ?",
        arguments: [threadID, itemID]
    )
    if let id {
        try db.execute(sql: "DELETE FROM search_chat_documents_fts WHERE rowid = ?", arguments: [id])
    } else {
        try db.execute(sql: "INSERT INTO search_chat_documents(threadID, itemID) VALUES (?, ?)", arguments: [threadID, itemID])
        id = db.lastInsertedRowID
    }
    try db.execute(sql: "INSERT INTO search_chat_documents_fts(rowid, title, description) VALUES (?, ?, ?)", arguments: [id, title, body])
}
