import DahliaStorage
import Foundation
import GRDB

/// Shared matching semantics; callers retain their own result projection and cursor contract.
extension SearchQueryService {
    static func orderedQueryTokens(
        _ tokens: [String],
        vocabulary: String = "search_documents_fts_vocab",
        in db: Database
    ) throws -> [FTSQueryToken] {
        try tokens.enumerated().map { ordinal, token in
            let isPrefix = ordinal == tokens.count - 1
            let estimatedDocuments: Int = if isPrefix {
                try Int.fetchOne(
                    db,
                    sql: """
                    SELECT COALESCE(SUM(doc), 0) FROM \(vocabulary)
                    WHERE term >= ? AND term < ?
                    """,
                    arguments: [token, token + "\u{10FFFF}"]
                ) ?? 0
            } else {
                try Int.fetchOne(
                    db,
                    sql: "SELECT doc FROM \(vocabulary) WHERE term = ?",
                    arguments: [token]
                ) ?? 0
            }
            return FTSQueryToken(
                ordinal: ordinal,
                token: token,
                query: SearchFTS5Tokenizer.quotedQueryToken(token, isPrefix: isPrefix),
                estimatedDocuments: estimatedDocuments
            )
        }.sorted {
            if $0.estimatedDocuments != $1.estimatedDocuments {
                return $0.estimatedDocuments < $1.estimatedDocuments
            }
            return $0.token.count > $1.token.count
        }
    }

    static func meetingCandidates(
        queryTokens: [FTSQueryToken],
        workspaceID workspaceId: UUID,
        policy: MeetingSearchRankingPolicy = .standard,
        filters: (condition: String, arguments: StatementArguments) = ("", [])
    ) -> SearchCandidates {
        guard let seed = queryTokens.first else { return SearchCandidates(sql: "SELECT NULL WHERE 0", arguments: []) }
        let remaining = queryTokens.dropFirst()
        let requirements = remaining.map { _ in
            """
            EXISTS (
                SELECT 1
                FROM search_documents AS matching_documents
                CROSS JOIN search_documents_fts
                WHERE matching_documents.meetingId = seed_documents.meetingId
                  AND matching_documents.kind = 'meeting'
                  AND search_documents_fts.rowid = matching_documents.id
                  AND search_documents_fts MATCH ?
            )
            """
        }.joined(separator: " AND ")
        var arguments: StatementArguments = [policy.matchExpression(seed.query), workspaceId]
        arguments += filters.arguments
        arguments += StatementArguments(remaining.map { policy.matchExpression($0.query) })
        return SearchCandidates(
            sql: """
            WITH seed_documents AS MATERIALIZED (
                SELECT search_documents.meetingId AS meetingId
                FROM search_documents_fts
                JOIN search_documents ON search_documents.id = search_documents_fts.rowid
                JOIN meetings ON meetings.id = search_documents.meetingId
                WHERE search_documents_fts MATCH ?
                  AND search_documents.workspace_id = ?
                  AND search_documents.kind = 'meeting'
                  \(filters.condition)
                GROUP BY search_documents.meetingId
            )
            SELECT seed_documents.meetingId
            FROM seed_documents
            \(requirements.isEmpty ? "" : "WHERE \(requirements)")
            """,
            arguments: arguments
        )
    }

}
