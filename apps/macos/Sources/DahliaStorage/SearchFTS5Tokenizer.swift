import DahliaFoundation
import DahliaLindera
import Foundation
import GRDB

public final class SearchFTS5Tokenizer: FTS5CustomTokenizer {
    public static let name = "dahlia_lindera_ipadic_v1"
    public static let configurationHash = "e4e5d5c88f88895432fe3ec7e98b00ee2f05ca9ff6d78b47dda780ba6f5f308c"

    private var analyzer: UnsafeMutableRawPointer?
    private var loadedConfiguration: SearchDictionaryConfiguration?
    private unowned let database: Database

    public init(db: Database, arguments: [String]) throws {
        database = db
        guard arguments.isEmpty else {
            throw DatabaseError(resultCode: .SQLITE_ERROR, message: "Search tokenizer accepts no arguments")
        }
        guard String(cString: dahlia_lindera_analyzer_version()) == Self.name,
              String(cString: dahlia_lindera_config_hash()) == Self.configurationHash
        else {
            throw DatabaseError(resultCode: .SQLITE_ERROR, message: "Search tokenizer version mismatch")
        }
    }

    deinit {
        dahlia_lindera_delete(analyzer)
    }

    public func tokenize(
        context: UnsafeMutableRawPointer?,
        tokenization _: FTS5Tokenization,
        pText: UnsafePointer<CChar>?,
        nText: Int32,
        tokenCallback: @escaping FTS5TokenCallback
    ) -> Int32 {
        guard nText >= 0, let context else { return 1 }
        do {
            // Read on this connection so WAL snapshots use the same dictionary for query and index.
            let configuration = try SearchDictionaryConfiguration.read(in: database)
            if analyzer == nil || loadedConfiguration != configuration {
                let replacement = try configuration.makeAnalyzer()
                dahlia_lindera_delete(analyzer)
                analyzer = replacement
                loadedConfiguration = configuration
            }
        } catch {
            return 1
        }

        struct CallbackContext {
            let sqliteContext: UnsafeMutableRawPointer
            let callback: FTS5TokenCallback
        }
        var callbackContext = CallbackContext(sqliteContext: context, callback: tokenCallback)
        return withUnsafeMutablePointer(to: &callbackContext) { callbackContextPointer in
            dahlia_lindera_tokenize(
                analyzer,
                pText.map { UnsafeRawPointer($0).assumingMemoryBound(to: UInt8.self) },
                UInt(nText),
                callbackContextPointer
            ) { rawContext, token, tokenLength, startOffset, endOffset in
                guard let rawContext, let token else { return 1 }
                let bridge = rawContext.assumingMemoryBound(to: CallbackContext.self).pointee
                return bridge.callback(
                    bridge.sqliteContext,
                    0,
                    UnsafeRawPointer(token).assumingMemoryBound(to: CChar.self),
                    Int32(tokenLength),
                    startOffset,
                    endOffset
                )
            }
        }
    }

    public static func register(in db: Database) throws {
        db.add(tokenizer: Self.self)
    }

    public static func queryTokens(for query: String, in db: Database) throws -> [String] {
        guard query.count >= 2 else { return [] }
        let tokenizer = try db.makeTokenizer(tokenizerDescriptor())
        return try Array(tokenizer.tokenize(query: query).prefix(16).map(\.token))
    }

    /// 最初に一致したクエリトークンの前後を切り出す。search_documents_fts は contentless なので FTS5 の snippet() は使えない。
    public static func snippet(_ text: String, matching tokens: [String]) -> String {
        let maximumLength = 180
        guard text.count > maximumLength else { return text }
        guard let match = tokens.lazy.compactMap({ token in
            text.range(of: token, options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        }).min(by: { $0.lowerBound < $1.lowerBound })
        else { return String(text.prefix(maximumLength)) }
        let start = text.index(match.lowerBound, offsetBy: -60, limitedBy: text.startIndex) ?? text.startIndex
        let end = text.index(start, offsetBy: maximumLength, limitedBy: text.endIndex) ?? text.endIndex
        return "\(start == text.startIndex ? "" : "…")\(text[start ..< end])\(end == text.endIndex ? "" : "…")"
    }

    public static func quotedQueryToken(_ token: String, isPrefix: Bool) -> String {
        "\"\(token.replacingOccurrences(of: "\"", with: "\"\""))\"\(isPrefix ? "*" : "")"
    }

    /// screenshot 検索のランキング式。caption は AI 生成の解釈でハルシネーションがあり得るため、
    /// 実際に写っている文字である ocr より低い重みを与える。
    /// 重みは ScreenshotOCRSearchMigration が定義する search_documents_fts のカラム位置に対応し、
    /// ScreenshotOCRSearchTests.ocrMatchRanksAboveCaptionOnlyMatch がカラム順をピン留めしている。
    public static let screenshotRankingSQL =
        "bm25(search_documents_fts, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 0.4)"
}
