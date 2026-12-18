#if canImport(Testing)
    import DahliaDomain
    import DahliaFoundation
    import Foundation
    import Testing
    @testable import DahliaMCPServerLib

    struct MCPToolCatalogTests {
        @Test
        func toolDiscoveryAndValidationStayScopedToEachServer() throws {
            let directory = URL.temporaryDirectory.appending(path: UUID.v7().uuidString, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: directory) }
            let url = directory.appending(path: "dahlia.sqlite")
            try AppDatabaseManager.migratedFile(path: url.path).close()
            let writer = try DahliaMCPServer(databaseURL: url, workspaceID: .v7(), allowsWrites: true)
            let reader = try DahliaMCPServer(databaseURL: url)

            let tools = writer.workspaceToolDefinitions
            let names = try tools.map { try #require($0["name"]?.stringValue) }
            #expect(names.count == Set(names).count)
            #expect(names.contains("create_project"))
            #expect(Set(names).isDisjoint(with: ["list_slides", "get_slides", "get_slides_image", "update_slides"]))
            let shared = reader.workspaceToolDefinitions
            let sharedNames = shared.compactMap { $0["name"]?.stringValue }
            #expect(!sharedNames.contains("create_project"))
            #expect(!sharedNames.contains("get_slides"))
            #expect(shared.first { $0["name"] == "query_meetings" }?["outputSchema"] == nil)
            #expect(tools.first { $0["name"] == "query_meetings" }?["outputSchema"] != nil)
            #expect(writer.workspaceToolDefinitions == tools)

            for name in names {
                let response = writer.toolCallResponse(id: 1, name: name, arguments: ["z": true, "a": false])
                let value = try JSONDecoder().decode(MCPValue.self, from: Data(response.utf8))
                let error = try #require(value.objectValue?["error"]?.objectValue)
                #expect(error["code"] == -32602)
                #expect(error["message"] == "Unexpected parameters: a, z")
            }
        }
    }
#endif
