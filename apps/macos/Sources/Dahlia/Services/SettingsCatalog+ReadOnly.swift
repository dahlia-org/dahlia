import DahliaRuntimeSupport
import Foundation
import GRDB

extension SettingsCatalog {
    /// Source strings can embed credentials in user info, query parameters, paths or non-URL Git syntax.
    /// Presence/count summaries never need to parse or echo any part of those strings.
    static func registrySummary(_ registry: String?) -> JSONValue {
        .object(["customConfigured": .bool(registry?.isEmpty == false)])
    }

    static func packageSummary(_ sources: [String]) -> JSONValue {
        .object(["count": .number(Double(sources.count))])
    }

    static let remainingReadOnly: [SettingsCatalogEntry] = [
        readMain(
            "appearance.sidebarStyle",
            "Meeting sidebar row style",
            "Meeting sidebar row style.",
            "Settings → Appearance",
            .appearance,
            .summary,
            .sideEffect,
            title: { L10n.sidebarDisplayStyle }
        ) {
            .string(UserDefaults.standard.string(forKey: AppSettings.meetingSidebarRowStyleUserDefaultsKey) ?? MeetingSidebarRowStyle.standard
                .rawValue)
        },
        readMain(
            "appearance.languageScope",
            "App language scope",
            "App language scope.",
            "Settings → Language",
            .language,
            .summary,
            .sideEffect,
            title: { L10n.language }
        ) { .string(AppSettings.shared.appLanguageScopeRawValue) },
        readMain(
            "appearance.enabledLanguages",
            "Enabled languages",
            "Enabled languages.",
            "Settings → Language",
            .language,
            .summary,
            .sideEffect,
            title: { L10n.language }
        ) { .array(AppSettings.shared.enabledLanguageIdentifiers.sorted().map(JSONValue.string)) },
        readMain(
            "summary.detailLevel",
            "Summary detail level",
            "Summary detail level.",
            "Settings → Recording & Transcription → Summary",
            .aiSummary,
            .summary,
            .dataFlow,
            title: { L10n.summaryDetailLevel }
        ) { .string(AppSettings.shared.summaryDetailLevel.rawValue) },
        readMain(
            "agents.chatModel",
            "Chat model",
            "Chat model.",
            "Chat → Model selector",
            .modelProvider,
            .summary,
            .dataFlow,
            manualInstructions: "Use the model selector in this chat to change its model.",
            title: { L10n.model }
        ) { .object(["account": .string(WorkspaceAISettingsModel.shared.chatModelID), "withoutWorkspace": .string(AppSettings.shared.chatModelID)]) },
        readMain(
            "agents.chatEffort",
            "Chat reasoning effort",
            "Chat reasoning effort.",
            "Chat → Reasoning effort selector",
            .modelProvider,
            .summary,
            .dataFlow,
            manualInstructions: "Use the reasoning effort selector in this chat.",
            title: { L10n.reasoningEffort }
        ) {
            let account = WorkspaceAISettingsModel.shared.chatReasoningEffort
            let fallback = AppSettings.shared.chatReasoningEffort
            return .object(["account": .string(account), "withoutWorkspace": .string(fallback)])
        },
        readMain(
            "agents.modelVisibility",
            "Model visibility overrides",
            "Model visibility overrides.",
            "Settings → Models",
            .modelProvider,
            .summary,
            .permission,
            title: { L10n.agentModels }
        ) { .object(AgentModelSettings.choices().mapValues(JSONValue.bool)) },
        readMain(
            "agents.registry",
            "Pi npm registry",
            "Whether a custom Pi npm registry is configured; its address can contain credentials and is not returned.",
            "Settings → Runtime Environment",
            .agents,
            .summary,
            .sideEffect,
            title: { L10n.piRegistrySettings }
        ) { registrySummary(UserDefaults.standard.string(forKey: PiInstaller.registryDefaultsKey())) },
        readMain(
            "agents.profilePath",
            "User profile file",
            "User profile file.",
            "Settings → Profile",
            .profile,
            .summary,
            .dataFlow,
            title: { L10n.userProfile }
        ) { .string(UserProfile.url().path) },
        readMain(
            "agents.memoryEffort",
            "Memory review reasoning effort",
            "Memory review reasoning effort.",
            "Settings → Memory",
            .memory,
            .summary,
            .permission,
            title: { L10n.reasoningEffort }
        ) { .string(AgentLearningSettings.reviewEffort(AppAccount.key, kind: .memory)) },
        readMain(
            "agents.skillModel",
            "Skill review model",
            "Skill review model.",
            "Settings → Skills",
            .skills,
            .summary,
            .permission,
            title: { L10n.model }
        ) { .string(AgentLearningSettings.reviewModel(AppAccount.key, kind: .skill)) },
        readMain(
            "agents.skillEffort",
            "Skill review reasoning effort",
            "Skill review reasoning effort.",
            "Settings → Skills",
            .skills,
            .summary,
            .permission,
            title: { L10n.reasoningEffort }
        ) { .string(AgentLearningSettings.reviewEffort(AppAccount.key, kind: .skill)) },
        readMain(
            "agents.curator",
            "Skill curator",
            "Skill curator.",
            "Settings → Skills",
            .skills,
            .summary,
            .sideEffect,
            title: { L10n.agentSkills }
        ) { .bool(SkillCuratorSettings.enabled(AppAccount.key)) },
        readMain(
            "agents.curatorInterval",
            "Skill curator interval hours",
            "Skill curator interval hours.",
            "Settings → Skills",
            .skills,
            .summary,
            .sideEffect,
            title: { L10n.agentSkills }
        ) { .number(Double(SkillCuratorSettings.intervalHours(AppAccount.key))) },
        readMain(
            "agents.curatorArchive",
            "Skill archive after days",
            "Skill archive after days.",
            "Settings → Skills",
            .skills,
            .summary,
            .irreversible,
            title: { L10n.agentSkills }
        ) { .number(Double(SkillCuratorSettings.archiveAfterDays(AppAccount.key))) },
        readMain(
            "agents.curatorConsolidate",
            "Consolidate skills",
            "Consolidate skills.",
            "Settings → Skills",
            .skills,
            .summary,
            .sideEffect,
            title: { L10n.agentSkills }
        ) { .bool(SkillCuratorSettings.consolidate(AppAccount.key)) },
        readMain(
            "agents.curatorModel",
            "Skill curator model",
            "Skill curator model.",
            "Settings → Skills",
            .skills,
            .summary,
            .permission,
            title: { L10n.model }
        ) { .string(SkillCuratorSettings.model(AppAccount.key)) },
        readMain(
            "agents.curatorEffort",
            "Skill curator reasoning effort",
            "Skill curator reasoning effort.",
            "Settings → Skills",
            .skills,
            .summary,
            .permission,
            title: { L10n.reasoningEffort }
        ) { .string(SkillCuratorSettings.effort(AppAccount.key)) },
        readMain(
            "summary.imageFallbackModel",
            "Image analysis fallback model",
            "Image analysis fallback model.",
            "Settings → Recording & Transcription → Image Analysis",
            .aiSummary,
            .summary,
            .dataFlow,
            processingStep: .imageAnalysis,
            title: { L10n.model }
        ) { .string(WorkspaceAISettingsModel.shared.generationSettings.imageAnalysis.fallbackModel ?? "") },
        readMain(
            "summary.fallbackModel",
            "Summary fallback model",
            "Summary fallback model.",
            "Settings → Recording & Transcription → Summary",
            .aiSummary,
            .summary,
            .dataFlow,
            title: { L10n.model }
        ) { .string(WorkspaceAISettingsModel.shared.generationSettings.local.fallbackModel ?? "") },
        readMain(
            "workspace.liveTranscriptDraft",
            "Live transcript draft",
            "Live transcript draft.",
            "Settings → Recording & Transcription",
            .liveSubtitles,
            .summary,
            .recording,
            title: { L10n.transcription }
        ) { .bool(WorkspaceAISettingsModel.shared.generationSettings.liveTranscriptDraft) },
        readMain(
            "workspace.automaticProcessing",
            "Automatic processing",
            "Automatic processing.",
            "Settings → Recording & Transcription",
            .transcription,
            .summary,
            .sideEffect,
            title: { L10n.workspace }
        ) { .bool(WorkspaceAISettingsModel.shared.generationSettings.automaticProcessing) },
        readMain(
            "tracing.content",
            "Tracing content",
            "Tracing content.",
            "Settings → Tracing",
            .tracing,
            .summary,
            .dataFlow,
            title: { L10n.agentProviderTracing }
        ) { .array(OTelContent.current().map(\.rawValue).sorted().map(JSONValue.string)) },
        readMain(
            "tracing.destination",
            "Tracing destination",
            "Tracing destination.",
            "Settings → Tracing",
            .tracing,
            .summary,
            .dataFlow,
            title: { L10n.agentProviderTracing }
        ) { .string(UserDefaults.standard.string(forKey: OTelDestinationSetting.userDefaultsKey) ?? "")
        },
        readMain(
            "search.ranking",
            "Meeting search ranking",
            "Meeting search ranking.",
            "Settings → Search",
            .search,
            .summary,
            .sideEffect,
            title: { L10n.search }
        ) {
            let weights = AppSettings.shared.meetingSearchRankingPolicy.weights
            return .object(Dictionary(uniqueKeysWithValues: weights.map { ($0.key.rawValue, JSONValue.number($0.value)) }))
        },
        SettingsCatalogEntry(
            id: "agent.smartRouting", scope: .agent, name: "Smart model routing", detail: "Smart model routing.",
            location: "The agent's panel → Settings",
            page: nil, kind: .summary, defaultValue: nil, rule: .permission, applies: nextAgentTurn,
            title: { L10n.agentAdvancedSettings }, access: .agent(read: { .bool($0.smartRouting) }, write: nil)
        ),
        SettingsCatalogEntry(
            id: "agent.workerApproval", scope: .agent, name: "Worker approval method", detail: "Worker approval method.",
            location: "The agent's panel → Settings",
            page: nil, kind: .summary, defaultValue: nil, rule: .permission, applies: nextAgentTurn,
            title: { L10n.agentAdvancedSettings }, access: .agent(read: { .string($0.workerApprovalMethod.rawValue) }, write: nil)
        ),
        SettingsCatalogEntry(
            id: "agent.workerDeniedTools", scope: .agent, name: "Worker denied tools", detail: "Worker denied tools.",
            location: "The agent's panel → Settings",
            page: nil, kind: .summary, defaultValue: nil, rule: .permission, applies: nextAgentTurn,
            title: { L10n.agentAdvancedSettings }, access: .agent(read: { .array($0.workerDeniedTools.map(JSONValue.string)) }, write: nil)
        ),
        SettingsCatalogEntry(
            id: "providers.accounts", scope: .providerAccount, name: "Provider account defaults",
            detail: "Connected accounts, Databricks catalog/schema and Google Drive folder. Credentials are never returned.",
            location: "Settings → Providers", page: .providers, kind: .summary, defaultValue: nil,
            rule: .dataFlow, applies: now, title: { L10n.providerAccounts }, access: .loaded {
                guard let queue = AccountsDatabase.current() else { return .array([]) }
                return try await queue.read { db in
                    try .array(DahliaAccountConnectionRecord.fetchAll(db).map { record in
                        let settings = try JSONDecoder().decode(ProviderAccountSettings.self, from: Data(record.settingsJSON.utf8))
                        return .object([
                            "id": .string(record.id.uuidString), "kind": .string(record.kind), "origin": .string(record.origin),
                            "catalog": settings.databricks?.catalog.map(JSONValue.string) ?? .null,
                            "schema": settings.databricks?.schema.map(JSONValue.string) ?? .null,
                            "googleDriveFolder": settings.cloudStorage?.googleDriveFolderName.map(JSONValue.string) ?? .null,
                        ])
                    })
                }
            }
        ),
        SettingsCatalogEntry(
            id: "agents.packages", scope: .app, name: "Pi packages",
            detail: "Number of configured Pi packages; sources can contain credentials and are not returned.",
            location: "Settings → Runtime Environment → Plugins", page: .agents, agentTab: .packages,
            kind: .summary, defaultValue: nil, rule: .permission, applies: now, title: { L10n.agentPackages },
            access: .loaded { try await packageSummary(PiPackageService.shared.packages()) }
        ),
    ]
    static let additionalReadOnly: [SettingsCatalogEntry] = [
        SettingsCatalogEntry(
            id: "meetings.echoCancellation", scope: .app, name: "Echo cancellation", detail: "Echo cancellation.",
            location: "Settings → General", page: .general, kind: .summary, defaultValue: nil,
            rule: .recording, applies: now, title: { L10n.externalMicrophoneEchoCancellation }, access: .main(
                read: { .bool(AppSettings.shared.forceEchoCancellationForExternalMicrophone) },
                write: nil
            )
        ),
        SettingsCatalogEntry(
            id: "meetings.stallTimeout", scope: .app, name: "Transcription stall timeout", detail: "Transcription stall timeout.",
            location: "Settings → General", page: .general, kind: .summary, defaultValue: nil,
            rule: .recording, applies: now, title: { L10n.batchTranscriptionStallTimeout }, access: .main(
                read: { .number(Double(AppSettings.shared.batchTranscriptionStallTimeout.rawValue)) },
                write: nil
            )
        ),
        SettingsCatalogEntry(
            id: "meetings.liveSubtitleLanguage", scope: .app, name: "Live subtitle language", detail: "Live subtitle language.",
            location: "Settings → Recording & Transcription → Live Transcription", page: .liveSubtitles, kind: .summary, defaultValue: nil,
            rule: .recording, applies: now, title: { L10n.language }, access: .main(
                read: { .string(AppSettings.shared.liveSubtitleLocale) },
                write: nil
            )
        ),
        SettingsCatalogEntry(
            id: "meetings.subtitleTranslation", scope: .app, name: "Subtitle translation", detail: "Subtitle translation.",
            location: "Settings → Recording & Transcription → Live Transcription", page: .liveSubtitles, kind: .summary, defaultValue: nil,
            rule: .recording, applies: now, title: { L10n.liveSubtitleTranslation }, access: .main(
                read: { .bool(AppSettings.shared.liveSubtitleTranslationEnabled) },
                write: nil
            )
        ),
        SettingsCatalogEntry(
            id: "meetings.subtitleTranslationLanguage", scope: .app, name: "Subtitle translation target language",
            detail: "Subtitle translation target language.",
            location: "Settings → Recording & Transcription → Live Transcription", page: .liveSubtitles, kind: .summary, defaultValue: nil,
            rule: .recording, applies: now, title: { L10n.language }, access: .main(
                read: { .string(AppSettings.shared.liveSubtitleTranslationTargetLanguage) },
                write: nil
            )
        ),
        SettingsCatalogEntry(
            id: "meetings.subtitleSource", scope: .app, name: "Live subtitle source", detail: "Live subtitle source.",
            location: "Settings → Recording & Transcription → Live Transcription", page: .liveSubtitles, kind: .summary, defaultValue: nil,
            rule: .recording, applies: now, title: { L10n.liveSubtitles }, access: .main(
                read: { .string(AppSettings.shared.liveSubtitleSourceModeRawValue) },
                write: nil
            )
        ),
        SettingsCatalogEntry(
            id: "meetings.subtitleSegments", scope: .app, name: "Live subtitle segment count", detail: "Live subtitle segment count.",
            location: "Settings → Recording & Transcription → Live Transcription", page: .liveSubtitles, kind: .summary, defaultValue: nil,
            rule: .recording, applies: now, title: { L10n.liveSubtitleOverlaySegmentCount }, access: .main(
                read: { .number(Double(AppSettings.shared.liveSubtitleOverlaySegmentCount)) },
                write: nil
            )
        ),
        SettingsCatalogEntry(
            id: "meetings.screenshotInterval", scope: .app, name: "Screenshot interval seconds", detail: "Screenshot interval seconds.",
            location: "Settings → Recording & Transcription → Screenshots", page: .screenshots, kind: .summary, defaultValue: nil,
            rule: .recording, applies: now, title: { L10n.screenshotInterval }, access: .main(
                read: { .number(Double(AppSettings.shared.automaticScreenshotIntervalSeconds)) },
                write: nil
            )
        ),
        SettingsCatalogEntry(
            id: "meetings.adaptiveScreenshots", scope: .app, name: "Adaptive screenshot interval", detail: "Adaptive screenshot interval.",
            location: "Settings → Recording & Transcription → Screenshots", page: .screenshots, kind: .summary, defaultValue: nil,
            rule: .recording, applies: now, title: { L10n.adaptiveScreenshotInterval }, access: .main(
                read: { .bool(AppSettings.shared.automaticScreenshotAdaptiveIntervalEnabled) },
                write: nil
            )
        ),
        SettingsCatalogEntry(
            id: "meetings.screenshotThreshold", scope: .app, name: "Screenshot change threshold percent",
            detail: "Screenshot change threshold percent.",
            location: "Settings → Recording & Transcription → Screenshots", page: .screenshots, kind: .summary, defaultValue: nil,
            rule: .recording, applies: now, title: { L10n.screenshotChangeThreshold }, access: .main(
                read: { .number(Double(AppSettings.shared.automaticScreenshotChangeThresholdPercent)) },
                write: nil
            )
        ),
        SettingsCatalogEntry(
            id: "meetings.screenshotSharedRegion", scope: .app, name: "Detect screenshot changes in shared region only",
            detail: "Detect screenshot changes in shared region only.",
            location: "Settings → Recording & Transcription → Screenshots", page: .screenshots, kind: .summary, defaultValue: nil,
            rule: .recording, applies: now, title: { L10n.detectScreenshotChangesInSharedContentOnly }, access: .main(
                read: { .bool(AppSettings.shared.automaticScreenshotDetectChangesInSharedRegionOnly) },
                write: nil
            )
        ),
        SettingsCatalogEntry(
            id: "meetings.screenshotCrop", scope: .app, name: "Crop screenshots to shared region", detail: "Crop screenshots to shared region.",
            location: "Settings → Recording & Transcription → Screenshots", page: .screenshots, kind: .summary, defaultValue: nil,
            rule: .recording, applies: now, title: { L10n.screenshots }, access: .main(
                read: { .bool(AppSettings.shared.automaticScreenshotCropToSharedRegion) },
                write: nil
            )
        ),
        SettingsCatalogEntry(
            id: "meetings.screenshotWindow", scope: .app, name: "Select meeting window for screenshots",
            detail: "Select meeting window for screenshots.",
            location: "Settings → Recording & Transcription → Screenshots", page: .screenshots, kind: .summary, defaultValue: nil,
            rule: .recording, applies: now, title: { L10n.selectMeetingWindowForScreenshots }, access: .main(
                read: { .bool(AppSettings.shared.automaticScreenshotSelectsMeetingWindow) },
                write: nil
            )
        ),
        SettingsCatalogEntry(
            id: "meetings.microphoneNotifications", scope: .app, name: "Microphone meeting notifications",
            detail: "Microphone meeting notifications.",
            location: "Settings → General → Notifications", page: .general, kind: .summary, defaultValue: nil,
            rule: .recording, applies: now, title: { L10n.meetingNotifications }, access: .main(
                read: { .bool(AppSettings.shared.microphoneMeetingNotificationsEnabled) },
                write: nil
            )
        ),
        SettingsCatalogEntry(
            id: "meetings.calendarNotifications", scope: .app, name: "Calendar meeting notifications", detail: "Calendar meeting notifications.",
            location: "Settings → General → Notifications", page: .general, kind: .summary, defaultValue: nil,
            rule: .recording, applies: now, title: { L10n.meetingNotifications }, access: .main(
                read: { .bool(AppSettings.shared.calendarEventMeetingNotificationsEnabled) },
                write: nil
            )
        ),
        SettingsCatalogEntry(
            id: "meetings.notificationPresentation", scope: .app, name: "Meeting notification presentation",
            detail: "Meeting notification presentation.",
            location: "Settings → General → Notifications", page: .general, kind: .summary, defaultValue: nil,
            rule: .recording, applies: now, title: { L10n.meetingNotifications }, access: .main(
                read: { .string(AppSettings.shared.meetingNotificationPresentationRawValue) },
                write: nil
            )
        ),
        SettingsCatalogEntry(
            id: "summary.export", scope: .app, name: "Export summaries to Workspace", detail: "Export summaries to Workspace.",
            location: "Settings → Recording & Transcription → Transcription", page: .transcription, kind: .summary, defaultValue: nil,
            rule: .sideEffect, applies: now, title: { L10n.transcriptionAndSummary }, access: .main(
                read: { .bool(AppSettings.shared.exportBatchSummaryToWorkspace) },
                write: nil
            )
        ),
        SettingsCatalogEntry(
            id: "summary.customInstructions", scope: .app, name: "Use custom instructions in summaries",
            detail: "Use custom instructions in summaries.",
            location: "Settings → Runtime Environment → Pi & Chat", page: .agents, kind: .summary, defaultValue: nil,
            rule: .permission, applies: now, title: { L10n.chatCustomInstructionsUseForSummary }, access: .main(
                read: { .bool(UserDefaults.standard.bool(forKey: AgentChatInstructions.summaryEnabledKey())) },
                write: nil
            )
        ),
        SettingsCatalogEntry(
            id: "agents.customInstructions", scope: .app, name: "Chat custom instructions", detail: "Chat custom instructions.",
            location: "Settings → Runtime Environment", page: .agents, kind: .summary, defaultValue: nil,
            rule: .permission, applies: now, title: { L10n.chatCustomInstructions }, access: .main(
                read: { .string(AgentChatInstructions.load()) },
                write: nil
            )
        ),
        SettingsCatalogEntry(
            id: "agents.autoReviewModel", scope: .app, name: "Auto review model", detail: "Auto review model.",
            location: "Settings → Runtime Environment → Plugins → Auto review", page: .agents, agentTab: .packages, kind: .summary, defaultValue: nil,
            rule: .permission, applies: now, title: { L10n.autoReviewModel }, access: .main(
                read: { .string(AgentAutoReviewSettings.model()) },
                write: nil
            )
        ),
        SettingsCatalogEntry(
            id: "agents.autoReviewTriage", scope: .app, name: "Auto review triage", detail: "Auto review triage.",
            location: "Settings → Runtime Environment → Plugins → Auto review", page: .agents, agentTab: .packages, kind: .summary, defaultValue: nil,
            rule: .permission, applies: now, title: { L10n.autoReviewTriage }, access: .main(
                read: { .bool(AgentAutoReviewSettings.triageEnabled()) },
                write: nil
            )
        ),
        SettingsCatalogEntry(
            id: "agents.fileAccess", scope: .app, name: "Additional file access permissions", detail: "Additional file access permissions.",
            location: "Settings → Runtime Environment", page: .agents, agentTab: .security, kind: .summary, defaultValue: nil,
            rule: .permission, applies: now, title: { L10n.agentFileAccess }, access: .main(
                read: {
                    let grants: [JSONValue] = PiFileAccessSettings.load().grants.map { grant in
                        .object(["path": .string(grant.path), "access": .string(grant.access.rawValue), "directory": .bool(grant.isDirectory)])
                    }
                    return .array(grants)
                },
                write: nil
            )
        ),
        SettingsCatalogEntry(
            id: "agents.workingDirectory", scope: .app, name: "Chat working directory", detail: "Chat working directory.",
            location: "Settings → Runtime Environment", page: .agents, agentTab: .security, kind: .summary, defaultValue: nil,
            rule: .permission, applies: now, title: { L10n.agentWorkingDirectory }, access: .main(
                read: { .string(UserDefaults.standard.string(forKey: PiWorkingDirectory.defaultsKey()) ?? "") },
                write: nil
            )
        ),
        SettingsCatalogEntry(
            id: "agents.environment", scope: .app, name: "Pi environment variables (names and secret flags only)",
            detail: "Pi environment variables (names and secret flags only).",
            location: "Settings → Runtime Environment", page: .agents, kind: .summary, defaultValue: nil,
            rule: .permission, applies: now, title: { L10n.agentEnvironment }, access: .main(
                read: { .array(PiLaunchSettings.load().variables.map { .object(["name": .string($0.name), "secret": .bool($0.isSecret)]) }) },
                write: nil
            )
        ),
        SettingsCatalogEntry(
            id: "agents.managedPi", scope: .app, name: "Use Dahlia managed Pi", detail: "Use Dahlia managed Pi.",
            location: "Settings → Runtime Environment", page: .agents, kind: .summary, defaultValue: nil,
            rule: .sideEffect, applies: now, title: { L10n.useManagedPi }, access: .main(read: { .bool(PiBundle.usesManagedPi()) }, write: nil)
        ),
        SettingsCatalogEntry(
            id: "agents.deliveryMode", scope: .app, name: "Chat follow up behavior", detail: "Chat follow up behavior.",
            location: "Settings → Runtime Environment", page: .agents, kind: .summary, defaultValue: nil,
            rule: .sideEffect, applies: now, title: { L10n.chatFollowUpBehavior }, access: .main(
                read: { .string(AppSettings.shared.chatDeliveryMode.rawValue) },
                write: nil
            )
        ),
        SettingsCatalogEntry(
            id: "agents.continueAfterRestart", scope: .app, name: "Continue chat after restart", detail: "Continue chat after restart.",
            location: "Settings → Runtime Environment", page: .agents, kind: .summary, defaultValue: nil,
            rule: .sideEffect, applies: now, title: { L10n.chatContinueAfterRestart }, access: .main(
                read: { .bool(UserDefaults.standard.object(forKey: AppSettings.chatContinueAfterRestartUserDefaultsKey) as? Bool ?? true) },
                write: nil
            )
        ),
        SettingsCatalogEntry(
            id: "agents.memoryReview", scope: .app, name: "Memory review after conversations", detail: "Memory review after conversations.",
            location: "Settings → Memory", page: .memory, kind: .summary, defaultValue: nil,
            rule: .dataFlow, applies: now, title: { L10n.agentMemoryReviewEnabled }, access: .main(
                read: { .bool(AgentLearningSettings.memoryReviewEnabled(AppAccount.key)) },
                write: nil
            )
        ),
        SettingsCatalogEntry(
            id: "agents.memoryInterval", scope: .app, name: "Memory review interval", detail: "Memory review interval.",
            location: "Settings → Memory", page: .memory, kind: .summary, defaultValue: nil,
            rule: .dataFlow, applies: now, title: { L10n.agentMemory }, access: .main(
                read: { .number(Double(AgentLearningSettings.memoryInterval(AppAccount.key))) },
                write: nil
            )
        ),
        SettingsCatalogEntry(
            id: "agents.memoryModel", scope: .app, name: "Memory review model", detail: "Memory review model.",
            location: "Settings → Memory", page: .memory, kind: .summary, defaultValue: nil,
            rule: .permission, applies: now, title: { L10n.model }, access: .main(
                read: { .string(AgentLearningSettings.reviewModel(AppAccount.key, kind: .memory)) },
                write: nil
            )
        ),
        SettingsCatalogEntry(
            id: "agents.skillReview", scope: .app, name: "Skill review after conversations", detail: "Skill review after conversations.",
            location: "Settings → Skills", page: .skills, kind: .summary, defaultValue: nil,
            rule: .dataFlow, applies: now, title: { L10n.agentSkillReviewEnabled }, access: .main(
                read: { .bool(AgentLearningSettings.skillReviewEnabled(AppAccount.key)) },
                write: nil
            )
        ),
        SettingsCatalogEntry(
            id: "agents.skillInterval", scope: .app, name: "Skill review interval", detail: "Skill review interval.",
            location: "Settings → Skills", page: .skills, kind: .summary, defaultValue: nil,
            rule: .dataFlow, applies: now, title: { L10n.agentSkills }, access: .main(
                read: { .number(Double(AgentLearningSettings.skillInterval(AppAccount.key))) },
                write: nil
            )
        ),
        SettingsCatalogEntry(
            id: "agents.approvalMethod", scope: .app, name: "Current chat approval method",
            detail: "Approval method of this live chat; change it using the chat's approval selector.",
            location: "Chat → Approval method", page: .agents, manualInstructions: "Use the approval selector in this chat.",
            kind: .choice(ChatApprovalMethod.allCases.map(\.rawValue)),
            defaultValue: nil, rule: .permission, applies: now, title: { L10n.chat }, access: .main(read: { .null }, write: nil)
        ),
    ]

}
