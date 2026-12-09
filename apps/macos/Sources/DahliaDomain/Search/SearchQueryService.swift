import DahliaStorage
import GRDB

/// Shared search and read-projection queries. All SQL executes through the caller-owned database.
package enum SearchQueryService {
    static func fullTextQuery(_ text: String, in db: Database) throws -> String? {
        let tokens = try SearchFTS5Tokenizer.queryTokens(for: text, in: db)
        guard !tokens.isEmpty else { return nil }
        return tokens.enumerated().map { index, token in
            SearchFTS5Tokenizer.quotedQueryToken(token, isPrefix: index == tokens.count - 1)
        }.joined(separator: " AND ")
    }
}

package extension SearchQueryService {
    struct SearchCandidates {
        let sql: String
        let arguments: StatementArguments
    }
}
