#if canImport(Testing)
    import Foundation
    import Testing
    @testable import DahliaFoundation

    struct TarGzipArchiveTests {
        @Test func extendedPathsUseUTF8ByteLengths() throws {
            let path = String(repeating: "日本語/", count: 30) + "file.bin"
            var data = TarExtendedAttributes.record(path: path)
            data.append(Data("11 size=12\n".utf8))
            let attributes = try TarExtendedAttributes(data: data)
            #expect(attributes.path == path)
            #expect(attributes.size == 12)
        }

        @Test(arguments: ["0 path=x\n", "999 path=x\n", "11 size=-1\n", "11 size=12X"])
        func invalidExtendedAttributesAreRejected(_ record: String) {
            #expect(throws: TarGzipArchive.Failure.invalidArchive) { try TarExtendedAttributes(data: Data(record.utf8)) }
        }

        @Test func decompressionAndEntryCountAreBounded() throws {
            let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".tar.gz")
            defer { try? FileManager.default.removeItem(at: url) }
            let writer = try TarGzipArchive(url: url, writing: true)
            try writer.writeHeader(path: "file", size: 2048)
            try writer.writeBlob(Data(count: 2048))
            try writer.close()

            let limitedBytes = try TarGzipArchive(url: url, maximumReadBytes: 1024)
            _ = try limitedBytes.readEntry()
            #expect(throws: TarGzipArchive.Failure.invalidArchive) { try limitedBytes.readBlob(count: 2048) }
            let limitedEntries = try TarGzipArchive(url: url, maximumEntries: 0)
            #expect(throws: TarGzipArchive.Failure.invalidArchive) { try limitedEntries.readEntry() }
        }

        @Test func strictFileReaderRejectsDirectoryHeaders() throws {
            let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".tar.gz")
            defer { try? FileManager.default.removeItem(at: url) }
            let writer = try TarGzipArchive(url: url, writing: true)
            try writer.writeHeader(path: "folder/", size: 0, kind: .directory)
            try writer.close()
            let reader = try TarGzipArchive(url: url)
            #expect(throws: TarGzipArchive.Failure.invalidArchive) { try reader.readFileHeader() }
        }
    }
#endif
