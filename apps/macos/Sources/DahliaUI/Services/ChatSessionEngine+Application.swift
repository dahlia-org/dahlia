import DahliaAI
import DahliaCalendar
import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import Foundation

package extension ChatSessionEngine {
    init(
        runtime: PiRuntimeService,
        databricksOAuth: DatabricksOAuthService = .browser(),
        historyStore: ChatThreadStore? = nil,
        workingDirectory: PiWorkingDirectory = PiWorkingDirectory(),
        agentLocator: PiAgentDirectoryLocator = PiAgentDirectoryLocator(),
        mcpExecutableURL: URL? = nil,
        reviewModel: (@Sendable () -> String)? = nil,
        reviewTriageEnabled: (@Sendable () -> Bool)? = nil,
        customInstructions: (@Sendable () -> String)? = nil,
        // nil reads the profile beside `agentLocator`'s agents, so a test's locator never reads the user's.
        userProfile: (@Sendable () async -> String)? = nil,
        mcpSettings: (@Sendable () -> AgentMCPSettings)? = nil,
        waitForIntakeTimeout: @escaping @Sendable () async throws -> Void = { try await Task.sleep(for: .seconds(600)) },
        calendarSnapshot: @escaping @Sendable () async -> AgentCalendarSnapshot = { AgentCalendarSnapshot() },
        calendarWriter: any AgentCalendarWriting = EventKitMacCalendarEventStore(),
        fileAccessSettings: (@Sendable () -> PiFileAccessSettings)? = nil,
        omnigentConnection: (@Sendable () -> UUID?)? = nil,
        prepareTranscriptInputs: @escaping @Sendable ([AgentInput]) async -> [AgentInput] = { await LiveCanvasTranscript.attachingScreenshots($0) },
        initializeAgentHome: @escaping @Sendable (URL, AgentRecord, String) async throws -> Void = { home, agent, soul in
            try AgentHome.create(home, agent: agent, instructions: ChatSessionEngine.botSystemPrompt(name: agent.name), soul: soul)
        }
    ) {
        self.init(
            adapters: ChatSessionAdapters(
                learning: runtime, orchestration: runtime,
                continuesAfterRestart: { runtime.preferences.withDefaults { AppPreferences.continuesChatsAfterRestart($0) } },
                resolveMCPExecutable: { try DahliaMCPBundle.executableURL() },
                validateLearningContent: runtime.learning.validate, presetSkillNames: Set(PiBundle.presetSkillNames),
                screenshotsDirectory: ScreenshotStorageLocation.directory,
                reportError: { error, source in FeatureErrorReporter.capture(error, context: ["source": source]) },
                executeOmnigent: { try await OmnigentService.tool($0, arguments: $1, connectionID: $2, oauth: databricksOAuth) }
            ),
            runtime: runtime, historyStore: historyStore,
            workingDirectory: workingDirectory, agentLocator: agentLocator, mcpExecutableURL: mcpExecutableURL,
            reviewModel: reviewModel, reviewTriageEnabled: reviewTriageEnabled, customInstructions: customInstructions,
            userProfile: userProfile, mcpSettings: mcpSettings, waitForIntakeTimeout: waitForIntakeTimeout,
            calendarSnapshot: calendarSnapshot, calendarWriter: calendarWriter, fileAccessSettings: fileAccessSettings,
            omnigentConnection: omnigentConnection ?? {
                runtime.preferences.withDefaults {
                    OmnigentService.connectionID(defaults: $0, connections: runtime.directory.databricksConnections().map(\.id))
                }
            },
            prepareTranscriptInputs: prepareTranscriptInputs, initializeAgentHome: initializeAgentHome
        )
    }
}
