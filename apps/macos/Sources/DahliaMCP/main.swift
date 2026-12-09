import DahliaDomain
import DahliaFoundation
import DahliaMCPServerLib
import Foundation

private func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}

let options: MCPCommandLineOptions
do {
    options = try MCPCommandLineOptions(arguments: Array(CommandLine.arguments.dropFirst()))
} catch {
    fail(error.localizedDescription)
}

let configuredAccountScope = options.accountScope
let configuredWorkspaceID = options.workspaceID
let configuredAllowsWrites = options.allowsWrites
let configuredIsAppInternal = options.isAppInternal
let configuredTelemetryOrigin = options.telemetryOrigin
let usageTelemetryClient: MCPUsageTelemetryClient? = if configuredTelemetryOrigin != nil {
    MCPUsageTelemetryClient()
} else {
    nil
}

runMCPStandardIOWorker {
    L10n.setLanguage(PreferencesStore.appLanguage())
    do {
        let server: DahliaMCPServer
        if let workspaceID = configuredWorkspaceID {
            let store = try MeetingAccessStore(workspaceID: workspaceID, allowsWrites: configuredAllowsWrites)
            server = DahliaMCPServer(
                store: store,
                isAppInternal: configuredIsAppInternal,
                telemetryOrigin: configuredTelemetryOrigin,
                usageTelemetryReporter: { event in usageTelemetryClient?.record(event) }
            )
        } else {
            server = try DahliaMCPServer(
                accountScope: configuredAccountScope, allowsWrites: configuredAllowsWrites, isAppInternal: configuredIsAppInternal
            )
        }
        server.canvasPageURL = MCPApplicationResources.locator.url(forResource: "canvas-surface", withExtension: "html")
        server.slidesPageURL = MCPApplicationResources.locator.url(forResource: "slides-surface", withExtension: "html")
        while let line = readLine() {
            if let response = server.handleLine(line) { server.emit(response) }
        }
    } catch {
        fail("Unable to open the Dahlia database: \(error.localizedDescription)")
    }
} completion: {
    exit(EXIT_SUCCESS)
}

// Not dispatchMain(): get_meeting_canvas_image renders in WebKit on the main thread, which needs a run loop.
RunLoop.main.run()
