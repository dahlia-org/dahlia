import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

extension AgentDirectoryStore {
    func dreamingAllowed(_ agentID: String, threadID: String) throws -> Bool {
        try database.read { db in
            try !AgentInboxService.isPaused(in: db) && Bool.fetchOne(db, sql: """
            SELECT EXISTS(SELECT 1 FROM agents WHERE id=? AND threadID=?)
            AND NOT EXISTS(SELECT 1 FROM chat_runs WHERE threadID=? AND origin='transcript')
            AND NOT EXISTS(SELECT 1 FROM chat_runs WHERE threadID=? AND status IN ('queued','running','waitingForUser'))
            """, arguments: [agentID, threadID, threadID, threadID]) == true
        }
    }

    /// Only dialogue from user-initiated turns. Never include reasoning, tool payloads, intake or attachments.
    func dreamHistory(threadID: String, since: Date, before: Date) throws -> String {
        try database.read { db in
            let rows = try Row.fetchCursor(db, sql: """
            SELECT i.createdAt, json_extract(i.data,'$.role') AS role, json_extract(i.data,'$.content') AS body
            FROM chat_items i JOIN chat_runs r ON r.id=i.runID AND r.threadID=i.threadID
            WHERE i.threadID=? AND r.origin='user'
              AND COALESCE(r.completedAt,r.createdAt)>=? AND COALESCE(r.completedAt,r.createdAt)<?
              AND json_extract(i.data,'$.type')='message' AND json_extract(i.data,'$.role') IN ('user','assistant')
            ORDER BY i.seq DESC LIMIT 200
            """, arguments: [threadID, since, before])
            var lines: [String] = []
            var remaining = 32000
            var hasUserText = false
            let localDay = Date.ISO8601FormatStyle(timeZone: .current).year().month().day()
            while let row = try rows.next() {
                guard let body: String = row["body"], !body.isEmpty else { continue }
                let role: String = row["role"]
                let text = role == "user" ? ChatPromptCodec.visibleUserText(from: body) : body
                guard !text.isEmpty else { continue }
                let createdAt: Date = row["createdAt"]
                let day = localDay.format(createdAt)
                func encode(_ length: Int) throws -> Data {
                    try JSONEncoder().encode(["date": day, "role": role, "text": String(text.unicodeScalars.prefix(length))])
                }
                var line = try encode(8000)
                // Newer replies must leave room for the latest visible user message.
                if !hasUserText, line.count > remaining {
                    guard role == "user" else { continue }
                    while line.count > remaining, let reply = lines.popLast() {
                        remaining += reply.utf8.count + 1
                    }
                }
                if line.count > remaining {
                    guard lines.isEmpty else { break }
                    // A single record can exceed the byte budget after JSON escaping.
                    var low = 0
                    var high = 8000
                    while high - low > 1 {
                        let mid = (low + high) / 2
                        if try encode(mid).count <= remaining { low = mid } else { high = mid }
                    }
                    line = try encode(low)
                }
                if role == "user" { hasUserText = true }
                lines.append(String(decoding: line, as: UTF8.self))
                remaining -= line.count + 1
            }
            return hasUserText ? lines.reversed().joined(separator: "\n") : ""
        }
    }
}
