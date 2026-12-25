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
| `appearance.theme` | Appearance | Settings → Appearance → General | system, light, dark | system | yes | Now. |
| `appearance.colorTheme` | Theme (Rose = chat) | Settings → Appearance → General | dahlia, chat, grove, ocean, ember, iris | dahlia | yes | Now. |
| `appearance.language` | App language | Settings → Appearance → General | system, ja, en | system | yes | Now. |
| `appearance.textSize` | Text size | Settings → Appearance → General | 12, 13, 14, 15, 16, 17, 18 | 14 | yes | Now. |
| `appearance.chatWidth` | Chat width | Settings → Appearance → General | comfortable, wide, full | comfortable | yes | Now. |
| `appearance.mainWidth` | Meeting and page width | Settings → Appearance → General | comfortable, wide, full | wide | yes | Now. |
| `appearance.menuBar.todayEvents` | Show today's events in the menu bar | Settings → Appearance → Menu Bar | true, false | true | yes | Now. |
| `appearance.menuBar.eventTitle` | Show the next event's title in the menu bar | Settings → Appearance → Menu Bar | true, false | true | yes | Now. |
| `appearance.menuBar.countdown` | Show the time until the next event in the menu bar | Settings → Appearance → Menu Bar | true, false | true | yes | Now. |
| `calendar.allDay` | Include all-day events | Settings → Calendar → Event Display | true, false | false | yes | Now. |
| `calendar.withoutOtherAttendees` | Include events without other attendees | Settings → Calendar → Event Display | true, false | true | yes | Now. |
| `calendar.withoutMeetingURL` | Include events without a meeting URL | Settings → Calendar → Event Display | true, false | true | yes | Now. |
| `calendar.unconfirmed` | Include unconfirmed events | Settings → Calendar → Event Display | true, false | false | yes | Now. |
| `calendar.declined` | Include declined events | Settings → Calendar → Event Display | true, false | false | yes | Now. |
| `calendar.outOfOffice` | Include out-of-office events | Settings → Calendar → Event Display | true, false | false | yes | Now. |
| `meetingLinks.default` | Open meeting links with | Settings → Meeting Links | system, application:<bundle ID> | system | yes | Now. |
| `meetingLinks.googleMeet` | Open googleMeet links with | Settings → Meeting Links → Service Overrides | inherit, system, application:<bundle ID> | inherit | yes | Now. |
| `meetingLinks.zoom` | Open zoom links with | Settings → Meeting Links → Service Overrides | inherit, system, application:<bundle ID> | inherit | yes | Now. |
| `meetingLinks.teams` | Open teams links with | Settings → Meeting Links → Service Overrides | inherit, system, application:<bundle ID> | inherit | yes | Now. |
| `meetingLinks.slack` | Open slack links with | Settings → Meeting Links → Service Overrides | inherit, system, application:<bundle ID> | inherit | yes | Now. |
| `summary.style` | Summary style | Settings → Recording & Transcription → Summary | concise, standard, detailed, eventSummary, eventTimeline | detailed | yes | From the next summary or image analysis. |
| `summary.model` | Summary model | Settings → Recording & Transcription → Summary | a model this Mac can use | gpt-5.6-luna | yes | From the next summary or image analysis. |
| `summary.reasoningEffort` | Summary reasoning effort | Settings → Recording & Transcription → Summary | an effort of the selected model | high | yes | From the next summary or image analysis. |
| `summary.fallbackModel` | Summary fallback model | Settings → Recording & Transcription → Summary | "" (none), or a model other than `summary.model` | (default) | yes | From the next summary or image analysis. |
| `summary.imageModel` | Image analysis model | Settings → Recording & Transcription → Image Analysis | a model that reads images | — | yes | From the next summary or image analysis. |
| `summary.imageFallbackModel` | Image analysis fallback model | Settings → Recording & Transcription → Image Analysis | "" (none), or a model that reads images other than `summary.imageModel` | (default) | yes | From the next summary or image analysis. |
| `workspace.outputLanguage` | Summary output language | Settings → Workspace | ja, en, zh, ko, fr, de, es | ja | yes | From the next summary or image analysis. |
| `agent.language` | Agent language | New agent or the agent's panel → Settings | "" (default), japanese, english, chinese, korean, french, german, spanish | (default) | yes | From the agent's next turn. |
| `agent.intakeModel` | Agent MCP intake model | The agent's panel → Settings | a model this Mac can use | (default) | yes | From the agent's next turn. |
| `agent.intakeEffort` | Agent MCP intake reasoning effort | The agent's panel → Settings | an effort of the selected model | (default) | yes | From the agent's next turn. |
| `agent.unattendedModel` | Agent unattended model | The agent's panel → Settings | a model this Mac can use | (default) | yes | From the agent's next turn. |
| `agent.unattendedEffort` | Agent unattended reasoning effort | The agent's panel → Settings | an effort of the selected model | (default) | yes | From the agent's next turn. |
| `meetings.liveCanvas` | Update Canvas | Recording panel → Live | true, false | false | no: Changing it starts other work (files, sync, or network), so the user changes it in Settings. | Now. |
| `general.audioRetention` | Recording audio retention | Settings → General | 0, 1, 3, 7, 14 | — | no: A change can lose data that writing the old value back does not restore. | Now. |
| `meetings.transcriptionLanguage` | Transcription language | Settings → Recording & Transcription → Transcription | see Settings | — | no: It changes how recordings are captured or transcribed. | Now. |
| `meetings.automaticLanguageDetection` | Detect the transcription language | Settings → Recording & Transcription → Transcription | true, false | — | no: It changes how recordings are captured or transcribed. | Now. |
| `meetings.liveSubtitles` | Live subtitles | Settings → Recording & Transcription → Live Transcription | true, false | — | no: It changes how recordings are captured or transcribed. | Now. |
| `meetings.meetingDetection` | Meeting detection | Settings → General → Notifications | true, false | — | no: It changes how recordings are captured or transcribed. | Now. |
| `meetings.automaticStop` | Stop recording when the meeting ends | Settings → Recording & Transcription → Transcription | true, false | — | no: It changes how recordings are captured or transcribed. | Now. |
| `summary.afterTranscription` | Summarize after transcription | Meeting → Transcribe → Options | true, false | — | no: It changes where data goes, what is kept, or what is billed. | Now. |
| `summary.imageAnalysis` | Image analysis | Settings → Recording & Transcription → Image Analysis | true, false | — | no: It changes where data goes, what is kept, or what is billed. | Now. |
| `workspace.processingLocation` | Processing location | Desktop processing location | local, remote | — | no: It changes where data goes, what is kept, or what is billed. | Now. |
| `calendar.sources` | Calendar source kinds | Settings → Calendar | see Settings | — | no: It changes where data goes, what is kept, or what is billed. | Now. |
| `backups.destination` | Backup destination | Settings → Backups | see Settings | — | no: It changes where data goes, what is kept, or what is billed. | Now. |
| `agents.memory` | Memory | Settings → Memory | true, false | — | no: It changes where data goes, what is kept, or what is billed. | Now. |
| `agents.webSearch` | Web search | Settings → Runtime Environment → Plugins | see Settings | — | no: It controls what AI may do, or holds a secret. | Now. |
| `meetings.echoCancellation` | Echo cancellation | Settings → General | see Settings | — | no: It changes how recordings are captured or transcribed. | Now. |
| `meetings.stallTimeout` | Transcription stall timeout | Settings → General | see Settings | — | no: It changes how recordings are captured or transcribed. | Now. |
| `meetings.liveSubtitleLanguage` | Live subtitle language | Settings → Recording & Transcription → Live Transcription | see Settings | — | no: It changes how recordings are captured or transcribed. | Now. |
| `meetings.subtitleTranslation` | Subtitle translation | Settings → Recording & Transcription → Live Transcription | see Settings | — | no: It changes how recordings are captured or transcribed. | Now. |
| `meetings.subtitleTranslationLanguage` | Subtitle translation target language | Settings → Recording & Transcription → Live Transcription | see Settings | — | no: It changes how recordings are captured or transcribed. | Now. |
| `meetings.subtitleSource` | Live subtitle source | Settings → Recording & Transcription → Live Transcription | see Settings | — | no: It changes how recordings are captured or transcribed. | Now. |
| `meetings.subtitleSegments` | Live subtitle segment count | Settings → Recording & Transcription → Live Transcription | see Settings | — | no: It changes how recordings are captured or transcribed. | Now. |
| `meetings.screenshotInterval` | Screenshot interval seconds | Settings → Recording & Transcription → Screenshots | see Settings | — | no: It changes how recordings are captured or transcribed. | Now. |
| `meetings.adaptiveScreenshots` | Adaptive screenshot interval | Settings → Recording & Transcription → Screenshots | see Settings | — | no: It changes how recordings are captured or transcribed. | Now. |
| `meetings.screenshotThreshold` | Screenshot change threshold percent | Settings → Recording & Transcription → Screenshots | see Settings | — | no: It changes how recordings are captured or transcribed. | Now. |
| `meetings.screenshotSharedRegion` | Detect screenshot changes in shared region only | Settings → Recording & Transcription → Screenshots | see Settings | — | no: It changes how recordings are captured or transcribed. | Now. |
| `meetings.screenshotCrop` | Crop to shared content | Settings → Recording & Transcription → Screenshots | see Settings | — | no: It changes how recordings are captured or transcribed. | Now. |
| `meetings.screenshotWindow` | Select meeting window for screenshots | Settings → Recording & Transcription → Screenshots | see Settings | — | no: It changes how recordings are captured or transcribed. | Now. |
| `meetings.microphoneNotifications` | Microphone meeting notifications | Settings → General → Notifications | see Settings | — | no: It changes how recordings are captured or transcribed. | Now. |
| `meetings.calendarNotifications` | Calendar meeting notifications | Settings → General → Notifications | see Settings | — | no: It changes how recordings are captured or transcribed. | Now. |
| `meetings.notificationPresentation` | Meeting notification presentation | Settings → General → Notifications | see Settings | — | no: It changes how recordings are captured or transcribed. | Now. |
| `summary.export` | Export summaries to Workspace | Settings → Recording & Transcription → Transcription | see Settings | — | no: Changing it starts other work (files, sync, or network), so the user changes it in Settings. | Now. |
| `summary.customInstructions` | Use custom instructions in summaries | Settings → Runtime Environment → Pi & Chat | see Settings | — | no: It controls what AI may do, or holds a secret. | Now. |
| `agents.customInstructions` | Chat custom instructions | Settings → Runtime Environment | see Settings | — | no: It controls what AI may do, or holds a secret. | Now. |
| `agents.autoReviewModel` | Auto review model | Settings → Runtime Environment → Plugins → Auto review | see Settings | — | no: It controls what AI may do, or holds a secret. | Now. |
| `agents.autoReviewTriage` | Auto review triage | Settings → Runtime Environment → Plugins → Auto review | see Settings | — | no: It controls what AI may do, or holds a secret. | Now. |
| `agents.fileAccess` | Additional file access permissions | Settings → Runtime Environment | see Settings | — | no: It controls what AI may do, or holds a secret. | Now. |
| `agents.workingDirectory` | Chat working directory | Settings → Runtime Environment | see Settings | — | no: It controls what AI may do, or holds a secret. | Now. |
| `agents.environment` | Pi environment variables (names and secret flags only) | Settings → Runtime Environment | see Settings | — | no: It controls what AI may do, or holds a secret. | Now. |
| `agents.managedPi` | Use Dahlia managed Pi | Settings → Runtime Environment | see Settings | — | no: Changing it starts other work (files, sync, or network), so the user changes it in Settings. | Now. |
| `agents.deliveryMode` | Chat follow up behavior | Settings → Runtime Environment | see Settings | — | no: Changing it starts other work (files, sync, or network), so the user changes it in Settings. | Now. |
| `agents.continueAfterRestart` | Continue chat after restart | Settings → Runtime Environment | see Settings | — | no: Changing it starts other work (files, sync, or network), so the user changes it in Settings. | Now. |
| `agents.memoryReview` | Agent Dreaming at 04:00 | Settings → Memory | see Settings | — | no: It changes where data goes, what is kept, or what is billed. | Now. |
| `agents.memoryModel` | Dreaming model | Settings → Memory | see Settings | — | no: It controls what AI may do, or holds a secret. | Now. |
| `agents.skillReview` | Skill review after conversations | Settings → Skills | see Settings | — | no: It changes where data goes, what is kept, or what is billed. | Now. |
| `agents.skillInterval` | Skill review interval | Settings → Skills | see Settings | — | no: It changes where data goes, what is kept, or what is billed. | Now. |
| `agents.approvalMethod` | Current chat approval method | Chat → Approval method | ask, autoReview, fullAccess | — | no: It controls what AI may do, or holds a secret. | Now. |
| `appearance.sidebarStyle` | Meeting sidebar row style | Settings → Appearance | see Settings | — | no: Changing it starts other work (files, sync, or network), so the user changes it in Settings. | Now. |
| `appearance.languageScope` | App language scope | Settings → Language | see Settings | — | no: Changing it starts other work (files, sync, or network), so the user changes it in Settings. | Now. |
| `appearance.enabledLanguages` | Enabled languages | Settings → Language | see Settings | — | no: Changing it starts other work (files, sync, or network), so the user changes it in Settings. | Now. |
| `summary.detailLevel` | Summary detail level | Settings → Recording & Transcription → Summary | see Settings | — | no: It changes where data goes, what is kept, or what is billed. | Now. |
| `agents.chatModel` | Chat model | Chat → Model selector | see Settings | — | no: It changes where data goes, what is kept, or what is billed. | Now. |
| `agents.chatEffort` | Chat reasoning effort | Chat → Reasoning effort selector | see Settings | — | no: It changes where data goes, what is kept, or what is billed. | Now. |
| `agents.modelVisibility` | Model visibility overrides | Settings → Models | see Settings | — | no: It controls what AI may do, or holds a secret. | Now. |
| `agents.registry` | Pi npm registry | Settings → Runtime Environment | see Settings | — | no: Changing it starts other work (files, sync, or network), so the user changes it in Settings. | Now. |
| `agents.profilePath` | User profile file | Settings → Profile | see Settings | — | no: It changes where data goes, what is kept, or what is billed. | Now. |
| `agents.memoryEffort` | Dreaming reasoning effort | Settings → Memory | see Settings | — | no: It controls what AI may do, or holds a secret. | Now. |
| `agents.skillModel` | Skill review model | Settings → Skills | see Settings | — | no: It controls what AI may do, or holds a secret. | Now. |
| `agents.skillEffort` | Skill review reasoning effort | Settings → Skills | see Settings | — | no: It controls what AI may do, or holds a secret. | Now. |
| `agents.curator` | Skill curator | Settings → Skills | see Settings | — | no: Changing it starts other work (files, sync, or network), so the user changes it in Settings. | Now. |
| `agents.curatorInterval` | Skill curator interval hours | Settings → Skills | see Settings | — | no: Changing it starts other work (files, sync, or network), so the user changes it in Settings. | Now. |
| `agents.curatorArchive` | Skill archive after days | Settings → Skills | see Settings | — | no: A change can lose data that writing the old value back does not restore. | Now. |
| `agents.curatorConsolidate` | Consolidate skills | Settings → Skills | see Settings | — | no: Changing it starts other work (files, sync, or network), so the user changes it in Settings. | Now. |
| `agents.curatorModel` | Skill curator model | Settings → Skills | see Settings | — | no: It controls what AI may do, or holds a secret. | Now. |
| `agents.curatorEffort` | Skill curator reasoning effort | Settings → Skills | see Settings | — | no: It controls what AI may do, or holds a secret. | Now. |
| `workspace.liveTranscriptDraft` | Live transcript draft | Settings → Recording & Transcription | see Settings | — | no: It changes how recordings are captured or transcribed. | Now. |
| `workspace.automaticProcessing` | Automatic processing | Settings → Recording & Transcription | see Settings | — | no: Changing it starts other work (files, sync, or network), so the user changes it in Settings. | Now. |
| `tracing.content` | Tracing content | Settings → Tracing | see Settings | — | no: It changes where data goes, what is kept, or what is billed. | Now. |
| `tracing.destination` | Tracing destination | Settings → Tracing | see Settings | — | no: It changes where data goes, what is kept, or what is billed. | Now. |
| `search.ranking` | Meeting search ranking | Settings → Search | see Settings | — | no: Changing it starts other work (files, sync, or network), so the user changes it in Settings. | Now. |
| `agent.workspaceScope` | Workspace scope | The agent's panel → Settings | see Settings | — | no: It controls what AI may do, or holds a secret. | Now. |
| `agent.smartRouting` | Smart model routing | The agent's panel → Settings | see Settings | — | no: It controls what AI may do, or holds a secret. | From the agent's next turn. |
| `agent.workerApproval` | Worker approval method | The agent's panel → Settings | see Settings | — | no: It controls what AI may do, or holds a secret. | From the agent's next turn. |
| `agent.allowedTools` | Agent and worker allowed tools | Agent package → agent.json → tools.allowed | see Settings | — | no: It controls what AI may do, or holds a secret. | From the agent's next turn. |
| `agent.disallowedTools` | Agent and worker disallowed tools | Agent package → agent.json → tools.denied | see Settings | — | no: It controls what AI may do, or holds a secret. | From the agent's next turn. |
| `agent.workerDeniedTools` | Worker denied tools | The agent's panel → Settings | see Settings | — | no: It controls what AI may do, or holds a secret. | From the agent's next turn. |
| `providers.accounts` | Provider account defaults | Settings → Providers | see Settings | — | no: It changes where data goes, what is kept, or what is billed. | Now. |
| `agents.packages` | Pi packages | Settings → Runtime Environment → Plugins | see Settings | — | no: It controls what AI may do, or holds a secret. | Now. |
| `calendar.selection` | Selected calendars | Settings → Calendar → Sources | see Settings | [] | no: It changes where data goes, what is kept, or what is billed. | Now. |
