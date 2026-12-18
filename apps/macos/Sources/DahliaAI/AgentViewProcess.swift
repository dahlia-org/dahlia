import DahliaFoundation
import Foundation

package actor AgentViewProcesses {
    private var active: [ObjectIdentifier: AgentViewProcess] = [:]
    private var closing = false

    package func start(_ process: AgentViewProcess, project: URL, definition: AgentViewDefinition) async throws -> URL {
        guard !closing else { throw CancellationError() }
        active[ObjectIdentifier(process)] = process
        do {
            return try await process.start(project: project, definition: definition)
        } catch {
            await stop(process)
            throw error
        }
    }

    package func stop(_ process: AgentViewProcess) async {
        await process.stop()
        active[ObjectIdentifier(process)] = nil
    }

    package func shutdown() async {
        closing = true
        for process in active.values {
            await stop(process)
        }
    }
}

package actor AgentViewProcess {
    private let directory = URL(fileURLWithPath: "/private/tmp/dahlia-view-" + UUID().uuidString, isDirectory: true)
    private let process = Process()
    private var relay: AgentViewProxy?
    private var output = Data()
    private var closed = false
    private let pipe = Pipe()

    package init() {}

    package func status() -> (running: Bool, log: String) {
        (process.isRunning, String(decoding: output, as: UTF8.self))
    }

    private func append(_ data: Data) {
        output.append(data)
        if output.count > 32768 { output.removeFirst(output.count - 32768) }
    }

    fileprivate func start(project: URL, definition: AgentViewDefinition) async throws -> URL {
        try Task.checkCancellation()
        guard !closed, relay == nil, definition.kind == .app, definition.valid, let command = definition.command,
              let node = CommandLineToolLocator.executableURL(named: "node"),
              let project = try? PiWorkingDirectory.existingDirectory(project) else { throw AgentViews.invalid }
        let work = directory.appending(path: "project")
        let socket = directory.appending(path: "socket").path
        let preload = directory.appending(path: "listen.cjs")
        let fm = FileManager.default
        guard mkdir(directory.path, 0o700) == 0 else { throw AgentViews.invalid }
        do {
            try fm.copyItem(at: project, to: work)
            try Self.adapter.write(to: preload, atomically: true, encoding: .utf8)
            let proxy = try AgentViewProxy(socket: socket)
            relay = proxy
            let port = try await proxy.start()
            try Task.checkCancellation()
            guard !closed, let url = URL(string: "http://127.0.0.1:\(port)" + (definition.preview ?? "/")),
                  url.host == "127.0.0.1", url.port == Int(port) else { throw AgentViews.invalid }
            let npm = CommandLineToolLocator.executableURL(named: "npm")?.resolvingSymlinksInPath()
            let npmRoot = npm?.lastPathComponent == "npm-cli.js" ? npm?.deletingLastPathComponent().deletingLastPathComponent() : nil
            process.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
            process.arguments = [
                "-D", "NODE=" + CanonicalPath.realPath(node), "-D", "NPM=" + (npmRoot?.path ?? work.path),
                "-D", "ROOT=" + directory.path, "-D", "WORK=" + work.path, "-D", "SOCKET=" + socket,
                "-p", Self.profile, "/bin/sh", "-c", command,
            ]
            process.environment = [
                "PATH": node.deletingLastPathComponent().path + ":/usr/bin:/bin", "HOME": work.path, "TMPDIR": work.path,
                "PORT": String(port), "HOST": "127.0.0.1", "DAHLIA_SOCKET": socket, "NODE_OPTIONS": "--require=" + preload.path,
                "OPENSSL_CONF": "/dev/null", "npm_config_offline": "true", "npm_config_audit": "false", "npm_config_update_notifier": "false",
            ]
            process.currentDirectoryURL = work
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = pipe
            process.standardError = pipe
            pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
                let chunk = handle.availableData
                if chunk.isEmpty { handle.readabilityHandler = nil } else { Task { await self?.append(chunk) } }
            }
            process.terminationHandler = { [weak self] _ in Task { await self?.stop() } }
            try process.run()
            for _ in 0 ..< 300 {
                guard !closed, process.isRunning else { throw CocoaError(.executableLoad) }
                var info = stat()
                if lstat(socket, &info) == 0, info.st_mode & S_IFMT == S_IFSOCK { return url }
                try await Task.sleep(for: .milliseconds(100))
            }
            throw AgentViews.invalid
        } catch {
            await stop()
            throw error
        }
    }

    fileprivate func stop() async {
        guard !closed else { return }
        closed = true
        if process.processIdentifier > 0 {
            let pid = process.processIdentifier
            if pid != getpgrp() { killpg(pid, SIGKILL) }
            if process.isRunning {
                kill(pid, SIGKILL)
                process.waitUntilExit()
            }
        }
        pipe.fileHandleForReading.readabilityHandler = nil
        try? FileManager.default.removeItem(at: directory)
        await relay?.stop()
    }

    /// Compatibility adapter for Node HTTP servers. Seatbelt enforces the socket restriction even if code ignores it.
    private static let adapter = """
    const net = require('node:net');
    // Parent exit also closes servers when the app quits without dismantling its windows.
    const parent = process.ppid;
    setInterval(() => { if (process.ppid !== parent) process.exit(1); }, 1000).unref();
    const listen = net.Server.prototype.listen;
    net.Server.prototype.listen = function (...args) {
      const cb = args.at(-1);
      return listen.call(this, process.env.DAHLIA_SOCKET, ...(typeof cb === 'function' ? [cb] : []));
    };
    """

    private static let profile = """
    (version 1)
    (deny default)
    (allow process-exec process-fork sysctl-read file-read-metadata)
    (allow signal process-info* (target same-sandbox))
    (allow file-read* (literal "/") (subpath "/System") (subpath "/usr/lib") (subpath "/usr/share") (subpath "/usr/bin") (subpath "/bin")
      (literal "/dev/null") (literal "/dev/random") (literal "/dev/urandom") (subpath "/private/var/db/timezone") (literal "/private/etc/localtime")
      (regex #"^/(opt/homebrew|usr/local)/Cellar/[^/]+/[^/]+/lib/[^/]+[.]dylib$")
      (literal (param "NODE")) (subpath (param "NPM")) (subpath (param "ROOT")))
    (allow file-read* file-write* (subpath (param "WORK")))
    (allow file-write-data (literal "/dev/null"))
    (allow file-write* (literal (param "SOCKET")))
    (deny file-write-create (vnode-type SYMLINK))
    (allow system-socket)
    (allow network-bind network-inbound (literal (param "SOCKET")))
    """
}
