import Foundation
import Testing
@testable import DahliaSearch

@Test
func searchAnalyzerKeepsSourceOffsetsAfterNormalization() throws {
    let analyzer = try SearchAnalyzer(.init())
    let source = "Ｌｉｎｄｅｒａで話した"
    let tokens = try analyzer.tokenize(source)
    #expect(tokens.first?.word == "lindera")
    let verb = try #require(tokens.last)
    #expect(verb.word == "話す")
    #expect(String(decoding: Array(source.utf8)[Int(verb.start) ..< Int(verb.end)], as: UTF8.self) == "話し")
    #expect(try analyzer.tokenize("").isEmpty)
    let prefix = String(repeating: "🪷 ", count: 200) + "\0 "
    let last = try #require(analyzer.tokenize(prefix + "Ｌｉｎｄｅｒａ").last)
    #expect(last.word == "lindera")
    #expect(Int(last.start) == prefix.utf8.count)
    #expect(Int(last.end) == prefix.utf8.count + "Ｌｉｎｄｅｒａ".utf8.count)
}

@Test
func searchAnalyzerLoadsOnlyUsableUserDictionaries() throws {
    let path = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).csv")
    defer { try? FileManager.default.removeItem(at: path) }
    try "ダリア会議,カスタム名詞,ダリアカイギ\n".write(to: path, atomically: true, encoding: .utf8)
    do {
        let analyzer = try SearchAnalyzer(.init(user: path.path))
        #expect(try analyzer.tokenize("ダリア会議").map(\.word) == ["ダリア会議"])
    }
    try "ダリア会議,65535,65535,-10000,名詞,固有名詞,一般,*,*,*,ダリア会議,ダリアカイギ,ダリアカイギ\n"
        .write(to: path, atomically: true, encoding: .utf8)
    #expect(throws: SearchAnalyzer.Failure.dictionary) { try SearchAnalyzer(.init(user: path.path)) }
}
