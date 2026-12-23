import Foundation
import Testing
@testable import DahliaNative

@Test func nodePreviewUsesOfflineCopyAndStops() async throws {
    let root = URL(fileURLWithPath: "/private/tmp/" + UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    let source = """
    require('node:fs').writeFileSync('temporary.txt', 'ok');
    require('node:http').createServer((request,response)=>response.end(request.url+':'+process.env.npm_config_offline)).listen(8000);
    """
    try Data(source.utf8).write(to: root.appending(path: "server.cjs"))
    let definition = AgentViewDefinition(project: root.path, title: "Test", command: "node server.cjs", preview: "/report")
    let processes = AgentViewProcesses()
    let process = AgentViewProcess()
    do {
        let url = try await processes.start(process, project: root, definition: definition)
        let (data, _) = try await URLSession.shared.data(from: url)
        #expect(String(decoding: data, as: UTF8.self) == "/report:true")
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: "temporary.txt").path))
    } catch {
        print(await process.status().log)
        await processes.shutdown()
        throw error
    }
    await processes.shutdown()
    #expect(await !process.status().running)
}
