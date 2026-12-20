import Foundation

public extension L10n {
    static var agentLearningPreviewLimit: String { String(localized: "settings.agents.learning.previewLimit", bundle: bundle) }
    static var agentMemory: String { String(localized: "settings.agents.learning.agentMemory", bundle: bundle) }
    static var agentMemoryEnabled: String { String(localized: "settings.agents.learning.agentMemoryEnabled", bundle: bundle) }
    static var skillsTabReadOnly: String { String(localized: "settings.skills.skillsTabReadOnly", bundle: bundle) }
    static var agentSkillHistory: String { String(localized: "settings.skills.agentSkillHistory", bundle: bundle) }
    static var agentSkillArchived: String { String(localized: "settings.skills.agentSkillArchived", bundle: bundle) }
    static var agentSkillUnavailable: String { String(localized: "settings.skills.agentSkillUnavailable", bundle: bundle) }
    static var skillsTabManage: String { String(localized: "settings.skills.skillsTabManage", bundle: bundle) }
    static var skillsTabCuration: String { String(localized: "settings.skills.skillsTabCuration", bundle: bundle) }
    static var settingsSkillsIntro: String { String(localized: "settings.skills.settingsSkillsIntro", bundle: bundle) }
    static var settingsMemoryIntro: String { String(localized: "settings.memory.settingsMemoryIntro", bundle: bundle) }
    static var userProfile: String { String(localized: "settings.profile", bundle: bundle) }
    static var settingsProfileIntro: String { String(localized: "settings.profile.intro", bundle: bundle) }
    static var userProfileSource: String { String(localized: "settings.profile.source", bundle: bundle) }
    static var userProfileSourceDahlia: String { String(localized: "settings.profile.source.dahlia", bundle: bundle) }
    static var userProfileSourceFile: String { String(localized: "settings.profile.source.file", bundle: bundle) }
    static var userProfileFile: String { String(localized: "settings.profile.file", bundle: bundle) }
    static var userProfileChooseFile: String { String(localized: "settings.profile.chooseFile", bundle: bundle) }
    static var userProfileHelp: String { String(localized: "settings.profile.help", bundle: bundle) }
    static var userProfileFileHelp: String { String(localized: "settings.profile.fileHelp", bundle: bundle) }
    static var userProfileFileEmpty: String { String(localized: "settings.profile.fileEmpty", bundle: bundle) }
    static var agentSkillOptimizer: String { String(localized: "settings.agents.optimization.agentSkillOptimizer", bundle: bundle) }
    static var agentSkillReviewSection: String { String(localized: "settings.agents.optimization.agentSkillReviewSection", bundle: bundle) }
    static var agentCuratorEnabled: String { String(localized: "settings.agents.optimization.agentCuratorEnabled", bundle: bundle) }
    static var agentLegacyReviewRuns: String { String(localized: "settings.agents.optimization.agentLegacyReviewRuns", bundle: bundle) }
    static var agentReviewRuns: String { String(localized: "settings.agents.optimization.agentReviewRuns", bundle: bundle) }
    static var agentCuratorRuns: String { String(localized: "settings.agents.optimization.agentCuratorRuns", bundle: bundle) }
    static var agentOptimizerRuns: String { String(localized: "settings.agents.optimization.agentOptimizerRuns", bundle: bundle) }
    static var agentSkillActions: String { String(localized: "settings.agents.optimization.agentSkillActions", bundle: bundle) }
    static var agentSkillStartCuration: String { String(localized: "settings.agents.optimization.agentSkillStartCuration", bundle: bundle) }
    static var agentSkillStopCuration: String { String(localized: "settings.agents.optimization.agentSkillStopCuration", bundle: bundle) }
    static var agentSkillDeleteHelp: String { String(localized: "settings.agents.optimization.agentSkillDeleteHelp", bundle: bundle) }
    static func agentSkillDeleteConfirm(_ name: String) -> String {
        String(format: String(localized: "settings.agents.optimization.agentSkillDeleteConfirm", bundle: bundle), name)
    }

    static var agentOptimizerSkill: String { String(localized: "settings.agents.optimization.agentOptimizerSkill", bundle: bundle) }
    static var agentOptimizerNoSkills: String { String(localized: "settings.agents.optimization.agentOptimizerNoSkills", bundle: bundle) }
    static var agentOptimizerHelp: String { String(localized: "settings.agents.optimization.agentOptimizerHelp", bundle: bundle) }
    static var agentOptimizerStart: String { String(localized: "settings.agents.optimization.agentOptimizerStart", bundle: bundle) }
    static var agentReviewInterval: String { String(localized: "settings.agents.optimization.agentReviewInterval", bundle: bundle) }
    static var agentReviewModel: String { String(localized: "settings.agents.optimization.agentReviewModel", bundle: bundle) }
    static var agentReviewModelSelect: String { String(localized: "settings.agents.optimization.agentReviewModelSelect", bundle: bundle) }
    static var agentReviewModelHelp: String { String(localized: "settings.agents.optimization.agentReviewModelHelp", bundle: bundle) }
    static var agentReviewEffort: String { String(localized: "settings.agents.optimization.agentReviewEffort", bundle: bundle) }

    static func agentSkillReviewEvery(_ count: Int) -> String {
        String(format: String(localized: "settings.agents.optimization.agentSkillReviewEvery", bundle: bundle), locale: .current, count)
    }

    static func agentOptimizerPrompt(_ name: String) -> String {
        String(format: String(localized: "settings.agents.optimization.agentOptimizerPrompt", bundle: bundle), name)
    }

    static func agentOptimizerProposed(_ name: String) -> String {
        String(format: String(localized: "settings.agents.optimization.agentOptimizerProposed", bundle: bundle), name)
    }

    static func agentOptimizerNoImprovement(_ name: String) -> String {
        String(format: String(localized: "settings.agents.optimization.agentOptimizerNoImprovement", bundle: bundle), name)
    }

    static func agentOptimizerScores(baseline: Double, evolved: Double) -> String {
        String(format: String(localized: "settings.agents.optimization.agentOptimizerScores", bundle: bundle), locale: .current, baseline, evolved)
    }

    static var agentSkillCurator: String { String(localized: "settings.agents.optimization.agentSkillCurator", bundle: bundle) }
    static var agentSkillCuratorHelp: String { String(localized: "settings.agents.optimization.agentSkillCuratorHelp", bundle: bundle) }
    static var agentCuratorInterval: String { String(localized: "settings.agents.optimization.agentCuratorInterval", bundle: bundle) }
    static var agentCuratorArchiveAfter: String { String(localized: "settings.agents.optimization.agentCuratorArchiveAfter", bundle: bundle) }
    static var agentCuratorModel: String { String(localized: "settings.agents.optimization.agentCuratorModel", bundle: bundle) }
    static var agentCuratorModelAuto: String { String(localized: "settings.agents.optimization.agentCuratorModelAuto", bundle: bundle) }
    static var agentCuratorModelHelp: String { String(localized: "settings.agents.optimization.agentCuratorModelHelp", bundle: bundle) }
    static var agentCuratorEffort: String { String(localized: "settings.agents.optimization.agentCuratorEffort", bundle: bundle) }
    static var agentCuratorEffortDefault: String { String(localized: "settings.agents.optimization.agentCuratorEffortDefault", bundle: bundle)
    }

    static var agentCuratorEffortHelp: String { String(localized: "settings.agents.optimization.agentCuratorEffortHelp", bundle: bundle) }
    static var agentCuratorConsolidate: String { String(localized: "settings.agents.optimization.agentCuratorConsolidate", bundle: bundle) }
    static var agentCuratorConsolidateHelp: String { String(
        localized: "settings.agents.optimization.agentCuratorConsolidateHelp",
        bundle: bundle
    ) }
    static var agentSkillReviewEnabled: String { String(localized: "settings.agents.optimization.agentSkillReviewEnabled", bundle: bundle) }
    static var agentMemoryReviewEnabled: String { String(localized: "settings.agents.optimization.agentMemoryReviewEnabled", bundle: bundle) }
    static var agentMemoryReviewHelp: String { String(localized: "settings.agents.optimization.agentMemoryReviewHelp", bundle: bundle) }
    static var agentArchivedSkills: String { String(localized: "settings.agents.optimization.agentArchivedSkills", bundle: bundle) }
    static var agentSkillRestore: String { String(localized: "settings.agents.optimization.agentSkillRestore", bundle: bundle) }
    static var agentSystemRunsMore: String { String(localized: "settings.agents.optimization.agentSystemRunsMore", bundle: bundle) }
    static var agentSystemRunsReport: String { String(localized: "settings.agents.optimization.agentSystemRunsReport", bundle: bundle) }
    static var agentSystemTaskCurator: String { String(localized: "settings.agents.optimization.agentSystemTaskCurator", bundle: bundle) }
    static var agentSystemTaskReview: String { String(localized: "settings.agents.optimization.agentSystemTaskReview", bundle: bundle) }
    static var agentSystemRunCompleted: String { String(localized: "settings.agents.optimization.agentSystemRunCompleted", bundle: bundle) }
    static var agentSystemRunFailed: String { String(localized: "settings.agents.optimization.agentSystemRunFailed", bundle: bundle) }
    static var agentSystemRunInterrupted: String { String(localized: "settings.agents.optimization.agentSystemRunInterrupted", bundle: bundle)
    }

    static var agentSystemRunCancelled: String { String(localized: "settings.agents.optimization.agentSystemRunCancelled", bundle: bundle) }
    static var agentSystemRunSeeded: String { String(localized: "settings.agents.optimization.agentSystemRunSeeded", bundle: bundle) }
    static var agentSystemRunRunning: String { String(localized: "settings.agents.optimization.agentSystemRunRunning", bundle: bundle) }
    static var agentCuratorSeeded: String { String(localized: "settings.agents.optimization.agentCuratorSeeded", bundle: bundle) }
    static var agentCuratorConsolidationOff: String { String(
        localized: "settings.agents.optimization.agentCuratorConsolidationOff",
        bundle: bundle
    ) }
    static var agentCuratorNoCandidates: String { String(localized: "settings.agents.optimization.agentCuratorNoCandidates", bundle: bundle) }
    static var agentCuratorNoChange: String { String(localized: "settings.agents.optimization.agentCuratorNoChange", bundle: bundle) }
    static var agentSkillPin: String { String(localized: "settings.agents.optimization.agentSkillPin", bundle: bundle) }
    static var agentSkillPinHelp: String { String(localized: "settings.agents.optimization.agentSkillPinHelp", bundle: bundle) }
    static var agentSkillProvenanceBundled: String { String(localized: "settings.agents.optimization.agentSkillProvenanceBundled", bundle: bundle) }
    static var agentSkillProvenancePackage: String { String(
        localized: "settings.agents.optimization.agentSkillProvenancePackage",
        bundle: bundle
    ) }
    static var agentSkillProvenanceUser: String { String(localized: "settings.agents.optimization.agentSkillProvenanceUser", bundle: bundle) }
    static var agentSkillProvenanceCurated: String { String(
        localized: "settings.agents.optimization.agentSkillProvenanceCurated",
        bundle: bundle
    ) }
    static var agentSkillProvenanceStale: String { String(localized: "settings.agents.optimization.agentSkillProvenanceStale", bundle: bundle)
    }

    static var agentReviewKindMemory: String { String(localized: "settings.agents.optimization.agentReviewKindMemory", bundle: bundle) }
    static var agentReviewKindSkill: String { String(localized: "settings.agents.optimization.agentReviewKindSkill", bundle: bundle) }
    static var agentReviewKindCombined: String { String(localized: "settings.agents.optimization.agentReviewKindCombined", bundle: bundle) }
    static func agentCuratorIntervalDays(_ days: Int) -> String {
        String(format: String(localized: "settings.agents.optimization.agentCuratorIntervalDays", bundle: bundle), locale: .current, days)
    }

    static func agentCuratorDays(_ days: Int) -> String {
        String(format: String(localized: "settings.agents.optimization.agentCuratorDays", bundle: bundle), locale: .current, days)
    }

    static func agentCuratorAutoSummary(archived: Int, stale: Int, reactivated: Int) -> String {
        String(
            format: String(localized: "settings.agents.optimization.agentCuratorAutoSummary", bundle: bundle),
            locale: .current,
            archived,
            stale,
            reactivated
        )
    }

    static func agentSystemRunReviewSummary(kind: String, changes: Int) -> String {
        let label = kind == "memory" ? agentReviewKindMemory : kind == "skill" ? agentReviewKindSkill : agentReviewKindCombined
        return String(
            format: String(localized: "settings.agents.optimization.agentSystemRunReviewSummary", bundle: bundle),
            locale: .current,
            label,
            changes
        )
    }

    static var agentAlwaysOnHelp: String { String(localized: "settings.agents.alwaysOn.help", bundle: bundle) }
    static var agentAlwaysOnSources: String { String(localized: "settings.agents.alwaysOn.sources", bundle: bundle) }
    static var agentAlwaysOnNoServers: String { String(localized: "settings.agents.alwaysOn.noServers", bundle: bundle) }
    static var agentAlwaysOnEditSource: String { String(localized: "settings.agents.alwaysOn.editSource", bundle: bundle) }
    static var agentAlwaysOnAddSource: String { String(localized: "settings.agents.alwaysOn.addSource", bundle: bundle) }
    static var agentAlwaysOnChooseSource: String { String(localized: "settings.agents.alwaysOn.chooseSource", bundle: bundle) }
    static var agentAlwaysOnInstructionsHelp: String { String(localized: "settings.agents.alwaysOn.instructionsHelp", bundle: bundle) }
    static var agentAlwaysOnAdvanced: String { String(localized: "settings.agents.alwaysOn.advanced", bundle: bundle) }
    static var agentAlwaysOnDeleteSource: String { String(localized: "settings.agents.alwaysOn.deleteSource", bundle: bundle) }
    static var agentAlwaysOnDeleteSourceMessage: String { String(localized: "settings.agents.alwaysOn.deleteSourceMessage", bundle: bundle) }
    static var agentAlwaysOnServer: String { String(localized: "settings.agents.alwaysOn.server", bundle: bundle) }
    static var agentAlwaysOnMail: String { String(localized: "settings.agents.alwaysOn.mail", bundle: bundle) }
    static var agentAlwaysOnConnectionUnavailable: String { String(localized: "settings.agents.alwaysOn.connectionUnavailable", bundle: bundle) }
    static var agentAlwaysOnInstructions: String { String(localized: "settings.agents.alwaysOn.instructions", bundle: bundle) }
    static var agentAlwaysOnInstructionsPlaceholder: String { String(
        localized: "settings.agents.alwaysOn.instructionsPlaceholder",
        bundle: bundle
    ) }
    static var agentAlwaysOnInterval: String { String(localized: "settings.agents.alwaysOn.interval", bundle: bundle) }
    static func agentAlwaysOnIntervalMinutes(_ value: Int) -> String {
        String(format: String(localized: "settings.agents.alwaysOn.intervalMinutes", bundle: bundle), locale: .current, value)
    }

    static var agentMeetingStart: String { String(localized: "settings.agents.meeting.start", bundle: bundle) }
    static var agentMeetingEnd: String { String(localized: "settings.agents.meeting.end", bundle: bundle) }
    static var agentMeetingHelp: String { String(localized: "settings.agents.meeting.help", bundle: bundle) }
    static var agentMeetingChooseEvent: String { String(localized: "settings.agents.meeting.chooseEvent", bundle: bundle) }
    static func agentCalendarBeforeHours(_ hours: Double) -> String {
        String(
            format: String(localized: "settings.agents.calendar.beforeHours", bundle: bundle),
            hours.formatted(.number.locale(Locale(identifier: languageCode)))
        )
    }

    static var agentCalendarSource: String { String(localized: "settings.agents.calendar.source", bundle: bundle) }
    static var agentCalendarDaily: String { String(localized: "settings.agents.calendar.daily", bundle: bundle) }
    static var agentCalendarDailyTime: String { String(localized: "settings.agents.calendar.dailyTime", bundle: bundle) }
    static var agentCalendarBeforeMeeting: String { String(localized: "settings.agents.calendar.beforeMeeting", bundle: bundle) }
    static var agentCalendarLeadHours: String { String(localized: "settings.agents.calendar.leadHours", bundle: bundle) }
    static var agentCalendarScheduleHelp: String { String(localized: "settings.agents.calendar.scheduleHelp", bundle: bundle) }
    static var agentCalendarInvalidSchedule: String { String(localized: "settings.agents.calendar.invalidSchedule", bundle: bundle) }
    static var agentCalendarAgendaNote: String { String(localized: "settings.agents.calendar.agendaNote", bundle: bundle) }
    static var agentCalendarPartialAgendaNote: String { String(localized: "settings.agents.calendar.partialAgendaNote", bundle: bundle) }
    static func agentCalendarMeetingNote(_ title: String) -> String {
        String(format: String(localized: "settings.agents.calendar.meetingNote", bundle: bundle), title)
    }

    static var agentAlwaysOnNotes: String { String(localized: "settings.agents.alwaysOn.notes", bundle: bundle) }
    static var agentAlwaysOnNotesPlaceholder: String { String(localized: "settings.agents.alwaysOn.notesPlaceholder", bundle: bundle) }
    static var agentMailAddressedOnly: String { String(localized: "settings.agents.mail.addressedOnly", bundle: bundle) }
    static var agentMailAddressedOnlyHelp: String { String(localized: "settings.agents.mail.addressedOnlyHelp", bundle: bundle) }
    static var agentMailAllowedDomains: String { String(localized: "settings.agents.mail.allowedDomains", bundle: bundle) }
    static var agentMailAllowedDomainsPlaceholder: String { String(localized: "settings.agents.mail.allowedDomainsPlaceholder", bundle: bundle) }
    static var agentMailSendersHelp: String { String(localized: "settings.agents.mail.sendersHelp", bundle: bundle) }
    static var agentSlackScope: String { String(localized: "settings.agents.slack.scope", bundle: bundle) }
    static var agentSlackScopeMentions: String { String(localized: "settings.agents.slack.scopeMentions", bundle: bundle) }
    static var agentSlackScopeJoined: String { String(localized: "settings.agents.slack.scopeJoined", bundle: bundle) }
    static var agentSlackScopeAll: String { String(localized: "settings.agents.slack.scopeAll", bundle: bundle) }
    static var agentSlackIncludeChannels: String { String(localized: "settings.agents.slack.includeChannels", bundle: bundle) }
    static var agentSlackExcludeChannels: String { String(localized: "settings.agents.slack.excludeChannels", bundle: bundle) }
    static var agentSlackChannelsPlaceholder: String { String(localized: "settings.agents.slack.channelsPlaceholder", bundle: bundle) }
    static var agentSlackChannelsHelp: String { String(localized: "settings.agents.slack.channelsHelp", bundle: bundle) }
    static var agentSlackAllNeedsChannels: String { String(localized: "settings.agents.slack.allNeedsChannels", bundle: bundle) }
    static var agentCalendarWeekly: String { String(localized: "settings.agents.calendar.weekly", bundle: bundle) }
    static var agentCalendarWeekday: String { String(localized: "settings.agents.calendar.weekday", bundle: bundle) }
    static var agentCalendarAcceptedOnly: String { String(localized: "settings.agents.calendar.acceptedOnly", bundle: bundle) }
    static var agentCalendarAcceptedOnlyHelp: String { String(localized: "settings.agents.calendar.acceptedOnlyHelp", bundle: bundle) }
    static func agentCalendarDailyAgenda(_ count: Int) -> String {
        String(format: String(localized: "settings.agents.calendar.dailyAgenda", bundle: bundle), count)
    }

    static func agentCalendarWeeklyAgenda(_ count: Int) -> String {
        String(format: String(localized: "settings.agents.calendar.weeklyAgenda", bundle: bundle), count)
    }

    static func agentCalendarAgendaMore(_ count: Int) -> String {
        String(format: String(localized: "settings.agents.calendar.agendaMore", bundle: bundle), count)
    }

    static var agentCalendarAllDay: String { String(localized: "settings.agents.calendar.allDay", bundle: bundle) }
    static var agentCalendarAcceptedOnlyNote: String { String(localized: "settings.agents.calendar.acceptedOnlyNote", bundle: bundle) }
    static var agentSourcePromptPreview: String { String(localized: "settings.agents.alwaysOn.promptPreview", bundle: bundle) }
    static var agentSourcePromptSince: String { String(localized: "settings.agents.alwaysOn.promptSince", bundle: bundle) }

    static func agentAlwaysOnCounts(read: Int, recorded: Int) -> String {
        String(format: String(localized: "settings.agents.alwaysOn.counts", bundle: bundle), read, recorded)
    }

    static var agentAlwaysOnAllowedSenders: String { String(localized: "settings.agents.alwaysOn.allowedSenders", bundle: bundle) }
    static var agentAlwaysOnAllowedSendersPlaceholder: String {
        String(localized: "settings.agents.alwaysOn.allowedSendersPlaceholder", bundle: bundle)
    }

    static var agentAlwaysOnRequired: String { String(localized: "settings.agents.alwaysOn.required", bundle: bundle) }
    static func agentAlwaysOnLastIntake(_ value: String) -> String {
        String(format: String(localized: "settings.agents.alwaysOn.lastIntake", bundle: bundle), locale: .current, value)
    }

    static var agentAlwaysOnNeverRead: String { String(localized: "settings.agents.alwaysOn.neverRead", bundle: bundle) }
    static var agentAlwaysOnGapDismiss: String { String(localized: "settings.agents.alwaysOn.gapDismiss", bundle: bundle) }
    static var agentAlwaysOnGap: String { String(localized: "settings.agents.alwaysOn.gap", bundle: bundle) }
    static var agentAlwaysOnEvents: String { String(localized: "settings.agents.alwaysOn.events", bundle: bundle) }
    static var agentAlwaysOnEventsEmpty: String { String(localized: "settings.agents.alwaysOn.eventsEmpty", bundle: bundle) }
    static var agentAlwaysOnEventIgnored: String { String(localized: "settings.agents.alwaysOn.eventIgnored", bundle: bundle) }
    static var agentAlwaysOnEventUnassigned: String { String(localized: "settings.agents.alwaysOn.eventUnassigned", bundle: bundle) }
    static var agentAlwaysOnEventAssigned: String { String(localized: "settings.agents.alwaysOn.eventAssigned", bundle: bundle) }
    static var agentAlwaysOnEventDelivered: String { String(localized: "settings.agents.alwaysOn.eventDelivered", bundle: bundle) }
    static var agentAlwaysOnEventProcessed: String { String(localized: "settings.agents.alwaysOn.eventProcessed", bundle: bundle) }

    static var agentBotInbox: String { String(localized: "settings.agents.alwaysOn.botInbox", bundle: bundle) }
    static var agentBotInboxEmpty: String { String(localized: "settings.agents.alwaysOn.botInboxEmpty", bundle: bundle) }
    static var agentBotKindQuestion: String { String(localized: "settings.agents.alwaysOn.botKindQuestion", bundle: bundle) }
    static var agentBotKindReport: String { String(localized: "settings.agents.alwaysOn.botKindReport", bundle: bundle) }
    static var agentBotKindSuggestion: String { String(localized: "settings.agents.alwaysOn.botKindSuggestion", bundle: bundle) }
    static var agentBotRecommended: String { String(localized: "settings.agents.alwaysOn.botRecommended", bundle: bundle) }
    static var agentBotAnswer: String { String(localized: "settings.agents.alwaysOn.botAnswer", bundle: bundle) }
    static var agentBotAnswerPlaceholder: String { String(localized: "settings.agents.alwaysOn.botAnswerPlaceholder", bundle: bundle) }
    static var agentBotAnswerSend: String { String(localized: "settings.agents.alwaysOn.botAnswerSend", bundle: bundle) }
    static var agentBotDismiss: String { String(localized: "settings.agents.alwaysOn.botDismiss", bundle: bundle) }
    static var agentBotAccept: String { String(localized: "settings.agents.alwaysOn.botAccept", bundle: bundle) }
    static var agentBotAccepted: String { String(localized: "settings.agents.alwaysOn.botAccepted", bundle: bundle) }
    static var agentBotSeen: String { String(localized: "settings.agents.alwaysOn.botSeen", bundle: bundle) }
    static var agentBotGuidancePlaceholder: String { String(localized: "settings.agents.alwaysOn.botGuidancePlaceholder", bundle: bundle) }
    static var agentBotWorkers: String { String(localized: "settings.agents.alwaysOn.botWorkers", bundle: bundle) }
    static var agentBotEffort: String { String(localized: "settings.agents.alwaysOn.botEffort", bundle: bundle) }
    static var agentBotIntakeModel: String { String(localized: "settings.agents.alwaysOn.botIntakeModel", bundle: bundle) }
    static var agentBotIntakeModelHelp: String { String(localized: "settings.agents.alwaysOn.botIntakeModelHelp", bundle: bundle) }
    static var agentBotUnattendedModel: String { String(localized: "settings.agents.alwaysOn.botUnattendedModel", bundle: bundle) }
    static var agentBotUnattendedModelHelp: String { String(localized: "settings.agents.alwaysOn.botUnattendedModelHelp", bundle: bundle) }
    static var agentBotSmartRouting: String { String(localized: "settings.agents.alwaysOn.botSmartRouting", bundle: bundle) }
    static var agentBotSmartRoutingHelp: String { String(localized: "settings.agents.alwaysOn.botSmartRoutingHelp", bundle: bundle) }
    static var agentBotWorkerApproval: String { String(localized: "settings.agents.alwaysOn.botWorkerApproval", bundle: bundle) }
    static var agentBotWorkerApprovalHelp: String { String(localized: "settings.agents.alwaysOn.botWorkerApprovalHelp", bundle: bundle) }
    static var agentBotModelDefault: String { String(localized: "settings.agents.alwaysOn.botModelDefault", bundle: bundle) }
    static var agentBotModelConversation: String { String(localized: "settings.agents.alwaysOn.botModelConversation", bundle: bundle) }
    static var agentBotSoul: String { String(localized: "settings.agents.alwaysOn.botSoul", bundle: bundle) }

    static var agentBotOpenThread: String { String(localized: "settings.agents.alwaysOn.openThread", bundle: bundle) }
    static var agentOpenIntakeThread: String { String(localized: "settings.agents.alwaysOn.openIntakeThread", bundle: bundle) }
    static var agentBotFinishTask: String { String(localized: "bots.finishTask", bundle: bundle) }
    static var agentBots: String { String(localized: "bots.section", bundle: bundle) }
    static var agentNew: String { String(localized: "bots.new", bundle: bundle) }
    static var agentEdit: String { String(localized: "bots.edit", bundle: bundle) }
    static var agentDelete: String { String(localized: "bots.delete", bundle: bundle) }
    static var agentWorkersBusy: String { String(localized: "bots.workersBusy", bundle: bundle) }
    static var agentWorkerScope: String { String(localized: "bots.workerScope", bundle: bundle) }
    static func agentDeleteConfirmation(_ name: String) -> String {
        String(format: String(localized: "bots.deleteConfirmation", bundle: bundle), locale: .current, name)
    }

    static var agentDeleteMessage: String { String(localized: "bots.deleteMessage", bundle: bundle) }
    static var agentTrashHome: String { String(localized: "bots.trashHome", bundle: bundle) }
    static var agentTrashHomeHelp: String { String(localized: "bots.trashHomeHelp", bundle: bundle) }
    static var agentHomeRestoreFailed: String { String(localized: "bots.homeRestoreFailed", bundle: bundle) }
    static var agentEmptyTitle: String { String(localized: "bots.emptyTitle", bundle: bundle) }
    static var agentName: String { String(localized: "bots.name", bundle: bundle) }
    static var agentSoulPlaceholder: String { String(localized: "bots.soulPlaceholder", bundle: bundle) }
    static var agentTemplates: String { String(localized: "bots.templates", bundle: bundle) }
    static var agentTemplateGallery: String { String(localized: "bots.templateGallery", bundle: bundle) }
    static var agentTemplateBlank: String { String(localized: "bots.templateBlank", bundle: bundle) }
    static var agentTemplateUse: String { String(localized: "bots.templateUse", bundle: bundle) }
    static var agentTemplateSupervisorSummary: String { String(localized: "bots.template.supervisor.summary", bundle: bundle) }
    static var agentTemplateMeetingPrepSummary: String { String(localized: "bots.template.meetingPrep.summary", bundle: bundle) }
    static var agentTemplateMeetingFollowUpSummary: String { String(localized: "bots.template.meetingFollowUp.summary", bundle: bundle) }
    static var agentTemplateAccountAnalystSummary: String { String(localized: "bots.template.accountAnalyst.summary", bundle: bundle) }
    static var agentTemplateActionItemTrackerSummary: String { String(localized: "bots.template.actionItemTracker.summary", bundle: bundle) }
    static var agentWorkerTools: String { String(localized: "bots.workerTools", bundle: bundle) }
    static var agentWorkerToolsAllowed: String { String(localized: "bots.workerTools.allowed", bundle: bundle) }
    static var agentWorkerToolsAllowedHelp: String { String(localized: "bots.workerTools.allowedHelp", bundle: bundle) }
    static var agentWorkerToolsDeniedSettings: String { String(localized: "bots.workerTools.deniedSettings", bundle: bundle) }
    static var agentWorkerToolsPatterns: String { String(localized: "bots.workerTools.patterns", bundle: bundle) }
    static var agentWorkerToolsAllAllowed: String { String(localized: "bots.workerTools.allAllowed", bundle: bundle) }
    static var agentWorkerToolsHelp: String { String(localized: "bots.workerTools.help", bundle: bundle) }
    static var agentWorkerToolFiles: String { String(localized: "bots.workerTool.files", bundle: bundle) }
    static var agentWorkerToolCommands: String { String(localized: "bots.workerTool.commands", bundle: bundle) }
    static var agentWorkerToolWeb: String { String(localized: "bots.workerTool.web", bundle: bundle) }
    static var agentWorkerToolDahlia: String { String(localized: "bots.workerTool.dahlia", bundle: bundle) }
    static func agentWorkerToolsDenied(_ tools: String) -> String {
        String(format: String(localized: "bots.workerTools.denied", bundle: bundle), locale: .current, tools)
    }

    static var agentCreate: String { String(localized: "bots.create", bundle: bundle) }
    static var agentChangeAvatar: String { String(localized: "bots.changeAvatar", bundle: bundle) }
    static var agentAvatarPrevious: String { String(localized: "bots.avatarPrevious", bundle: bundle) }
    static var agentAvatarNext: String { String(localized: "bots.avatarNext", bundle: bundle) }
    static var agentNameInvalid: String { String(localized: "bots.nameInvalid", bundle: bundle) }
    static var agentBotIdle: String { String(localized: "bots.idle", bundle: bundle) }
    static func agentBotNeedsAttention(_ count: Int) -> String {
        String(format: String(localized: "bots.needsAttention", bundle: bundle), locale: .current, count)
    }

    static var agentBotCreated: String { String(localized: "bots.created", bundle: bundle) }
    static func agentBotNotice(_ count: Int) -> String {
        String(format: String(localized: "bots.notice", bundle: bundle), locale: .current, count)
    }

    static var agentBotRetiredReadOnly: String { String(localized: "bots.retiredReadOnly", bundle: bundle) }
    static var agentBotShowPanel: String { String(localized: "bots.showPanel", bundle: bundle) }
    static var agentBotHidePanel: String { String(localized: "bots.hidePanel", bundle: bundle) }
    static var agentBotTasks: String { String(localized: "bots.tasks", bundle: bundle) }
    static var agentBotTasksEmpty: String { String(localized: "bots.tasksEmpty", bundle: bundle) }
    static var agentBotTasksFinished: String { String(localized: "bots.tasksFinished", bundle: bundle) }
    static func agentBotTaskStatus(_ status: String) -> String {
        switch status {
        case "done": String(localized: "bots.taskDone", bundle: bundle)
        case "dismissed": String(localized: "bots.taskDismissed", bundle: bundle)
        default: String(localized: "bots.taskActive", bundle: bundle)
        }
    }
}
