#if canImport(Testing)
    import DahliaFoundation
    import Foundation
    import Testing

    struct ResourceLocatorTests {
        @Test func locatorsKeepResourceOwnersSeparate() throws {
            let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            func locator(_ name: String) throws -> ResourceLocator {
                let root = directory.appending(path: name + ".bundle")
                let resources = root.appending(path: "Contents/Resources")
                try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
                try Data(name.utf8).write(to: resources.appending(path: "probe.txt"))
                let info = ["CFBundleIdentifier": "test.resources." + name, "CFBundlePackageType": "BNDL"]
                try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                    .write(to: root.appending(path: "Contents/Info.plist"))
                return try ResourceLocator(bundle: #require(Bundle(url: root)))
            }
            let first = try locator("first")
            let second = try locator("second")
            #expect(try String(contentsOf: #require(first.url(forResource: "probe", withExtension: "txt")), encoding: .utf8) == "first")
            #expect(try String(contentsOf: #require(second.url(forResource: "probe", withExtension: "txt")), encoding: .utf8) == "second")
            #expect(ResourceLocator.unavailable.url(forResource: "probe", withExtension: "txt") == nil)
        }
    }
#endif
