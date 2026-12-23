import DahliaLindera
import Foundation

final class SearchAnalyzer {
    enum Failure: Error { case version, dictionary, analysis }

    struct Dictionaries: Decodable {
        var system: String?
        var user: String?
    }

    struct Token: Encodable {
        let word: String
        let start: Int32
        let end: Int32
    }

    private let handle: UnsafeMutableRawPointer

    init(_ paths: Dictionaries) throws {
        guard String(cString: dahlia_lindera_analyzer_version()) == "dahlia_lindera_ipadic_v1",
              String(cString: dahlia_lindera_config_hash()) == "e4e5d5c88f88895432fe3ec7e98b00ee2f05ca9ff6d78b47dda780ba6f5f308c"
        else { throw Failure.version }
        var analyzer: UnsafeMutableRawPointer?
        let status = (paths.system ?? "embedded://ipadic").withCString { dictionary in
            if let path = paths.user {
                return path.withCString { dahlia_lindera_create_with_dictionaries(dictionary, $0, &analyzer) }
            }
            return dahlia_lindera_create_with_dictionaries(dictionary, nil, &analyzer)
        }
        guard status == DahliaLinderaStatusOK.rawValue, let analyzer else { throw Failure.dictionary }
        handle = analyzer
    }

    deinit { dahlia_lindera_delete(handle) }

    func tokenize(_ text: String) throws -> [Token] {
        var tokens: [Token] = []
        let status = withUnsafeMutablePointer(to: &tokens) { output in
            Data(text.utf8).withUnsafeBytes { bytes in
                dahlia_lindera_tokenize(handle, bytes.bindMemory(to: UInt8.self).baseAddress, UInt(bytes.count), output) {
                    context, word, length, start, end in
                    guard let context, let word, start >= 0, end >= start else { return 1 }
                    let buffer = UnsafeBufferPointer(start: word, count: Int(length))
                    let token = Token(word: String(decoding: buffer, as: UTF8.self), start: start, end: end)
                    context.assumingMemoryBound(to: [Token].self).pointee.append(token)
                    return 0
                }
            }
        }
        guard status == DahliaLinderaStatusOK.rawValue else { throw Failure.analysis }
        return tokens
    }
}

@main
enum DahliaSearch {
    static func main() {
        do { try serve() } catch { exit(EXIT_FAILURE) }
    }

    private static func serve() throws {
        Thread.current.qualityOfService = .utility
        let decoder = JSONDecoder()
        let encoder = JSONEncoder()
        guard let line = readLine() else { return }
        let analyzer = try SearchAnalyzer(decoder.decode(SearchAnalyzer.Dictionaries.self, from: Data(line.utf8)))
        try FileHandle.standardOutput.write(contentsOf: Data("ready\n".utf8))
        while let input = readLine() {
            let fields = try decoder.decode([String].self, from: Data(input.utf8))
            var response = try encoder.encode(fields.map(analyzer.tokenize))
            response.append(10)
            try FileHandle.standardOutput.write(contentsOf: response)
        }
    }
}
