import AppKit
import DahliaAI
import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import DahliaRecordingWorkflow
import Foundation

@MainActor
package struct SettingsCatalog {
    package init(
        settings: AppSettings,
        workspaceSettings: WorkspaceAISettingsModel,
        packages: PiPackageService,
        providerAccounts: ProviderAccountDatabase = ProviderAccountDatabase(),
        calendarSelection: @escaping @MainActor @Sendable () -> JSONValue = { .null }
    ) {
        self.settings = settings
        self.workspaceSettings = workspaceSettings
        self.packages = packages
        self.providerAccounts = providerAccounts
        self.calendarSelection = calendarSelection
    }

    package let settings: AppSettings
    package let workspaceSettings: WorkspaceAISettingsModel
    package let packages: PiPackageService
    package var providerAccounts = ProviderAccountDatabase()

    private let calendarSelection: @MainActor @Sendable () -> JSONValue

    package static let now = "Now."
    package static let nextSummary = "From the next summary or image analysis."
    package static let nextAgentTurn = "From the agent's next turn."

    package var entries: [SettingsCatalogDomain] {
        appearance + calendar + meetingLinks + summary + agent + readOnly + additionalReadOnly +
            remainingReadOnly + [Self.calendarSelectionEntry(read: calendarSelection)]
    }

    /// `dahlia-guide`'s `references/settings.md`, so an AI without the settings tools (an external one on Local MCP)
    /// gives the same answers. `SettingsCatalogTests` keeps the committed file equal to this.
    package func referenceMarkdown() -> String {
        func values(_ entry: SettingsCatalogDomain) -> String {
            switch entry.kind {
            case .toggle: "true, false"
            case let .choice(options): options.map { $0.isEmpty ? "\"\" (default)" : $0 }.joined(separator: ", ")
            case let .number(options): options.map(String.init).joined(separator: ", ")
            case let .linkTarget(allowsInherit): (allowsInherit ? "inherit, " : "") + "system, application:<bundle ID>"
            case let .model(images): images ? "a model that reads images" : "a model this Mac can use"
            case .effort: "an effort of the selected model"
            case let .fallback(model, images): "\"\" (none), or a model\(images ? " that reads images" : "") other than `\(model)`"
            case .summary: "see Settings"
            }
        }
        let rows = entries.map { entry in
            let change = entry.isChangeable ? "yes" : "no: \(entry.rule?.explanation ?? "")"
            let defaultValue = entry.defaultValue.map { $0.isEmpty ? "(default)" : $0 } ?? "—"
            return "| `\(entry.id)` | \(entry.name) | \(entry.location) | \(values(entry)) | \(defaultValue) | \(change) | \(entry.applies) |"
        }
        return """
        # Dahlia settings

        Generated from the app's settings catalog (`SettingsCatalog.swift`); do not edit by hand. Settings opens with
        Cmd+,. In chat, `settings_search` gives current values and each setting's label in the user's language, and
        `settings_set` changes only the settings marked yes, after the chat's approval. For the others, tell the user why
        and where to change them (`settings_open` opens the page).

        To undo, submit all applied results together, including unchanged model companions. Set each before value
        and pass its after value as `expected`, so later user edits are preserved.
        An unchanged value with matching `expected` is a precondition, not a new selection. Model companions are
        revalidated when the primary changes.

        MCP configuration/availability and provider sign-in status are outside this catalog. Use the tools
        exposed to Pi to identify current capabilities; their presence does not prove sign-in success.

        | ID | Setting | Where | Values | Default | AI may change | Applies |
        | --- | --- | --- | --- | --- | --- | --- |
        \(rows.joined(separator: "\n"))

        """
    }

    // MARK: Changeable

    var appearance: [SettingsCatalogDomain] {
        [
            Self.main(
                "appearance.theme", .app, "Appearance", "Light, dark, or the system's appearance.",
                "Settings → Appearance → General", .appearance, .choice(AppAppearance.allCases.map(\.rawValue)), "system",
                title: { L10n.appearance },
                read: { .string(settings.appAppearance.rawValue) },
                write: { settings.appAppearance = try AppAppearance(rawValue: Self.string($0))! }
            ),
            Self.main(
                "appearance.colorTheme", .app, "Theme (Rose = chat)",
                "Accent and window tint: " + AppColorTheme.allCases.map(\.displayName).joined(separator: ", "),
                "Settings → Appearance → General", .appearance, .choice(AppColorTheme.allCases.map(\.rawValue)), AppColorTheme.dahlia.rawValue,
                title: { L10n.colorTheme },
                read: { .string(settings.appColorTheme.rawValue) },
                write: { settings.appColorTheme = try AppColorTheme(rawValue: Self.string($0))! }
            ),
            Self.main(
                "appearance.language", .app, "App language", "The language of Dahlia's own screens; system follows macOS.",
                "Settings → Appearance → General", .appearance, .choice(AppLanguage.allCases.map(\.rawValue)), "system",
                title: { L10n.appLanguage },
                read: { .string(settings.appLanguage.rawValue) },
                write: { settings.appLanguage = try AppLanguage(rawValue: Self.string($0))! }
            ),
            defaults(
                "appearance.textSize", "Text size", "The base text size in points.", .number(DahliaTypography.baseSizeOptions),
                key: DahliaTypography.baseSizeUserDefaultsKey, default: .number(DahliaTypography.defaultBaseSize), title: { L10n.textSize }
            ),
            defaults(
                "appearance.chatWidth", "Chat width", "How wide chats grow on large windows.",
                .choice(ContentWidth.allCases.map(\.rawValue)), key: ContentWidth.chatUserDefaultsKey,
                default: .string(ContentWidth.chatDefault.rawValue), title: { L10n.chatContentWidth }
            ),
            defaults(
                "appearance.mainWidth", "Meeting and page width", "How wide meetings and other pages grow on large windows.",
                .choice(ContentWidth.allCases.map(\.rawValue)), key: ContentWidth.mainUserDefaultsKey,
                default: .string(ContentWidth.mainDefault.rawValue), title: { L10n.mainContentWidth }
            ),
            toggle(
                "appearance.menuBar.todayEvents", "Show today's events in the menu bar", true, get: { $0.menuBarCalendarEnabled },
                set: { $0.menuBarCalendarEnabled = $1 },
                location: "Settings → Appearance → Menu Bar", page: .appearance, appearanceTab: .menuBar, title: { L10n.menuBarCalendarDisplay }
            ),
            toggle(
                "appearance.menuBar.eventTitle", "Show the next event's title in the menu bar", true, get: { $0.menuBarCalendarShowsEventTitle },
                set: { $0.menuBarCalendarShowsEventTitle = $1 },
                location: "Settings → Appearance → Menu Bar", page: .appearance, appearanceTab: .menuBar, title: { L10n.menuBarCalendarEventTitle }
            ),
            toggle(
                "appearance.menuBar.countdown", "Show the time until the next event in the menu bar", true, get: { $0.menuBarCalendarShowsCountdown },
                set: { $0.menuBarCalendarShowsCountdown = $1 },
                location: "Settings → Appearance → Menu Bar", page: .appearance, appearanceTab: .menuBar, title: { L10n.menuBarCalendarCountdown }
            ),
        ]
    }

    var calendar: [SettingsCatalogDomain] {
        [
            filter(
                "allDay",
                "Include all-day events",
                false,
                get: { $0.includesAllDayCalendarEvents },
                set: { $0.includesAllDayCalendarEvents = $1 }
            ) {
                L10n.calendarFilterAllDayEvents
            },
            filter(
                "withoutOtherAttendees",
                "Include events without other attendees",
                true,
                get: { $0.includesCalendarEventsWithoutOtherAttendees },
                set: { $0.includesCalendarEventsWithoutOtherAttendees = $1 }
            ) {
                L10n.calendarFilterUserOnlyEvents
            },
            filter(
                "withoutMeetingURL",
                "Include events without a meeting URL",
                true,
                get: { $0.includesCalendarEventsWithoutConferenceURI },
                set: { $0.includesCalendarEventsWithoutConferenceURI = $1 }
            ) {
                L10n.calendarFilterEventsWithoutMeetingURL
            },
            filter(
                "unconfirmed",
                "Include unconfirmed events",
                false,
                get: { $0.includesUnconfirmedCalendarEvents },
                set: { $0.includesUnconfirmedCalendarEvents = $1 }
            ) { L10n.calendarFilterUnconfirmedEvents },
            filter(
                "declined",
                "Include declined events",
                false,
                get: { $0.includesDeclinedCalendarEvents },
                set: { $0.includesDeclinedCalendarEvents = $1 }
            ) { L10n.calendarFilterDeclinedEvents },
            filter(
                "outOfOffice",
                "Include out-of-office events",
                false,
                get: { $0.includesOutOfOfficeCalendarEvents },
                set: { $0.includesOutOfOfficeCalendarEvents = $1 }
            ) { L10n.calendarFilterOutOfOfficeEvents },
        ]
    }

    private var meetingLinks: [SettingsCatalogDomain] {
        [
            Self.main(
                "meetingLinks.default", .app, "Open meeting links with",
                "system, or application:<bundle ID> of an installed app, for every meeting link.",
                "Settings → Meeting Links", .meetingLinks, .linkTarget(allowsInherit: false), "system",
                title: { L10n.allMeetingLinks },
                read: { .string(settings.defaultMeetingLinkOpenTarget.rawValue) },
                write: { settings.defaultMeetingLinkOpenTarget = try Self.linkTarget($0, allowsInherit: false) }
            ),
        ] + MeetingLinkService.allCases.map { service in
            Self.main(
                "meetingLinks.\(service.rawValue)", .app, "Open \(service.rawValue) links with",
                "inherit (the default above), system, or application:<bundle ID> of an installed app.",
                "Settings → Meeting Links → Service Overrides", .meetingLinks,
                .linkTarget(allowsInherit: true), "inherit",
                title: { service.displayName },
                read: { .string(settings.values.meetingLinkOpenTarget(for: service).rawValue) },
                write: { try settings.values.setMeetingLinkOpenTarget(Self.linkTarget($0, allowsInherit: true), for: service) }
            )
        }
    }

    /// The app's one account keeps these for every Workspace; only the output language belongs to each Workspace.
    var summary: [SettingsCatalogDomain] {
        [
            workspaceSetting(
                "summary.style", "Summary style", "How long and how structured summaries are.",
                .choice(SummaryStyle.allCases.map(\.rawValue)), "detailed", title: { L10n.summaryStyle },
                read: { .string($0.generationSettings.summary.style.rawValue) },
                write: { $0.generationSettings.summary.style = try SummaryStyle(rawValue: Self.string($1))! }
            ),
            workspaceSetting(
                "summary.model", "Summary model", "The model that writes summaries. Changing it can change cost and where text is sent.",
                .model(images: false), WorkspaceGenerationSettings.LocalProcessing().model, title: { L10n.model },
                read: { .string($0.summaryModelID) }, write: { $0.summaryModelID = try Self.string($1) }
            ),
            workspaceSetting(
                "summary.reasoningEffort", "Summary reasoning effort", "How much the summary model reasons.",
                .effort(model: "summary.model"), WorkspaceGenerationSettings.LocalProcessing().reasoningEffort,
                title: { L10n.reasoningEffort },
                read: { .string($0.summaryReasoningEffort) }, write: { $0.summaryReasoningEffort = try Self.string($1) }
            ),
            workspaceSetting(
                "summary.fallbackModel", "Summary fallback model", "The model tried once when the summary model fails; "
                    + "empty for none. Name it when selecting a different summary model, or the change clears it.",
                .fallback(model: "summary.model", images: false), "", title: { L10n.model },
                read: { .string($0.generationSettings.local.fallbackModel ?? "") },
                write: { $0.generationSettings.local.fallbackModel = try Self.string($1).nilIfBlank }
            ),
            workspaceSetting(
                "summary.imageModel", "Image analysis model", "The model that reads screenshots for summaries; empty uses Dahlia's default.",
                .model(images: true), nil, processingStep: .imageAnalysis, title: { L10n.model },
                read: { .string($0.generationSettings.imageAnalysis.model ?? "") },
                write: { $0.generationSettings.imageAnalysis.model = try Self.string($1).nilIfBlank }
            ),
            workspaceSetting(
                "summary.imageFallbackModel", "Image analysis fallback model", "The model tried once when the image analysis model fails; "
                    + "empty for none. Name it when selecting a different image model, or the change clears it.",
                .fallback(model: "summary.imageModel", images: true), "", processingStep: .imageAnalysis, title: { L10n.model },
                read: { .string($0.generationSettings.imageAnalysis.fallbackModel ?? "") },
                write: { $0.generationSettings.imageAnalysis.fallbackModel = try Self.string($1).nilIfBlank }
            ),
            Self.workspaceOutputLanguage { workspaceSettings },
        ]
    }

    package static func workspaceOutputLanguage(
        model: @escaping @MainActor @Sendable () -> WorkspaceAISettingsModel
    ) -> SettingsCatalogDomain {
        SettingsCatalogDomain(
            id: "workspace.outputLanguage", scope: .workspace, name: "Summary output language",
            detail: "The language summaries of the open Workspace are written in.", location: "Settings → Workspace",
            page: .workspace, kind: .choice(SummaryLanguage.allCases.map(\.rawValue)), defaultValue: SummaryLanguage.ja.rawValue,
            rule: nil, applies: nextSummary, title: { L10n.summaryOutputLanguage },
            access: .workspace(
                read: { .string(model().generationSettings.outputLanguage.rawValue) },
                write: { id, before, value in
                    let model = model()
                    return try await model.setOutputLanguage(
                        SummaryLanguage(rawValue: Self.string(value))!, workspaceID: id, expected: SummaryLanguage(rawValue: Self.string(before))!
                    )
                }
            )
        )
    }

    var agent: [SettingsCatalogDomain] {
        [
            Self.agentSetting(
                "agent.language", "Agent language", "Auto uses the app language for the first reply and follows the conversation afterward.",
                .choice([""] + SummaryLanguage.allCases.map(\.englishName)),
                location: "New agent or the agent's panel → Settings", title: { L10n.language },
                read: { .string($0.language ?? "") }, write: { $0.language = $1.nilIfBlank }
            ),
            Self.agentSetting(
                "agent.intakeModel", "Agent MCP intake model", "Reads MCP event sources. An empty value uses Pi's default.",
                .model(images: false), title: { L10n.agentBotIntakeModel },
                read: { .string($0.intakeModel ?? "") }, write: { $0.intakeModel = $1.nilIfBlank }
            ),
            Self.agentSetting(
                "agent.intakeEffort", "Agent MCP intake reasoning effort", "How much the model reasons when reading MCP sources.",
                .effort(model: "agent.intakeModel"), title: { L10n.reasoningEffort },
                read: { .string($0.intakeEffort ?? "") }, write: { $0.intakeEffort = $1.nilIfBlank }
            ),
            Self.agentSetting(
                "agent.unattendedModel", "Agent unattended model",
                "Handles events, including meeting starts and ends, and schedules. An empty value uses the conversation's model.",
                .model(images: false), title: { L10n.agentBotUnattendedModel },
                read: { .string($0.unattendedModel ?? "") }, write: { $0.unattendedModel = $1.nilIfBlank }
            ),
            Self.agentSetting(
                "agent.unattendedEffort", "Agent unattended reasoning effort", "How much the unattended model reasons.",
                .effort(model: "agent.unattendedModel"), title: { L10n.reasoningEffort },
                read: { .string($0.unattendedEffort ?? "") }, write: { $0.unattendedEffort = $1.nilIfBlank }
            ),
        ]
    }

    // MARK: Read-only

    private var readOnly: [SettingsCatalogDomain] {
        [
            SettingsCatalogDomain(
                id: "meetings.liveCanvas", scope: .app, name: "Update Canvas",
                detail: "Sends live speech and screenshots to the meeting chat to update Canvas while recording.",
                location: "Recording panel → Live", page: nil,
                manualInstructions: "Open the recording panel's Live section and toggle Update Canvas.",
                kind: .toggle, defaultValue: "false", rule: .sideEffect, applies: Self.now, title: { L10n.liveCanvas },
                access: .main(read: { .bool(settings.liveCanvasEnabled) }, write: nil)
            ),
            Self.readMain(
                "general.audioRetention", "Recording audio retention", "Days a recording's audio is kept; 0 keeps it forever.",
                "Settings → General", .general, .number(BatchAudioRetentionPeriod.allCases.map(\.rawValue)), .irreversible,
                title: { L10n.batchAudioRetentionPeriod }
            ) { .number(Double(settings.batchAudioRetentionPeriod.rawValue)) },
            Self.readMain(
                "meetings.transcriptionLanguage", "Transcription language", "The language recordings are transcribed in.",
                "Settings → Recording & Transcription → Transcription", .transcription, .summary, .recording,
                title: { L10n.transcription }
            ) { .string(settings.transcriptionLocale) },
            Self.readMain(
                "meetings.automaticLanguageDetection", "Detect the transcription language", "Detects the spoken language of each recording.",
                "Settings → Recording & Transcription → Transcription", .transcription, .toggle, .recording,
                title: { L10n.transcription }
            ) { .bool(settings.automaticTranscriptionLanguageDetectionEnabled) },
            Self.readMain(
                "meetings.liveSubtitles", "Live subtitles", "Shows subtitles while recording.",
                "Settings → Recording & Transcription → Live Transcription", .liveSubtitles, .toggle, .recording,
                title: { L10n.liveSubtitles }
            ) { .bool(settings.liveSubtitleOverlayEnabled) },
            Self.readMain(
                "meetings.meetingDetection", "Meeting detection", "Notices when a meeting starts and offers to record it.",
                "Settings → General → Notifications", .general, .toggle, .recording, title: { L10n.meetingNotifications }
            ) { .bool(settings.meetingDetectionEnabled) },
            Self.readMain(
                "meetings.automaticStop", "Stop recording when the meeting ends", "Stops a recording when the meeting ends.",
                "Settings → Recording & Transcription → Transcription", .recordingStopDetection, .toggle, .recording,
                title: { L10n.recordingStopDetection }
            ) { .bool(settings.automaticMeetingEndRecordingStopEnabled) },
            Self.readMain(
                "summary.afterTranscription", "Summarize after transcription", "Summarizes each recording once it is transcribed.",
                "Meeting → Transcribe → Options", .transcription, .toggle, .dataFlow,
                manualInstructions: "Open a meeting's Transcribe options to change whether it is summarized after transcription.",
                title: { L10n.transcriptionAndSummary }
            ) { .bool(settings.generateSummaryAfterBatchTranscription) },
            Self.readMain(
                "summary.imageAnalysis", "Image analysis", "Sends screenshots to the image analysis model for summaries.",
                "Settings → Recording & Transcription → Image Analysis", .aiSummary, .toggle, .dataFlow, processingStep: .imageAnalysis,
                title: { L10n.transcriptionAndSummary }
            ) { .bool(workspaceSettings.generationSettings.imageAnalysis.enabled) },
            Self.readMain(
                "workspace.processingLocation", "Processing location", "local processes on this Mac; remote has a Dahlia Server process recordings.",
                "Desktop processing location", .workspace, .choice(WorkspaceGenerationSettings.SummaryMode.allCases.map(\.rawValue)), .dataFlow,
                manualInstructions: "Desktop recordings are processed on this Mac. There is no processing-location switch in Desktop Settings.",
                title: { L10n.transcriptionAndSummary }
            ) { .string(settings.currentWorkspace?.generationSettings.processing.location.rawValue ?? "local") },
            Self.readMain(
                "calendar.sources", "Calendar source kinds", "Enabled source kinds, separate from the individual calendars in calendar.selection.",
                "Settings → Calendar", .calendar, .summary, .dataFlow, title: { L10n.calendar }
            ) { .array(settings.enabledCalendarSources.map(\.rawValue).sorted().map(JSONValue.string)) },
            Self.readMain(
                "backups.destination", "Backup destination", "Where backups are stored: this Mac only, or a provider account.",
                "Settings → Backups", .backups, .summary, .dataFlow, title: { L10n.backups }
            ) { .string(settings.preferences.value(for: "backupStorageAccount", default: "local")) },
            Self.readMain(
                "agents.memory", "Memory", "Whether agents use their own MEMORY.md files.", "Settings → Memory", .memory, .toggle, .dataFlow,
                title: { L10n.agentMemory }
            ) { .bool(AgentLearningSettings.memoryEnabled(AppAccount.key, defaults: settings.preferences.access)) },
            SettingsCatalogDomain(
                id: "agents.webSearch", scope: .app, name: "Web search",
                detail: "Whether chats can search the web, and which search providers have an API key. Keys are secrets.",
                location: "Settings → Runtime Environment → Plugins", page: .agents, agentTab: .packages, kind: .summary, defaultValue: nil,
                rule: .permission, applies: Self.now, title: { L10n.agentAdvancedSettings },
                access: .loaded {
                    let configuration = try await packages.webAccessConfiguration()
                    return .object([
                        "enabled": .bool(configuration.webSearchEnabled),
                        "providersWithKeys": .array(AgentWebAccessSettings.apiKeys.filter {
                            configuration.apiKeys[$0.key]?.nilIfBlank != nil
                        }.map { .string($0.provider) }),
                    ])
                }
            ),
        ]
    }

    // MARK: Builders

}

package struct SettingsToolError: LocalizedError {
    package let message: String
    package init(_ message: String) { self.message = message }
    package var errorDescription: String? { message }
}

package extension JSONValue {
    /// The value as the model and the approval card show it.
    var displayText: String {
        switch self {
        case let .string(value): value.isEmpty ? "(default)" : value
        case let .number(value): Int(exactly: value).map(String.init) ?? String(value)
        case let .bool(value): String(value)
        case .null: "(none)"
        case .array, .object: (try? String(decoding: JSONEncoder().encode(self), as: UTF8.self)) ?? ""
        }
    }
}
