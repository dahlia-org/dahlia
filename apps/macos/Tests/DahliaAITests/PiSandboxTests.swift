import DahliaFoundation
import DahliaStorage
import Foundation
@testable import DahliaAI
@testable import DahliaDomain
#if canImport(Testing)
    import Testing

    struct PiSandboxTests {
        @Test
        func webWorkerContainsRepositoryReadsAndHostSignIns() throws {
            let root = FileManager.default.temporaryDirectory.appending(path: "PiWebSandbox-\(UUID())")
            defer { try? FileManager.default.removeItem(at: root) }
            let agent = root.appending(path: "agent")
            try FileManager.default.createDirectory(at: agent, withIntermediateDirectories: true)
            _ = try PiSandbox.webCommand(resources: .testApplication, agentURL: agent, nodeExecutableURL: URL(fileURLWithPath: "/bin/sh"))
            let scratch = agent.appending(path: "web-access-runtime")
            let clone = scratch.appending(path: "repository")
            try FileManager.default.createDirectory(at: clone, withIntermediateDirectories: true)
            let host = root.appending(path: "host")
            try FileManager.default.createDirectory(at: host.appending(path: ".config/gh"), withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: host.appending(path: "Library/Application Support/Chrome"), withIntermediateDirectories: true)
            for path in [".config/gh/hosts.yml", "Library/Application Support/Chrome/Cookies", "outside-sentinel"] {
                try Data("synthetic-host-secret".utf8).write(to: host.appending(path: path))
            }
            try Data(#"{"allowBrowserCookies":true}"#.utf8).write(to: agent.appending(path: "web-search.json"))
            try Data("synthetic-pi-secret".utf8).write(to: agent.appending(path: "auth.json"))
            try FileManager.default.createSymbolicLink(
                at: clone.appending(path: "README.md"),
                withDestinationURL: host.appending(path: "outside-sentinel")
            )
            try Data("public-readme".utf8).write(to: clone.appending(path: "README.txt"))

            func run(_ arguments: [String]) throws -> Int32 {
                let command = try PiSandbox.webCommand(
                    resources: .testApplication,
                    agentURL: agent,
                    nodeExecutableURL: URL(fileURLWithPath: arguments[0])
                )
                let process = Process()
                process.executableURL = URL(fileURLWithPath: command[0])
                process.arguments = Array(command.dropFirst()) + arguments
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                try process.run()
                process.waitUntilExit()
                return process.terminationStatus
            }
            #expect(try run(["/bin/cat", clone.appending(path: "README.txt").path]) == 0)
            #expect(try run(["/bin/cat", clone.appending(path: "README.md").path]) != 0)
            #expect(try run(["/bin/cat", agent.appending(path: "web-search.json").path]) == 0)
            for path in [".config/gh/hosts.yml", "Library/Application Support/Chrome/Cookies", "outside-sentinel"] {
                #expect(try run(["/bin/cat", host.appending(path: path).path]) != 0)
            }
            #expect(try run(["/bin/cat", agent.appending(path: "auth.json").path]) != 0)
            #expect(try run(["/usr/bin/touch", agent.appending(path: "web-search.json").path]) != 0)
            #expect(try run(["/usr/bin/touch", scratch.appending(path: "cache").path]) == 0)
            // A helper that could use implicit host sign-ins cannot start, even from an allowed initial runtime.
            #expect(try run(["/bin/sh", "-c", "/bin/cat /dev/null & wait $!"]) != 0)
            // The ordinary chat/file sandbox cannot read the web worker's API keys or private runtime files.
            for file in [agent.appending(path: "web-search.json"), scratch.appending(path: "cache")] {
                #expect(try self.run("cat '\(file.path)'", cwd: root, agent: agent) != 0)
            }
        }

        @Test
        func defaultAccessGroupsKeepDahliaDataLimitedToImagesAndDatabaseFiles() {
            let work = URL(fileURLWithPath: "/example/work")
            let agent = URL(fileURLWithPath: "/example/accounts/local/pi")
            let access = PiSandbox.defaultFileAccess(resources: .testApplication, cwd: work, agentURL: agent)
            #expect(access.resources.contains { $0.path == work.path && $0.access == .readWrite })
            #expect(access.resources.contains { $0.path == agent.appending(path: "skills").path && $0.access == .readOnly })
            let directories = access.data.filter(\.isDirectory)
            #expect(directories.count == 1)
            #expect(directories.first?.path == PiSandbox.realPath(ScreenshotFileStore.defaultDirectory))
            #expect(access.data.filter { !$0.isDirectory }.map { URL(fileURLWithPath: $0.path).lastPathComponent }.sorted() == [
                "dahlia.sqlite", "dahlia.sqlite-shm", "dahlia.sqlite-wal",
            ])
            #expect(access.data.allSatisfy { $0.access == .readOnly })
            #expect(access.system.contains { $0.path == "/System" })
            #expect(access.system.allSatisfy { $0.isDirectory && $0.access == .readOnly })
        }

        @Test(arguments: ["skills", "skills/bin", "skills/missing/bin"])
        func sandboxConstructionRejectsSkillsCommandSearchPaths(_ entry: String) {
            let root = FileManager.default.temporaryDirectory.appending(path: "PiSandboxSkillsPath-\(UUID())")
            let agent = root.appending(path: "agent")
            #expect(throws: PiRuntimeError.launchFailed(L10n.agentSkillsPathConflict)) {
                try PiSandbox.command(
                    resources: .testApplication,
                    cwd: agent,
                    agentURL: agent,
                    piExecutableURL: URL(fileURLWithPath: "/usr/bin/true"),
                    searchPath: entry
                )
            }
        }

        @Test
        func accountSkillsAreReadOnlyWithoutExposingCredentialsOrOtherAccounts() throws {
            let root = FileManager.default.temporaryDirectory.appending(path: "PiSandboxSkills-\(UUID())")
            defer { try? FileManager.default.removeItem(at: root) }
            let support = root.appending(path: "support")
            let locator = PiAgentDirectoryLocator(applicationSupportURL: support)
            let agent = try locator.agentURL()
            let other = support.appending(path: "Dahlia/accounts/\(UUID().uuidString.lowercased())/pi")
            try FileManager.default.createDirectory(at: other.appending(path: "skills"), withIntermediateDirectories: true)
            let work = root.appending(path: "work")
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            let skills = agent.appending(path: "skills")
            try FileManager.default.createDirectory(at: skills.appending(path: "learned"), withIntermediateDirectories: true)
            try Data("instructions".utf8).write(to: skills.appending(path: "learned/SKILL.md"))
            #expect(try run(
                "mkdir '\(skills.path)/learned' && echo instructions > '\(skills.path)/learned/SKILL.md'",
                cwd: work,
                agent: agent,
                support: support
            ) != 0)
            #expect(try run("cat '\(skills.path)/learned/SKILL.md'", cwd: work, agent: agent, support: support) == 0)
            let startup = skills.appending(path: "startup.sh")
            try Data("true".utf8).write(to: startup)
            #expect(try run("echo changed > '\(startup.path)'", cwd: work, agent: agent, support: support, environment: ["BASH_ENV": startup.path]) !=
                0)
            let executable = skills.appending(path: "runtime/pi")
            try FileManager.default.createDirectory(at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("runtime".utf8).write(to: executable)
            #expect(try run("echo changed > '\(executable.path)'", cwd: work, agent: agent, support: support, pi: executable) != 0)
            for name in ["auth.json", "settings.json", "models.json", "mcp.json"] {
                let file = agent.appending(path: name)
                try Data("secret".utf8).write(to: file)
                #expect(try run("cat '\(file.path)'", cwd: work, agent: agent, support: support) != 0)
                #expect(try run("echo changed > '\(file.path)'", cwd: work, agent: agent, support: support) != 0)
            }
            try FileManager.default.createSymbolicLink(
                at: skills.appending(path: "credential-link"),
                withDestinationURL: agent.appending(path: "auth.json")
            )
            #expect(try run("cat '\(skills.path)/credential-link'", cwd: work, agent: agent, support: support) != 0)
            #expect(try run("echo changed > '\(skills.path)/credential-link'", cwd: work, agent: agent, support: support) != 0)
            #expect(try run("ln -s '\(agent.path)/auth.json' '\(skills.path)/new-link'", cwd: work, agent: agent, support: support) != 0)
            #expect(try run(
                "ln -s '\(agent.path)/auth.json' moved-link && mv moved-link '\(skills.path)/moved-link'",
                cwd: work,
                agent: agent,
                support: support
            ) != 0)
            #expect(try run("ln '\(agent.path)/auth.json' '\(skills.path)/hard-link'", cwd: work, agent: agent, support: support) != 0)
            #expect(try run("echo changed > '\(other.path)/skills/SKILL.md'", cwd: work, agent: agent, support: support) != 0)
            #expect(try run("rm -r '\(skills.path)/learned'", cwd: work, agent: agent, support: support) != 0)
        }

        @Test
        func installedPackagesAreReadOnlyAndDoNotExposeAccountCredentials() throws {
            let root = FileManager.default.temporaryDirectory.appending(path: "PiSandboxTests-\(UUID())")
            let agent = root.appending(path: "agent")
            for path in ["npm/node_modules/tools/skills", "git/github.com/team/tools/skills"] {
                try FileManager.default.createDirectory(at: agent.appending(path: path), withIntermediateDirectories: true)
                try Data("skill".utf8).write(to: agent.appending(path: path + "/SKILL.md"))
            }
            defer { try? FileManager.default.removeItem(at: root) }
            try Data("secret".utf8).write(to: agent.appending(path: "auth.json"))
            for path in ["npm/node_modules/tools/skills", "git/github.com/team/tools/skills"] {
                let skill = agent.appending(path: path + "/SKILL.md").path
                #expect(try run("cat '\(skill)'", cwd: root, agent: agent) == 0)
                #expect(try run("echo changed > '\(skill)'", cwd: root, agent: agent) != 0)
            }
            let link = agent.appending(path: "npm/credential-link")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: agent.appending(path: "auth.json"))
            #expect(try run("cat '\(link.path)'", cwd: root, agent: agent) != 0)
            #expect(try run("cat '\(agent.path)/auth.json'", cwd: root, agent: agent) != 0)
        }

        /// Presets come from both the app's `AgentSkills` and the runtime support bundle shared with dahlia-mcp.
        @Test
        func bundledPresetSkillsAreReadableButNotWritable() throws {
            let root = FileManager.default.temporaryDirectory.appending(path: "PiSandboxTests-\(UUID())")
            let agent = root.appending(path: "agent")
            try FileManager.default.createDirectory(at: agent, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            let skills = PiBundle.presetSkillURLs(resources: .testApplication).map { PiSandbox.realPath($0.appending(path: "SKILL.md")) }
            #expect(skills.contains { $0.contains("/AgentSkills/") })
            #expect(skills.contains { $0.contains("/Skills/") && !$0.contains("/AgentSkills/") })
            for skill in skills {
                #expect(try run("cat '\(skill)'", cwd: root, agent: agent) == 0)
                #expect(try run("echo changed >> '\(skill)'", cwd: root, agent: agent) != 0)
            }
        }

        @Test(arguments: [false, true])
        func sharedSkillsStayReadOnlyInsideWritableFolders(additionalGrant: Bool) throws {
            let root = FileManager.default.temporaryDirectory.appending(path: "PiSandboxTests-\(UUID())")
            let work = root.appending(path: "work"), shared = root.appending(path: "shared-skills")
            let agent = root.appending(path: "agent")
            for directory in [work, shared] {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            }
            defer { try? FileManager.default.removeItem(at: root) }
            let skill = shared.appending(path: "SKILL.md")
            try Data("bundled skill".utf8).write(to: skill)
            let cwd = additionalGrant ? work : root
            let access = PiFileAccessSettings(grants: additionalGrant ? [.init(path: shared.path, isDirectory: true, access: .readWrite)] : [])
            #expect(try run("cat '\(skill.path)'", cwd: cwd, agent: agent, fileAccess: access, sharedSkills: shared) == 0)
            for command in ["echo changed >> '\(skill.path)'", "rm '\(skill.path)'", "touch '\(shared.path)/new.md'"] {
                #expect(try run(command, cwd: cwd, agent: agent, fileAccess: access, sharedSkills: shared) != 0)
            }
            #expect(try String(contentsOf: skill, encoding: .utf8) == "bundled skill")
        }

        /// Runs a shell command under the real profile and returns its exit status.
        private func run(
            _ script: String,
            cwd: URL,
            agent: URL,
            support: URL? = nil,
            pi: URL = URL(fileURLWithPath: "/bin/sh"),
            fileAccess: PiFileAccessSettings = .init(),
            sharedSkills: URL? = nil,
            workspaceScope: AgentSettings.WorkspaceScope? = nil,
            profile: PiExecutionProfile = .interactive,
            agentHome: URL? = nil,
            agentHomes: URL? = nil,
            environment: [String: String] = [:],
            home: String = NSHomeDirectory()
        ) throws -> Int32 {
            let sandbox = try support.map {
                try PiSandbox.command(
                    resources: .testApplication,
                    cwd: cwd,
                    agentURL: agent,
                    piExecutableURL: pi,
                    applicationSupportURL: $0,
                    fileAccess: fileAccess,
                    profile: profile,
                    agentHomesURL: agentHomes ?? agentHome?.deletingLastPathComponent() ?? PiAgentDirectoryLocator().agentsURL,
                    agentHomeURL: agentHome,
                    environment: environment,
                    home: home
                )
            } ?? PiSandbox.command(
                resources: .testApplication,
                cwd: cwd,
                agentURL: agent,
                piExecutableURL: pi,
                fileAccess: fileAccess,
                workspaceScope: workspaceScope,
                profile: profile,
                agentHomesURL: agentHomes ?? agentHome?.deletingLastPathComponent() ?? PiAgentDirectoryLocator().agentsURL,
                agentHomeURL: agentHome,
                environment: environment,
                home: home
            )
            let parameters = sandbox.map { parameter in
                if let sharedSkills, parameter.hasPrefix("SHARED_SKILLS=") {
                    return "SHARED_SKILLS=\(PiSandbox.realPath(sharedSkills))"
                }
                return parameter
            }
            let command = parameters + ["/bin/sh", "-c", script]
            let process = Process()
            process.executableURL = URL(fileURLWithPath: command[0])
            process.arguments = Array(command.dropFirst())
            process.currentDirectoryURL = cwd
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus
        }

        @Test func scopedWorkersStayInTheirFolderAndOnlyAnalystsReadTheSkill() throws {
            let root = FileManager.default.temporaryDirectory.appending(path: "ScopedWorker-\(UUID())")
            let agent = root.appending(path: "agent")
            try FileManager.default.createDirectory(at: agent, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            let scope = try #require(AgentSettings.WorkspaceScope(workspaceID: .v7(), workspaceFolder: "work", analyzesAccounts: true))
            try FileManager.default.createDirectory(at: root.appending(path: "workspaces"), withIntermediateDirectories: false)
            let work = try PiWorkingDirectory.workerDirectory(root: root, scope: scope)
            #expect(work.path == CanonicalPath.realPath(work))
            let ordinary = try #require(AgentSettings.WorkspaceScope(workspaceID: scope.workspaceID, workspaceFolder: "work"))
            #expect(try PiWorkingDirectory.workerDirectory(root: root, scope: ordinary) == work)
            #expect(work.lastPathComponent == "work")
            #expect(!FileManager.default.fileExists(atPath: work.appending(path: "Accounts").path))
            #expect(try PiWorkingDirectory.workerDirectory(root: root, scope: scope) == work)
            let folders = PiWorkingDirectory.workspaceFolders(root: root)
            #expect(try #require(folders["work"]) == scope.workspaceID)
            let foreign = try #require(AgentSettings.WorkspaceScope(workspaceID: .v7(), workspaceFolder: "work"))
            #expect(throws: (any Error).self) { try PiWorkingDirectory.workerDirectory(root: root, scope: foreign) }
            try FileManager.default.createDirectory(at: root.appending(path: "Workspaces/unowned"), withIntermediateDirectories: true)
            let unowned = try #require(AgentSettings.WorkspaceScope(workspaceID: .v7(), workspaceFolder: "unowned"))
            #expect(throws: (any Error).self) { try PiWorkingDirectory.workerDirectory(root: root, scope: unowned) }
            let name = "\u{3099}東京"
            let marked = try #require(AgentSettings.WorkspaceScope(workspaceID: .v7(), workspaceFolder: name))
            _ = try PiWorkingDirectory.workerDirectory(root: root, scope: marked)
            #expect(try #require(PiWorkingDirectory.workspaceFolders(root: root)[name]) == marked.workspaceID)
            let otherOwner = try #require(AgentSettings.WorkspaceScope(workspaceID: .v7(), workspaceFolder: name, analyzesAccounts: true))
            #expect(throws: (any Error).self) { try PiWorkingDirectory.workerDirectory(root: root, scope: otherOwner) }
            let shared = try PiWorkingDirectory.workerDirectory(root: root, scope: .all)
            #expect(try PiWorkingDirectory.workerDirectory(root: root, scope: .all) == shared)
            let marker = shared.appending(path: ".dahlia-workspace-id")
            try UUID.v7().uuidString.write(to: marker, atomically: true, encoding: .utf8)
            #expect(throws: (any Error).self) { try PiWorkingDirectory.workerDirectory(root: root, scope: .all) }
            try FileManager.default.removeItem(at: marker)
            #expect(throws: (any Error).self) { try PiWorkingDirectory.workerDirectory(root: root, scope: .all) }
            let dedicated = work.appending(path: "skills/account-analysis")
            try FileManager.default.createDirectory(at: dedicated, withIntermediateDirectories: true)
            try Data("Private skill".utf8).write(to: dedicated.appending(path: "SKILL.md"))
            let read = "cat '\(dedicated.path)/SKILL.md'"
            #expect(try run(read, cwd: shared, agent: agent) != 0)
            #expect(try run(read, cwd: work, agent: agent, workspaceScope: scope) == 0)
            #expect(try run("echo ok > README.md", cwd: work, agent: agent, workspaceScope: ordinary) == 0)
            #expect(try run("mkdir Accounts && echo ok > Accounts/README.md", cwd: work, agent: agent, workspaceScope: scope) == 0)
            try FileManager.default.createSymbolicLink(
                at: work.appending(path: "Accounts/link"),
                withDestinationURL: work.appending(path: "README.md")
            )
            #expect(try run("echo local > Accounts/link", cwd: work, agent: agent, workspaceScope: scope) == 0)
            #expect(try run("echo no > '\(shared.path)/other.md'", cwd: work, agent: agent, workspaceScope: scope) != 0)
            let link = root.appending(path: "Workspaces/other")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: shared)
            let other = try #require(AgentSettings.WorkspaceScope(workspaceID: .v7(), workspaceFolder: "other"))
            #expect(throws: (any Error).self) { try PiWorkingDirectory.workerDirectory(root: root, scope: other) }
        }

        /// An agent writes only its home, never the files that steer it, and cannot read another agent's; ordinary chat
        /// reaches no agent's home.
        @Test
        func anAgentWritesOnlyItsOwnHome() throws {
            let root = FileManager.default.temporaryDirectory.appending(path: "PiSandboxTests-\(UUID())")
            defer { try? FileManager.default.removeItem(at: root) }
            let pi = root.appending(path: "pi"), bot = root.appending(path: "agents/one"), other = root.appending(path: "agents/two")
            let work = root.appending(path: "work")
            for folder in [pi, bot, other, work] {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            }
            for (home, name) in [(bot, "one"), (other, "two")] {
                let agent = AgentRecord(
                    id: UUID.v7().uuidString, name: name, directory: name, avatar: "mascot:E1", color: "#b3dbf4",
                    createdAt: .now, updatedAt: .now
                )
                try AgentHome.ensure(home, agent: agent)
            }
            try Data("material".utf8).write(to: work.appending(path: "material.txt"))
            func quoted(_ url: URL) -> String { "'\(url.path)'" }

            #expect(try run("echo x > \(quoted(bot.appending(path: "notes.md")))", cwd: bot, agent: pi, profile: .bot) == 0)
            #expect(try run("cat \(quoted(bot.appending(path: "SOUL.md")))", cwd: bot, agent: pi, profile: .bot) == 0)
            for name in AgentHome.protectedFiles {
                #expect(try run("echo x > \(quoted(bot.appending(path: name)))", cwd: bot, agent: pi, profile: .bot) != 0)
            }
            #expect(try run("echo x > \(quoted(work.appending(path: "out.txt")))", cwd: bot, agent: pi, profile: .bot) != 0)
            #expect(try run("cat \(quoted(other.appending(path: "SOUL.md")))", cwd: bot, agent: pi, profile: .bot) != 0)

            #expect(try run("cat \(quoted(bot.appending(path: "SOUL.md")))", cwd: work, agent: pi) != 0)
            #expect(try run("echo x > \(quoted(bot.appending(path: "notes.md")))", cwd: work, agent: pi) != 0)
        }

        @Test
        func additionalFilesAndDirectoriesKeepTheirExactAccessAndCanBeRevoked() throws {
            let root = FileManager.default.temporaryDirectory.appending(path: "PiSandboxTests-\(UUID())")
            let work = root.appending(path: "work"), extra = root.appending(path: "extra")
            let agent = root.appending(path: "agent")
            for folder in [work, extra] {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            }
            defer { try? FileManager.default.removeItem(at: root) }
            // Quotes and parentheses stay data, never Seatbelt source.
            let config = extra.appending(path: ".desk \"(config).toml")
            try Data("setting".utf8).write(to: config)
            try Data("private".utf8).write(to: extra.appending(path: "sibling"))
            let quote = { (path: String) in "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'" }
            var access = PiFileAccessSettings(grants: [.init(path: config.path, isDirectory: false)])
            #expect(try run("cat \(quote(config.path))", cwd: work, agent: agent, fileAccess: access) == 0)
            #expect(try run("echo changed > \(quote(config.path))", cwd: work, agent: agent, fileAccess: access) != 0)
            #expect(try run("cat '\(extra.path)/sibling'", cwd: work, agent: agent, fileAccess: access) != 0)
            access.grants[0].access = .readWrite
            #expect(try run("echo changed > \(quote(config.path))", cwd: work, agent: agent, fileAccess: access) == 0)
            #expect(try run("echo no > '\(extra.path)/sibling'", cwd: work, agent: agent, fileAccess: access) != 0)
            access.grants = [.init(path: extra.path, isDirectory: true)]
            #expect(try run("cat '\(extra.path)/sibling'", cwd: work, agent: agent, fileAccess: access) == 0)
            #expect(try run("mkdir '\(extra.path)/child'", cwd: work, agent: agent, fileAccess: access) != 0)
            access.grants[0].access = .readWrite
            #expect(try run("mkdir '\(extra.path)/child' && echo x > '\(extra.path)/child/file'", cwd: work, agent: agent, fileAccess: access) == 0)
            // A symlink in an allowed folder does not extend the grant to its destination.
            let outside = root.appending(path: "outside")
            try Data("private".utf8).write(to: outside)
            try FileManager.default.createSymbolicLink(at: extra.appending(path: "link"), withDestinationURL: outside)
            #expect(try run("cat '\(extra.path)/link'", cwd: work, agent: agent, fileAccess: access) != 0)
            #expect(try run("echo no > '\(extra.path)/link'", cwd: work, agent: agent, fileAccess: access) != 0)
            #expect(try run("cat \(quote(config.path))", cwd: work, agent: agent) != 0)
        }

        @Test
        func shellStartupFilesStayReadOnlyEvenInsideTheWorkingFolder() throws {
            let root = FileManager.default.temporaryDirectory.appending(path: "PiSandboxTests-\(UUID())")
            let home = root.appending(path: "home"), work = root.appending(path: "work"), agent = root.appending(path: "agent")
            for folder in [home, work] {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            }
            defer { try? FileManager.default.removeItem(at: root) }
            let target = work.appending(path: "linked-startup")
            let startup = work.appending(path: ".zshrc")
            for file in [target, startup] {
                try Data("fixture".utf8).write(to: file)
            }
            try FileManager.default.createSymbolicLink(at: home.appending(path: ".profile"), withDestinationURL: target)
            let environment = ["ZDOTDIR": work.path]
            for file in [target, startup] {
                #expect(try run("cat '\(file.path)'", cwd: work, agent: agent, environment: environment, home: home.path) == 0)
                #expect(try run("echo changed > '\(file.path)'", cwd: work, agent: agent, environment: environment, home: home.path) != 0)
                #expect(try run("rm '\(file.path)'", cwd: work, agent: agent, environment: environment, home: home.path) != 0)
            }
            #expect(try run("echo setting > .desk.toml", cwd: work, agent: agent, environment: environment, home: home.path) == 0)
        }

        @Test
        func additionalGrantsCannotOverrideProtectedDataOrRuntimeCode() throws {
            let root = FileManager.default.temporaryDirectory.appending(path: "PiSandboxTests-\(UUID())")
            let work = root.appending(path: "work"), support = root.appending(path: "support")
            let agent = support.appending(path: "agent"), bin = root.appending(path: "bin")
            for folder in [work, agent, bin] {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            }
            defer { try? FileManager.default.removeItem(at: root) }
            let pi = bin.appending(path: "pi")
            try Data("runtime".utf8).write(to: pi)
            try Data("secret".utf8).write(to: agent.appending(path: "auth.json"))
            let access = PiFileAccessSettings(grants: [.init(path: root.path, isDirectory: true, access: .readWrite)])
            #expect(try run("cat '\(agent.path)/auth.json'", cwd: work, agent: agent, support: support, pi: pi, fileAccess: access) != 0)
            #expect(try run("echo no > '\(agent.path)/auth.json'", cwd: work, agent: agent, support: support, pi: pi, fileAccess: access) != 0)
            #expect(try run("echo no > '\(pi.path)'", cwd: work, agent: agent, support: support, pi: pi, fileAccess: access) != 0)
            #expect(try run(
                "echo no > '\(PiSandbox.piTemporaryDirectory.path)/planted'",
                cwd: work,
                agent: agent,
                fileAccess: .init(grants: [.init(path: PiSandbox.piTemporaryDirectory.path, isDirectory: true, access: .readWrite)])
            ) !=
                0)
        }

        @Test
        func aCommandWritesOnlyTheWorkingFolderAndReadsNeitherTheUsersFilesNorPisAgentDirectory() throws {
            let root = FileManager.default.temporaryDirectory.appending(path: "PiSandboxTests-\(UUID())")
            let work = root.appending(path: "work"), agent = root.appending(path: "agent")
            for directory in [work, agent] {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            }
            defer { try? FileManager.default.removeItem(at: root) }
            try Data("secret".utf8).write(to: agent.appending(path: "auth.json"))

            #expect(try run("echo x > in.txt && cat in.txt && ls /usr/bin", cwd: work, agent: agent) == 0)
            // Only named system folders are readable: not data other apps and services keep outside the home folder.
            #expect(try run("ls /private/var/tmp || ls /Library/Caches || ls /Library/Preferences", cwd: work, agent: agent) != 0)
            // Pi loads code from its own temporary folder, so a command only reads it.
            #expect(try run("ls '\(PiSandbox.piTemporaryDirectory.path)'", cwd: work, agent: agent) == 0)
            #expect(try run("echo x > '\(PiSandbox.piTemporaryDirectory.path)/planted'", cwd: work, agent: agent) != 0)
            // Not even when the user works in a folder that contains it.
            let temporary = FileManager.default.temporaryDirectory
            #expect(try run("echo x > '\(PiSandbox.piTemporaryDirectory.path)/planted'", cwd: temporary, agent: agent) != 0)
            #expect(try run("echo x > ../outside.txt", cwd: work, agent: agent) != 0)
            #expect(!FileManager.default.fileExists(atPath: root.appending(path: "outside.txt").path))
            #expect(try run("ls ~", cwd: work, agent: agent) != 0)
            // Scratch files go to chat's own temporary folder; the user's is neither listed nor written.
            let scratch = PiSandbox.temporaryDirectory.appending(path: "PiSandboxTests-\(UUID())").path
            #expect(try run("echo x > '\(scratch)' && rm '\(scratch)'", cwd: work, agent: agent) == 0)
            #expect(try run("ls '\(FileManager.default.temporaryDirectory.path)'", cwd: work, agent: agent) != 0)
            // A link out of the working folder does not carry a write with it.
            #expect(try run("ln -s ../outside.txt link && echo x > link", cwd: work, agent: agent) != 0)
            #expect(!FileManager.default.fileExists(atPath: root.appending(path: "outside.txt").path))
            // Pi's sign-ins are out of reach even when the agent directory is outside the home folder, as it is here.
            #expect(try run("cat '\(agent.path)/auth.json'", cwd: work, agent: agent) != 0)
            #expect(try run("echo x > '\(agent.path)/mcp.json'", cwd: work, agent: agent) != 0)

            // No Unix socket of another app is reachable.
            let other = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString.prefix(8)).sock")
            defer { try? FileManager.default.removeItem(at: other) }
            let listener = socket(AF_UNIX, SOCK_STREAM, 0)
            defer { close(listener) }
            var address = try DahliaTokenBrokerProtocol.unixAddress(path: other.path)
            let bound = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    bind(listener, $0, DahliaTokenBrokerProtocol.unixAddressLength(path: other.path))
                }
            }
            #expect(bound == 0 && listen(listener, 1) == 0)
            #expect(try run("/usr/bin/nc -U '\(other.path)' < /dev/null", cwd: work, agent: agent) != 0)
        }

        @Test
        func dahliasOwnDataIsOutOfReachEvenInsideTheWorkingFolder() throws {
            let work = FileManager.default.temporaryDirectory.appending(path: "PiSandboxTests-\(UUID())")
            let support = work.appending(path: "Application Support/Dahlia")
            try FileManager.default.createDirectory(at: support.appending(path: "accounts"), withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: work) }
            let agent = work.appending(path: "none")

            #expect(try run("echo x > in.txt", cwd: work, agent: agent, support: support) == 0)
            #expect(try run("echo x > '\(support.path)/planted'", cwd: work, agent: agent, support: support) != 0)
            // Every account's sign-ins are in there.
            #expect(try run("ls '\(support.path)/accounts'", cwd: work, agent: agent, support: support) != 0)
        }

        @Test
        func piInstalledInsideTheWorkingFolderIsNotWritable() throws {
            let work = FileManager.default.temporaryDirectory.appending(path: "PiSandboxTests-\(UUID())")
            let bin = work.appending(path: "tools/bin")
            try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: work) }
            let pi = bin.appending(path: "pi")
            try Data("#!/bin/sh\n".utf8).write(to: pi)
            let agent = work.appending(path: "none")

            #expect(try run("echo x > in.txt", cwd: work, agent: agent, pi: pi) == 0)
            #expect(try run("echo x >> tools/bin/pi || echo x > tools/bin/node", cwd: work, agent: agent, pi: pi) != 0)
            #expect(try Data(contentsOf: pi) == Data("#!/bin/sh\n".utf8))

            let home = "/Users/u"
            func root(_ path: String) -> String { PiSandbox.installRoot(of: URL(fileURLWithPath: path), home: home) }
            #expect(root("/Users/u/.nvm/versions/node/v24/lib/node_modules/@earendil-works/pi/dist/cli.js") == "/Users/u/.nvm/versions/node/v24")
            // Installed in the home folder itself: the whole `node_modules`, where its dependencies sit beside it.
            #expect(root("/Users/u/node_modules/pi/dist/cli.js") == "/Users/u/node_modules")
            #expect(root("/Users/u/lib/node_modules/pi/dist/cli.js") == "/Users/u/lib/node_modules")

        }

        @Test
        func theWorkingFolderHoldsNothingThatRunsOutsideTheSandbox() throws {
            func allowed(_ path: String) -> Bool { PiWorkingDirectory.isAllowed(path, home: "/Users/u") }
            #expect(allowed("/Users/u/Dahlia") && allowed("/Users/u/Documents/AI") && allowed("/Volumes/Work/Dahlia"))
            // The home folder and its ancestors hold shell profiles and installed tools; Library holds app settings.
            #expect(!allowed("/Users/u") && !allowed("/Users/u/") && !allowed("/Users") && !allowed("/"))
            #expect(!allowed("/Users/u/Library") && !allowed("/Users/u/Library/Application Support/Dahlia"))
            #expect(!allowed("/Users/u/.dahlia") && !allowed("/Users/u/.dahlia/agent") && allowed("/Users/u/.dahlia-notes"))
            #expect(!allowed("/Users/u/Dahlia/../../u") && !allowed("Dahlia"))

            // A folder that holds commands Dahlia starts outside the sandbox: chat could replace `pi` or shadow `node`.
            let tools = URL(fileURLWithPath: "/usr/local")
            #expect(PiWorkingDirectory.holdsCommands(tools, searchPath: "/opt/x/bin:/usr/local/bin"))
            #expect(PiWorkingDirectory.holdsCommands(tools.appending(path: "bin"), searchPath: "/usr/local/bin"))
            #expect(!PiWorkingDirectory.holdsCommands(tools.appending(path: "share"), searchPath: "/opt/x/bin:/usr/local/bin"))

            // The folder is judged again as the path Seatbelt will see, so a link to a refused folder is refused too.
            let defaults = try #require(UserDefaults(suiteName: "PiSandboxTests.\(UUID())"))
            let link = FileManager.default.temporaryDirectory.appending(path: "PiSandboxTests-\(UUID())")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: URL(fileURLWithPath: NSHomeDirectory()))
            defer { try? FileManager.default.removeItem(at: link) }
            defaults.set(link.path, forKey: PiWorkingDirectory.defaultsKey())
            #expect(throws: PiRuntimeError.launchFailed(L10n.agentWorkingDirectoryNotAllowed)) {
                try PiWorkingDirectory().url(defaults: PreferencesAccess(defaults: defaults))
            }
        }

        @Test
        func developmentProfilesProtectHomesEvenUnderAncestorWorkAndExtraGrants() throws {
            let root = FileManager.default.temporaryDirectory.appending(path: "ProfileSandbox-\(UUID())")
            defer { try? FileManager.default.removeItem(at: root) }
            let user = root.appending(path: "user"), pi = root.appending(path: "pi"), scratch = root.appending(path: "scratch")
            let development = user.appending(path: "Dahlia-Development")
            let first = development.appending(path: "worktrees/first"), second = development.appending(path: "worktrees/second")
            let home = first.appending(path: "agents/one"), other = second.appending(path: "agents/one")
            let regular = development.appending(path: "agents/one")
            for folder in [home, other, regular, pi, scratch] {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                for name in ["MEMORY.md", "SOUL.md", "AGENTS.md"] {
                    try Data("PRIVATE".utf8).write(to: folder.appending(path: name))
                }
            }
            let ordinary = first.appending(path: "draft.txt")
            try Data("draft".utf8).write(to: ordinary)
            let alias = development.appending(path: "alias")
            try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: other.appending(path: "MEMORY.md"))
            for path in [home.appending(path: "MEMORY.md"), other.appending(path: "AGENTS.md"), alias, ordinary] {
                #expect(try run("cat '\(path.path)'", cwd: development, agent: pi, home: user.path) != 0)
                #expect(try run("echo changed > '\(path.path)'", cwd: development, agent: pi, home: user.path) != 0)
            }
            #expect(try run("mv '\(first.path)' '\(development.path)/escaped'", cwd: development, agent: pi, home: user.path) != 0)
            let grant = PiFileAccessSettings(grants: [.init(path: development.path, isDirectory: true, access: .readWrite)])
            #expect(try run("cat '\(other.path)/MEMORY.md'", cwd: scratch, agent: pi, fileAccess: grant, home: user.path) != 0)
            #expect(try run("echo changed > draft.txt", cwd: first, agent: pi, agentHomes: home.deletingLastPathComponent(), home: user.path) == 0)
            #expect(try run(
                "cat '\(home.path)/MEMORY.md'",
                cwd: first,
                agent: pi,
                agentHomes: home.deletingLastPathComponent(),
                home: user.path
            ) != 0)
            #expect(try run(
                "cat '\(other.path)/MEMORY.md'",
                cwd: first,
                agent: pi,
                fileAccess: grant,
                agentHomes: home.deletingLastPathComponent(),
                home: user.path
            ) != 0)
            #expect(try run(
                "mv '\(first.path)' '\(development.path)/escaped'",
                cwd: first,
                agent: pi,
                fileAccess: grant,
                agentHomes: home.deletingLastPathComponent(),
                home: user.path
            ) != 0)
            #expect(try run(
                "cat '\(regular.path)/MEMORY.md'",
                cwd: first,
                agent: pi,
                fileAccess: grant,
                agentHomes: home.deletingLastPathComponent(),
                home: user.path
            ) != 0)
            #expect(try run("cat MEMORY.md", cwd: home, agent: pi, profile: .bot, agentHome: home, home: user.path) == 0)
            #expect(try run("cat SOUL.md", cwd: home, agent: pi, agentHome: home, home: user.path) == 0)
            #expect(try run("cat MEMORY.md", cwd: home, agent: pi, agentHome: home, home: user.path) != 0)
            #expect(try run("echo changed > AGENTS.md", cwd: home, agent: pi, profile: .bot, agentHome: home, home: user.path) != 0)
        }

        @Test
        func agentWorkersWriteTheirHomeButNotPrivateMemoryOrOtherHomes() throws {
            let root = FileManager.default.temporaryDirectory.appending(path: "AgentWorker-\(UUID())")
            defer { try? FileManager.default.removeItem(at: root) }
            let home = root.appending(path: "one"), other = root.appending(path: "two"), pi = root.appending(path: "pi")
            for folder in [home, other, pi, home.appending(path: "memory")] {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            }
            for name in ["SOUL.md", "MEMORY.md", "AGENTS.md", "agent.json", "memory/topic.md"] {
                try Data("PRIVATE".utf8).write(to: home.appending(path: name))
            }
            #expect(try run("mkdir -p work/Accounts && echo report > work/Accounts/README.md", cwd: home, agent: pi, agentHome: home) == 0)
            #expect(try run("cat SOUL.md", cwd: home, agent: pi, agentHome: home) == 0)
            #expect(try run("echo '{\"views\":[]}' > agent.json", cwd: home, agent: pi, agentHome: home) == 0)
            for path in ["MEMORY.md", "memory/topic.md", "../two/private"] {
                #expect(try run("cat '\(path)'", cwd: home, agent: pi, agentHome: home) != 0)
                #expect(try run("echo changed > '\(path)'", cwd: home, agent: pi, agentHome: home) != 0)
            }
            for path in AgentHome.protectedFiles {
                #expect(try run("echo changed > '\(path)'", cwd: home, agent: pi, agentHome: home) != 0)
            }
            let scope = try #require(AgentSettings.WorkspaceScope(workspaceID: .v7(), workspaceFolder: "scope", analyzesAccounts: true))
            let skill = try PiBundle.analysisSkill(resources: .testApplication)
            let arguments = try PiBundle.workspaceArguments(scope, skills: [skill], profile: .interactive).joined(separator: "\n")
            #expect(try PiBundle.skillInstructions([skill])?.contains("work/Accounts/README.md") == true)
            #expect(arguments.contains("agent home"))
        }

        @Test
        func anOlderThreadMovesToTheWorkingFolder() throws {
            let file = FileManager.default.temporaryDirectory.appending(path: "PiSandboxTests-\(UUID()).jsonl")
            defer { try? FileManager.default.removeItem(at: file) }
            let rest = #"{"type":"message","id":"a"}"# + "\n"
            try Data((#"{"type":"session","id":"s","cwd":"/old"}"# + "\n" + rest).utf8).write(to: file)
            try PiChatSessionFiles.setWorkingDirectory(URL(fileURLWithPath: "/new"), in: file)
            let lines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n", maxSplits: 1)
            let header = try JSONDecoder().decode(JSONValue.self, from: Data(lines[0].utf8)).objectValue
            #expect(header?["cwd"]?.stringValue == "/new" && header?["id"]?.stringValue == "s")
            #expect(lines[1] == rest)
        }

        @Test
        func anArchivedThreadUpdatesItsStubBeforePiValidatesTheWorkingDirectory() throws {
            let file = FileManager.default.temporaryDirectory.appending(path: "PiSandboxTests-\(UUID()).jsonl")
            let archive = URL(fileURLWithPath: file.path + ".zst")
            defer { for url in [file, archive] {
                try? FileManager.default.removeItem(at: url)
            } }
            let stub = Data((#"{"type":"session","id":"s","cwd":"/old"}"# + "\n").utf8)
            try stub.write(to: file)
            try Data().write(to: archive)
            try PiChatSessionFiles.setWorkingDirectory(URL(fileURLWithPath: "/new"), in: file)
            let header = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: file))
            #expect(header.objectValue?["cwd"]?.stringValue == "/new")
            #expect(FileManager.default.fileExists(atPath: archive.path))
        }

    }
#endif
