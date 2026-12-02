import AppKit
import DahliaRuntimeSupport
import Foundation

/// A setting AI chat reads with `settings_search`. AI changes it with `settings_set` only when `rule` is nil: the write
/// stores the value and nothing else, writing the old value back restores it, a recording in progress keeps going as
/// it was, and it changes no data destination, retention, cost (model choice excepted), permission, or secret.
struct SettingsCatalogEntry: Sendable {
    enum Scope: String, Sendable { case app, workspace, agent, providerAccount }

    /// The first condition a setting fails, so AI leaves it to the user.
    enum Rule: String, Sendable {
        case sideEffect, irreversible, recording, dataFlow, permission

        var explanation: String {
            switch self {
            case .sideEffect: "Changing it starts other work (files, sync, or network), so the user changes it in Settings."
            case .irreversible: "A change can lose data that writing the old value back does not restore."
            case .recording: "It changes how recordings are captured or transcribed."
            case .dataFlow: "It changes where data goes, what is kept, or what is billed."
            case .permission: "It controls what AI may do, or holds a secret."
            }
        }
    }

    enum Kind: Sendable {
        case toggle
        case choice([String])
        case number([Int])
        /// A model from the models this Mac can use now; `images` keeps those that read images.
        case model(images: Bool)
        /// A reasoning effort of the model the setting `model` names.
        case effort(model: String)
        /// Another model tried once when the setting `model` fails; empty for none. A change of `model` that does not
        /// name it clears it, so a fallback chosen for the old model never stays behind.
        case fallback(model: String, images: Bool)
        /// system, application:<bundle ID> of an installed app, and for a service also inherit.
        case linkTarget(allowsInherit: Bool)
        /// A value only Settings shows in full.
        case summary
    }

    enum Access: Sendable {
        /// Read and written on the main actor without suspending, so nothing writes between the check and the write.
        case main(read: @MainActor @Sendable () -> JSONValue, write: (@MainActor @Sendable (JSONValue) throws -> Void)?)
        /// A field of `agents.settingsJSON`, checked and written in one transaction.
        case agent(read: @Sendable (AgentSettings) -> JSONValue, write: (@Sendable (inout AgentSettings, JSONValue) -> Void)?)
        /// A Workspace value whose owner confirms durable compare-and-set before reporting success.
        case workspace(
            read: @MainActor @Sendable () -> JSONValue,
            write: @MainActor @Sendable (UUID, JSONValue, JSONValue) async throws -> Bool
        )
        /// Read-only state another service loads.
        case loaded(@Sendable () async throws -> JSONValue)
    }

    let id: String
    let scope: Scope
    /// English, for the model and the generated `dahlia-guide` reference.
    let name: String
    let detail: String
    /// Where the user changes it, in English.
    let location: String
    /// The Settings page `settings_open` shows; nil for an agent's panel.
    let page: SettingsCategory?
    var agentTab: AgentSettingsView.Tab?
    var appearanceTab: AppearanceSettingsView.Tab?
    var processingStep: MeetingProcessingFlow.Node?
    var manualInstructions: String?
    let kind: Kind
    let defaultValue: String?
    let rule: Rule?
    let applies: String
    /// The label the user sees, in the app's language.
    let title: @MainActor @Sendable () -> String
    let access: Access

    @MainActor
    func openSettings(in navigation: MainWindowNavigation) {
        guard let page else { return }
        navigation.openSettings(category: page)
        if page == .appearance { navigation.appearanceTab = appearanceTab ?? .general }
        if let agentTab { navigation.agentSettingsTab = agentTab }
        if let processingStep { navigation.meetingProcessingSelection = processingStep }
    }

    var isChangeable: Bool {
        guard rule == nil else { return false }
        return switch access {
        case let .main(_, write): write != nil
        case let .agent(_, write): write != nil
        case .workspace: true
        case .loaded: false
        }
    }
}

enum SettingsCatalog {
    static let now = "Now."
    static let nextSummary = "From the next summary or image analysis."
    static let nextAgentTurn = "From the agent's next turn."

    static let entries: [SettingsCatalogEntry] = appearance + calendar + meetingLinks + summary + agent + readOnly + additionalReadOnly +
        remainingReadOnly + [calendarSelectionEntry]

    /// `dahlia-guide`'s `references/settings.md`, so an AI without the settings tools (an external one on Local MCP)
    /// gives the same answers. `SettingsCatalogTests` keeps the committed file equal to this.
    static func referenceMarkdown() -> String {
        func values(_ entry: SettingsCatalogEntry) -> String {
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

        MCP configuration/availability, provider sign-in status, and Omnigent are outside this catalog. Use the tools
        exposed to Pi to identify current capabilities; their presence does not prove sign-in success.

        | ID | Setting | Where | Values | Default | AI may change | Applies |
        | --- | --- | --- | --- | --- | --- | --- |
        \(rows.joined(separator: "\n"))

        """
    }

    // MARK: Changeable

    private static let appearance: [SettingsCatalogEntry] = [
        main(
            "appearance.theme", .app, "Appearance", "Light, dark, or the system's appearance.",
            "Settings → Appearance → General", .appearance, .choice(AppAppearance.allCases.map(\.rawValue)), "system",
            title: { L10n.appearance },
            read: { .string(AppSettings.shared.appAppearance.rawValue) },
            write: { AppSettings.shared.appAppearance = try AppAppearance(rawValue: string($0))! }
        ),
        main(
            "appearance.language", .app, "App language", "The language of Dahlia's own screens; system follows macOS.",
            "Settings → Appearance → General", .appearance, .choice(AppLanguage.allCases.map(\.rawValue)), "system",
            title: { L10n.appLanguage },
            read: { .string(AppSettings.shared.appLanguage.rawValue) },
            write: { AppSettings.shared.appLanguage = try AppLanguage(rawValue: string($0))! }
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
        toggle(
            "general.artifactsBeta", "Show artifacts (beta)", false, get: { $0.artifactsBetaEnabled }, set: { $0.artifactsBetaEnabled = $1 },
            location: "Settings → General → Beta", page: .general, title: { L10n.artifactsBeta }
        ),
    ]

    private static let calendar: [SettingsCatalogEntry] = [
        filter("allDay", "Include all-day events", false, get: { $0.includesAllDayCalendarEvents }, set: { $0.includesAllDayCalendarEvents = $1 }) {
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

    private static let meetingLinks: [SettingsCatalogEntry] = [
        main(
            "meetingLinks.default", .app, "Open meeting links with",
            "system, or application:<bundle ID> of an installed app, for every meeting link.",
            "Settings → Meeting Links", .meetingLinks, .linkTarget(allowsInherit: false), "system",
            title: { L10n.allMeetingLinks },
            read: { .string(AppSettings.shared.defaultMeetingLinkOpenTarget.rawValue) },
            write: { AppSettings.shared.defaultMeetingLinkOpenTarget = try linkTarget($0, allowsInherit: false) }
        ),
    ] + MeetingLinkService.allCases.map { service in
        main(
            "meetingLinks.\(service.rawValue)", .app, "Open \(service.rawValue) links with",
            "inherit (the default above), system, or application:<bundle ID> of an installed app.",
            "Settings → Meeting Links → Service Overrides", .meetingLinks,
            .linkTarget(allowsInherit: true), "inherit",
            title: { service.displayName },
            read: { .string(AppSettings.shared.meetingLinkOpenTarget(for: service).rawValue) },
            write: { try AppSettings.shared.setMeetingLinkOpenTarget(linkTarget($0, allowsInherit: true), for: service) }
        )
    }

    /// The app's one account keeps these for every Workspace; only the output language belongs to each Workspace.
    private static let summary: [SettingsCatalogEntry] = [
        workspaceSetting(
            "summary.style", "Summary style", "How long and how structured summaries are.",
            .choice(SummaryStyle.allCases.map(\.rawValue)), "detailed", title: { L10n.summaryStyle },
            read: { .string($0.generationSettings.summary.style.rawValue) },
            write: { $0.generationSettings.summary.style = try SummaryStyle(rawValue: string($1))! }
        ),
        workspaceSetting(
            "summary.model", "Summary model", "The model that writes summaries. Changing it can change cost and where text is sent.",
            .model(images: false), WorkspaceGenerationSettings.LocalProcessing().model, title: { L10n.model },
            read: { .string($0.summaryModelID) }, write: { $0.summaryModelID = try string($1) }
        ),
        workspaceSetting(
            "summary.reasoningEffort", "Summary reasoning effort", "How much the summary model reasons.",
            .effort(model: "summary.model"), WorkspaceGenerationSettings.LocalProcessing().reasoningEffort,
            title: { L10n.reasoningEffort },
            read: { .string($0.summaryReasoningEffort) }, write: { $0.summaryReasoningEffort = try string($1) }
        ),
        workspaceSetting(
            "summary.fallbackModel", "Summary fallback model", "The model tried once when the summary model fails; "
                + "empty for none. Name it when selecting a different summary model, or the change clears it.",
            .fallback(model: "summary.model", images: false), "", title: { L10n.model },
            read: { .string($0.generationSettings.local.fallbackModel ?? "") },
            write: { $0.generationSettings.local.fallbackModel = try string($1).nilIfBlank }
        ),
        workspaceSetting(
            "summary.imageModel", "Image analysis model", "The model that reads screenshots for summaries; empty uses Dahlia's default.",
            .model(images: true), nil, processingStep: .imageAnalysis, title: { L10n.model },
            read: { .string($0.generationSettings.imageAnalysis.model ?? "") },
            write: { $0.generationSettings.imageAnalysis.model = try string($1).nilIfBlank }
        ),
        workspaceSetting(
            "summary.imageFallbackModel", "Image analysis fallback model", "The model tried once when the image analysis model fails; "
                + "empty for none. Name it when selecting a different image model, or the change clears it.",
            .fallback(model: "summary.imageModel", images: true), "", processingStep: .imageAnalysis, title: { L10n.model },
            read: { .string($0.generationSettings.imageAnalysis.fallbackModel ?? "") },
            write: { $0.generationSettings.imageAnalysis.fallbackModel = try string($1).nilIfBlank }
        ),
        workspaceOutputLanguage(),
    ]

    static func workspaceOutputLanguage(
        model: @escaping @MainActor @Sendable () -> WorkspaceAISettingsModel = { .shared }
    ) -> SettingsCatalogEntry {
        SettingsCatalogEntry(
            id: "workspace.outputLanguage", scope: .workspace, name: "Summary output language",
            detail: "The language summaries of the open Workspace are written in.", location: "Settings → Workspace",
            page: .workspace, kind: .choice(SummaryLanguage.allCases.map(\.rawValue)), defaultValue: SummaryLanguage.ja.rawValue,
            rule: nil, applies: nextSummary, title: { L10n.summaryOutputLanguage },
            access: .workspace(
                read: { .string(model().generationSettings.outputLanguage.rawValue) },
                write: { id, before, value in
                    let model = model()
                    return try await model.setOutputLanguage(
                        SummaryLanguage(rawValue: string(value))!, workspaceID: id, expected: SummaryLanguage(rawValue: string(before))!
                    )
                }
            )
        )
    }

    private static let agent: [SettingsCatalogEntry] = [
        agentSetting(
            "agent.language", "Agent language", "The language the agent works in; empty follows the conversation.",
            .choice([""] + SummaryLanguage.allCases.map(\.englishName)), title: { L10n.language },
            read: { .string($0.language ?? "") }, write: { $0.language = $1.nilIfBlank }
        ),
        agentSetting(
            "agent.intakeModel", "Agent intake model", "The model that reads the agent's sources; empty uses Pi's default.",
            .model(images: false), title: { L10n.agentBotIntakeModel },
            read: { .string($0.intakeModel ?? "") }, write: { $0.intakeModel = $1.nilIfBlank }
        ),
        agentSetting(
            "agent.intakeEffort", "Agent intake reasoning effort", "How much the intake model reasons.",
            .effort(model: "agent.intakeModel"), title: { L10n.reasoningEffort },
            read: { .string($0.intakeEffort ?? "") }, write: { $0.intakeEffort = $1.nilIfBlank }
        ),
        agentSetting(
            "agent.unattendedModel", "Agent unattended model",
            "The model of the agent's turns nobody started, such as events and schedules; empty uses the conversation's.",
            .model(images: false), title: { L10n.agentBotUnattendedModel },
            read: { .string($0.unattendedModel ?? "") }, write: { $0.unattendedModel = $1.nilIfBlank }
        ),
        agentSetting(
            "agent.unattendedEffort", "Agent unattended reasoning effort", "How much the unattended model reasons.",
            .effort(model: "agent.unattendedModel"), title: { L10n.reasoningEffort },
            read: { .string($0.unattendedEffort ?? "") }, write: { $0.unattendedEffort = $1.nilIfBlank }
        ),
    ]

    // MARK: Read-only

    private static let readOnly: [SettingsCatalogEntry] = [
        SettingsCatalogEntry(
            id: "meetings.liveCanvas", scope: .app, name: "Update Canvas",
            detail: "Sends live speech and screenshots to the meeting chat to update Canvas while recording.",
            location: "Recording panel → Live", page: nil,
            manualInstructions: "Open the recording panel's Live section and toggle Update Canvas.",
            kind: .toggle, defaultValue: "false", rule: .sideEffect, applies: now, title: { L10n.liveCanvas },
            access: .main(read: { .bool(AppSettings.shared.liveCanvasEnabled) }, write: nil)
        ),
        readMain(
            "general.audioRetention", "Recording audio retention", "Days a recording's audio is kept; 0 keeps it forever.",
            "Settings → General", .general, .number(BatchAudioRetentionPeriod.allCases.map(\.rawValue)), .irreversible,
            title: { L10n.batchAudioRetentionPeriod }
        ) { .number(Double(AppSettings.shared.batchAudioRetentionPeriod.rawValue)) },
        readMain(
            "meetings.transcriptionLanguage", "Transcription language", "The language recordings are transcribed in.",
            "Settings → Recording & Transcription → Transcription", .transcription, .summary, .recording,
            title: { L10n.transcription }
        ) { .string(AppSettings.shared.transcriptionLocale) },
        readMain(
            "meetings.automaticLanguageDetection", "Detect the transcription language", "Detects the spoken language of each recording.",
            "Settings → Recording & Transcription → Transcription", .transcription, .toggle, .recording,
            title: { L10n.transcription }
        ) { .bool(AppSettings.shared.automaticTranscriptionLanguageDetectionEnabled) },
        readMain(
            "meetings.liveSubtitles", "Live subtitles", "Shows subtitles while recording.",
            "Settings → Recording & Transcription → Live Transcription", .liveSubtitles, .toggle, .recording,
            title: { L10n.liveSubtitles }
        ) { .bool(AppSettings.shared.liveSubtitleOverlayEnabled) },
        readMain(
            "meetings.meetingDetection", "Meeting detection", "Notices when a meeting starts and offers to record it.",
            "Settings → General → Notifications", .general, .toggle, .recording, title: { L10n.meetingNotifications }
        ) { .bool(AppSettings.shared.meetingDetectionEnabled) },
        readMain(
            "meetings.automaticStop", "Stop recording when the meeting ends", "Stops a recording when the meeting ends.",
            "Settings → Recording & Transcription → Transcription", .recordingStopDetection, .toggle, .recording,
            title: { L10n.recordingStopDetection }
        ) { .bool(AppSettings.shared.automaticMeetingEndRecordingStopEnabled) },
        readMain(
            "summary.afterTranscription", "Summarize after transcription", "Summarizes each recording once it is transcribed.",
            "Meeting → Transcribe → Options", .transcription, .toggle, .dataFlow,
            manualInstructions: "Open a meeting's Transcribe options to change whether it is summarized after transcription.",
            title: { L10n.transcriptionAndSummary }
        ) { .bool(AppSettings.shared.generateSummaryAfterBatchTranscription) },
        readMain(
            "summary.imageAnalysis", "Image analysis", "Sends screenshots to the image analysis model for summaries.",
            "Settings → Recording & Transcription → Image Analysis", .aiSummary, .toggle, .dataFlow, processingStep: .imageAnalysis,
            title: { L10n.transcriptionAndSummary }
        ) { .bool(WorkspaceAISettingsModel.shared.generationSettings.imageAnalysis.enabled) },
        readMain(
            "workspace.processingLocation", "Processing location", "local processes on this Mac; remote has a Dahlia Server process recordings.",
            "Desktop processing location", .workspace, .choice(WorkspaceGenerationSettings.SummaryMode.allCases.map(\.rawValue)), .dataFlow,
            manualInstructions: "Desktop recordings are processed on this Mac. There is no processing-location switch in Desktop Settings.",
            title: { L10n.transcriptionAndSummary }
        ) { .string(AppSettings.shared.currentWorkspace?.generationSettings.processing.location.rawValue ?? "local") },
        readMain(
            "calendar.sources", "Calendar source kinds", "Enabled source kinds, separate from the individual calendars in calendar.selection.",
            "Settings → Calendar", .calendar, .summary, .dataFlow, title: { L10n.calendar }
        ) { .array(AppSettings.shared.enabledCalendarSources.map(\.rawValue).sorted().map(JSONValue.string)) },
        readMain(
            "backups.destination", "Backup destination", "Where backups are stored: this Mac only, or a provider account.",
            "Settings → Backups", .backups, .summary, .dataFlow, title: { L10n.backups }
        ) { .string(UserDefaults.standard.string(forKey: "backupStorageAccount") ?? "local") },
        readMain(
            "agents.memory", "Memory", "Whether chats save and use memory.", "Settings → Memory", .memory, .toggle, .dataFlow,
            title: { L10n.agentMemory }
        ) { .bool(AgentLearningSettings.memoryEnabled(AppAccount.key)) },
        SettingsCatalogEntry(
            id: "agents.webSearch", scope: .app, name: "Web search",
            detail: "Whether chats can search the web, and which search providers have an API key. Keys are secrets.",
            location: "Settings → Runtime Environment → Plugins", page: .agents, agentTab: .packages, kind: .summary, defaultValue: nil,
            rule: .permission, applies: now, title: { L10n.agentAdvancedSettings },
            access: .loaded {
                let configuration = try await PiPackageService.shared.webAccessConfiguration()
                return .object([
                    "enabled": .bool(configuration.webSearchEnabled),
                    "providersWithKeys": .array(AgentWebAccessSettings.apiKeys.filter {
                        configuration.apiKeys[$0.key]?.nilIfBlank != nil
                    }.map { .string($0.provider) }),
                ])
            }
        ),
    ]

    // MARK: Builders

    // swiftlint:disable:next function_parameter_count
    private static func main(
        _ id: String,
        _ scope: SettingsCatalogEntry.Scope,
        _ name: String,
        _ detail: String,
        _ location: String,
        _ page: SettingsCategory,
        _ kind: SettingsCatalogEntry.Kind,
        _ defaultValue: String?,
        appearanceTab: AppearanceSettingsView.Tab? = nil,
        processingStep: MeetingProcessingFlow.Node? = nil,
        title: @escaping @MainActor @Sendable () -> String,
        read: @escaping @MainActor @Sendable () -> JSONValue,
        write: @escaping @MainActor @Sendable (JSONValue) throws -> Void
    ) -> SettingsCatalogEntry {
        SettingsCatalogEntry(
            id: id, scope: scope, name: name, detail: detail, location: location, page: page, appearanceTab: appearanceTab,
            processingStep: processingStep, kind: kind,
            defaultValue: defaultValue, rule: nil, applies: now, title: title, access: .main(read: read, write: write)
        )
    }

    private static func defaults(
        _ id: String,
        _ name: String,
        _ detail: String,
        _ kind: SettingsCatalogEntry.Kind,
        key: String,
        default value: JSONValue,
        title: @escaping @MainActor @Sendable () -> String
    ) -> SettingsCatalogEntry {
        main(
            id, .app, name, detail, "Settings → Appearance → General", .appearance, kind, value.displayText, title: title,
            read: {
                let stored = UserDefaults.standard.object(forKey: key)
                if let number = stored as? Int { return .number(Double(number)) }
                if let string = stored as? String { return .string(string) }
                return value
            },
            write: { value in
                if case let .number(number) = value {
                    UserDefaults.standard.set(Int(number), forKey: key)
                } else {
                    try UserDefaults.standard.set(string(value), forKey: key)
                }
            }
        )
    }

    typealias Getter = @MainActor @Sendable (AppSettings) -> Bool
    typealias Setter = @MainActor @Sendable (AppSettings, Bool) -> Void

    private static func toggle(
        _ id: String,
        _ name: String,
        _ value: Bool,
        get: @escaping Getter,
        set: @escaping Setter,
        location: String,
        page: SettingsCategory,
        appearanceTab: AppearanceSettingsView.Tab? = nil,
        title: @escaping @MainActor @Sendable () -> String
    ) -> SettingsCatalogEntry {
        main(
            id, .app, name, name + ".", location, page, .toggle, String(value), appearanceTab: appearanceTab, title: title,
            read: { .bool(get(AppSettings.shared)) },
            write: { try set(AppSettings.shared, bool($0)) }
        )
    }

    private static func filter(
        _ id: String,
        _ name: String,
        _ value: Bool,
        get: @escaping Getter,
        set: @escaping Setter,
        title: @escaping @MainActor @Sendable () -> String
    ) -> SettingsCatalogEntry {
        toggle(
            "calendar.\(id)", name, value, get: get, set: set, location: "Settings → Calendar → Event Display", page: .eventDisplay,
            title: title
        )
    }

    private static func workspaceSetting(
        _ id: String,
        _ name: String,
        _ detail: String,
        _ kind: SettingsCatalogEntry.Kind,
        _ defaultValue: String?,
        processingStep: MeetingProcessingFlow.Node = .summary,
        title: @escaping @MainActor @Sendable () -> String,
        read: @escaping @MainActor @Sendable (WorkspaceAISettingsModel) -> JSONValue,
        write: @escaping @MainActor @Sendable (WorkspaceAISettingsModel, JSONValue) throws -> Void
    ) -> SettingsCatalogEntry {
        // Written through the model Settings edits, so an open Settings page shows the change and saves on top of it.
        SettingsCatalogEntry(
            id: id, scope: .app, name: name, detail: detail,
            location: processingStep == .imageAnalysis ? "Settings → Recording & Transcription → Image Analysis" :
                "Settings → Recording & Transcription → Summary",
            page: .aiSummary, processingStep: processingStep, kind: kind, defaultValue: defaultValue, rule: nil, applies: nextSummary, title: title,
            access: .main(read: { read(WorkspaceAISettingsModel.shared) }, write: { try write(openWorkspaceModel(), $0) })
        )
    }

    private static func agentSetting(
        _ id: String,
        _ name: String,
        _ detail: String,
        _ kind: SettingsCatalogEntry.Kind,
        title: @escaping @MainActor @Sendable () -> String,
        read: @escaping @Sendable (AgentSettings) -> JSONValue,
        write: @escaping @Sendable (inout AgentSettings, String) -> Void
    ) -> SettingsCatalogEntry {
        SettingsCatalogEntry(
            id: id, scope: .agent, name: name, detail: detail, location: "The agent's panel → Settings", page: nil, kind: kind,
            defaultValue: "", rule: nil, applies: nextAgentTurn, title: title,
            access: .agent(read: read, write: { settings, value in write(&settings, value.stringValue ?? "") })
        )
    }

    static func readMain(
        _ id: String,
        _ name: String,
        _ detail: String,
        _ location: String,
        _ page: SettingsCategory,
        _ kind: SettingsCatalogEntry.Kind,
        _ rule: SettingsCatalogEntry.Rule,
        processingStep: MeetingProcessingFlow.Node? = nil,
        manualInstructions: String? = nil,
        title: @escaping @MainActor @Sendable () -> String,
        read: @escaping @MainActor @Sendable () -> JSONValue
    ) -> SettingsCatalogEntry {
        SettingsCatalogEntry(
            id: id, scope: .app, name: name, detail: detail, location: location, page: page, processingStep: processingStep,
            manualInstructions: manualInstructions, kind: kind, defaultValue: nil,
            rule: rule, applies: now, title: title, access: .main(read: read, write: nil)
        )
    }

    // MARK: Values

    static func string(_ value: JSONValue) throws -> String {
        guard let string = value.stringValue else { throw SettingsToolError("Expected a string.") }
        return string
    }

    static func bool(_ value: JSONValue) throws -> Bool {
        guard let bool = value.boolValue else { throw SettingsToolError("Expected true or false.") }
        return bool
    }

    @MainActor
    private static func openWorkspaceModel() throws -> WorkspaceAISettingsModel {
        let model = WorkspaceAISettingsModel.shared
        // Without an open Workspace the model saves nothing.
        guard model.workspaceID != nil else { throw SettingsToolError("No Workspace is open in Dahlia.") }
        return model
    }

    static func linkTarget(_ value: JSONValue, allowsInherit: Bool) throws -> MeetingLinkOpenTarget {
        let raw = try string(value)
        guard let target = MeetingLinkOpenTarget(rawValue: raw), allowsInherit || target != .inheritGlobal else {
            throw SettingsToolError("Use \(allowsInherit ? "inherit, " : "")system, or application:<bundle ID>.")
        }
        if case let .application(bundleIdentifier) = target,
           NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) == nil {
            throw SettingsToolError("No app with the bundle ID \(bundleIdentifier) is installed.")
        }
        return target
    }
}

struct SettingsToolError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

extension JSONValue {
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
