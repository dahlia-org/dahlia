import DahliaFoundation
import Foundation
@testable import DahliaAI
#if canImport(Testing)
    import Testing

    struct AgentViewTests {
        @Test func legacyAnalystViewsKeepTheirFilesAfterEditing() throws {
            let home = URL(fileURLWithPath: CanonicalPath.realPath(FileManager.default.temporaryDirectory), isDirectory: true)
                .appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: home) }
            let legacy = #"[{"id":"\#(UUID())","kind":"workspace","name":"Dashboard","path":"dashboard.html"}]"#
            try Data(legacy.utf8).write(to: home.appending(path: "views.json"))
            #expect(try AgentViews.load(home).first?.path == "dashboard.html")
            let original = try AgentViews.load(home, analyzesAccounts: true)
            #expect(original.first?.path == "Accounts/dashboard.html")
            let edited = original + [AgentViewDefinition(name: "Other", kind: .workspace, path: "dashboard.html")]
            try AgentViews.save(edited, home: home, replacing: original, analyzesAccounts: true)
            #expect(try AgentViews.load(home, analyzesAccounts: true) == edited)
        }

        @Test func templateAndEdits() throws {
            let home = URL(fileURLWithPath: CanonicalPath.realPath(FileManager.default.temporaryDirectory), isDirectory: true)
                .appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: home) }
            #expect(try AgentViews.load(home).isEmpty)
            let html = AgentViewDefinition(name: "Report", path: "daily/index.html")
            let app = AgentViewDefinition(name: "App", kind: .app, path: "app", command: "npm run dev")
            let views = AgentViews([html, app], files: [html.path: "Report"])
            try views.install(in: home)
            #expect(try AgentViews.load(home) == [html, app])
            let file = home.appending(path: "views").appending(path: html.path)
            #expect(try AgentViews.read(file, limit: 6) == Data("Report".utf8))
            try AgentViews.save([html], home: home, replacing: [html, app])
            #expect(throws: Error.self) { try AgentViews.save([], home: home, replacing: [html, app]) }
            #expect(throws: Error.self) { try views.install(in: home) }
            #expect(try AgentViews.load(home) == [html])
            #expect(throws: Error.self) { try AgentViews.check([html, html]) }
            #expect(throws: Error.self) { try AgentViews.read(file, limit: 3) }
            let link = home.appending(path: "link")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file.deletingLastPathComponent())
            #expect(throws: Error.self) { try AgentViews.read(link.appending(path: "index.html"), limit: 100) }
            #expect(AgentViews.validHTML("Aster/dashboard.HTML"))
            #expect(!AgentViews.validHTML("../dashboard.html"))
            for path in ["../other.html", "/outside", "a/../b", "a//b", "a\\b", ".ssh", "file://abc"] {
                #expect(!AgentViews.valid(path))
            }
        }

        @Test(.enabled(if: CommandLineToolLocator.executableURL(named: "npm") != nil))
        func localServer() async throws {
            let home = URL(fileURLWithPath: CanonicalPath.realPath(FileManager.default.temporaryDirectory), isDirectory: true)
                .appending(path: UUID().uuidString)
            let project = home.appending(path: "server")
            try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: home) }
            let secret = home.appending(path: "secret")
            try Data("private".utf8).write(to: secret)
            try Data(#"{"scripts":{"dev":"node server.js"}}"#.utf8).write(to: project.appending(path: "package.json"))
            let source = """
            const fs = require('fs'), net = require('net');
            if (process.env.USER) process.exit(2);
            try { fs.readFileSync('\(secret.path)'); process.exit(3); } catch {}
            net.connect(1, '127.0.0.1').on('error', err => {
              if (!['EPERM','EACCES'].includes(err.code)) throw err;
              console.log('blocked');
              require('http').createServer((req,res) => res.end('ready'+req.url)).listen(process.env.PORT);
            });
            """
            try Data(source.utf8).write(to: project.appending(path: "server.js"))
            let view = AgentViewDefinition(name: "App", kind: .app, path: "server", command: "npm run dev", preview: "/test")
            let jobs = AgentViewProcesses()
            let process = AgentViewProcess()
            do {
                let url = try await jobs.start(process, project: project, definition: view)
                #expect(url.host == "127.0.0.1")
                let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4)
                let session = URLSession(configuration: .ephemeral)
                let (data, _) = try await session.data(for: request)
                #expect(String(decoding: data, as: UTF8.self) == "ready/test")
                #expect(await process.status().log.contains("blocked"))
                await jobs.shutdown()
                #expect(await (try? session.data(for: request)) == nil)
                #expect(await process.status().running == false)
                await #expect(throws: CancellationError.self) {
                    try await jobs.start(AgentViewProcess(), project: project, definition: view)
                }
            } catch {
                await Issue.record("Local preview: \(error) \(process.status().log)")
                await jobs.shutdown()
            }
        }
    }
#endif
