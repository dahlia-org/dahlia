import Foundation

public extension L10n {
    static var dahliaCloudInvalidTokenResponse: String { String(localized: "Dahlia OAuth returned an invalid token response.", bundle: bundle)
    }

    static var dahliaAuthorizationDenied: String { String(localized: "Dahlia sign-in was not authorized.", bundle: bundle) }
    static var dahliaCredentialStorageFailed: String { String(
        localized: "Dahlia credentials could not be saved securely.",
        bundle: bundle
    ) }

    static func signOutDahliaConnection(_ name: String) -> String {
        String(format: String(localized: "Sign out of %@?", bundle: bundle), name)
    }

    static var databricksSignOutDescription: String { String(
        localized: "Your Workspaces will move to the Local Account and remain on this Mac. You will need to sign in again to use this account's AI models.",
        bundle: bundle
    ) }

    static func dahliaHTTPError(_ status: Int) -> String {
        String(format: String(localized: "Dahlia request failed (HTTP %lld).", bundle: bundle), status)
    }

    static var startupPreparing: String { String(localized: "Preparing to Open…", bundle: bundle) }
    static var startupRestoring: String { String(localized: "Restoring Backup…", bundle: bundle) }
    static var startupUpdating: String { String(localized: "Updating Data…", bundle: bundle) }
    static var startupWait: String { String(localized: "Dahlia will open when preparation is complete.", bundle: bundle) }
    static var startupDataWait: String { String(
        localized: "This may take some time depending on the amount of data. Please keep Dahlia open until it finishes.",
        bundle: bundle
    ) }
    static var startupFailed: String { String(localized: "Dahlia Could Not Open", bundle: bundle) }
    static var startupRestoreFailed: String { String(localized: "Backup Restore Needs Attention", bundle: bundle) }
    static var startupFailureHelp: String { String(
        localized: "Quit Dahlia and check the details below before opening it again.",
        bundle: bundle
    ) }
    static var startupRestoreFailureHelp: String { String(
        localized: "Some data could not be restored. You can continue with the available data and review the result in Backup settings.",
        bundle: bundle
    ) }
    static var startupQuit: String { String(localized: "Quit Dahlia", bundle: bundle) }

    static var loadingWorkspaces: String { String(localized: "Loading Workspaces…", bundle: bundle) }
    static var removingWorkspace: String { String(localized: "Deleting Workspace…", bundle: bundle) }
    static var localExportFolder: String { String(localized: "Local Export Folder", bundle: bundle) }
    static var noLocalExportFolder: String { String(localized: "No local export folder", bundle: bundle) }
    static var setLocalExportFolder: String { String(localized: "Set Local Export Folder", bundle: bundle) }
    static var changeLocalExportFolder: String { String(localized: "Change Local Export Folder", bundle: bundle) }
    static var removeLocalExportFolder: String { String(localized: "Remove Local Export Folder", bundle: bundle) }

    static var lightMode: String { String(localized: "appearance.light", bundle: bundle) }
    static var darkMode: String { String(localized: "appearance.dark", bundle: bundle) }
    static var appearance: String { String(localized: "Appearance", bundle: bundle) }
    static var colorTheme: String { String(localized: "appearance.colorTheme", bundle: bundle) }
    static var colorThemeDahlia: String { String(localized: "appearance.colorTheme.dahlia", bundle: bundle) }
    static var colorThemeChat: String { String(localized: "appearance.colorTheme.chat", bundle: bundle) }
    static var colorThemeGrove: String { String(localized: "appearance.colorTheme.grove", bundle: bundle) }
    static var colorThemeOcean: String { String(localized: "appearance.colorTheme.ocean", bundle: bundle) }
    static var colorThemeEmber: String { String(localized: "appearance.colorTheme.ember", bundle: bundle) }
    static var colorThemeIris: String { String(localized: "appearance.colorTheme.iris", bundle: bundle) }
    static var appearanceMenuBar: String { String(localized: "settings.appearance.menuBar", bundle: bundle) }
    static var appearanceEventDisplay: String { String(localized: "settings.appearance.eventDisplay", bundle: bundle) }
    static var display: String { String(localized: "Display", bundle: bundle) }
    static var sidebarDisplayStyle: String { String(localized: "Sidebar Display Style", bundle: bundle) }
    static var standard: String { String(localized: "Standard", bundle: bundle) }
    static var compact: String { String(localized: "Compact", bundle: bundle) }
    static var appLanguage: String { String(localized: "App Language", bundle: bundle) }
    static var textSize: String { String(localized: "appearance.textSize", bundle: bundle) }
    static var textSizeDescription: String { String(localized: "appearance.textSize.description", bundle: bundle) }
    static var textSizeFooter: String { String(localized: "appearance.textSize.footer", bundle: bundle) }
    static func textSizePoints(_ size: Int) -> String { String(localized: "appearance.textSize.points \(size)", bundle: bundle) }
    static func defaultTextSize(_ size: Int) -> String { String(localized: "appearance.textSize.default \(size)", bundle: bundle) }
    static var chatContentWidth: String { String(localized: "appearance.chatWidth", bundle: bundle) }
    static var chatContentWidthDescription: String { String(localized: "appearance.chatWidth.description", bundle: bundle) }
    static var mainContentWidth: String { String(localized: "appearance.mainWidth", bundle: bundle) }
    static var mainContentWidthDescription: String { String(localized: "appearance.mainWidth.description", bundle: bundle) }
    static var contentWidthComfortable: String { String(localized: "appearance.width.comfortable", bundle: bundle) }
    static var contentWidthWide: String { String(localized: "appearance.width.wide", bundle: bundle) }
    static var contentWidthFull: String { String(localized: "appearance.width.full", bundle: bundle) }
    static func contentWidthDefault(_ name: String) -> String { String(localized: "appearance.width.default \(name)", bundle: bundle) }
    static var followSystem: String { String(localized: "Follow System", bundle: bundle) }
    static var notificationSettingsDescription: String { String(
        localized: "Choose one or both conditions. Calendar notifications use events from enabled calendar sources.",
        bundle: bundle
    ) }
    static var enableMeetingNotificationsToChooseConditions: String { String(
        localized: "Turn on meeting notifications to choose notification conditions.",
        bundle: bundle
    ) }
    static var realtimeTranscription: String { String(localized: "Real-time Transcription", bundle: bundle) }
    static var batchTranscription: String { String(localized: "Batch Transcription", bundle: bundle) }
    static var batchTranscriptionStallTimeout: String { String(localized: "No-progress Timeout", bundle: bundle) }
    static var batchTranscriptionStallTimeoutDescription: String { String(
        localized: "Stop batch transcription when Apple Speech makes no progress for this long.",
        bundle: bundle
    ) }

    static func batchTranscriptionStallTimeoutMinutes(_ minutes: Int) -> String {
        localizedCount(minutes, singular: "%lld minute", plural: "%lld minutes")
    }

    static var batchAudioRetentionPeriod: String { String(localized: "Local CAF Recording Retention", bundle: bundle) }
    static var batchAudioRetentionPeriodDescription: String { String(
        // swiftlint:disable:next line_length
        localized: "Local Workspace CAF recordings become eligible for deletion this long after both recording and transcription finish. Failed, unfinished, or active retranscription audio is kept. Server M4A storage is not affected.",
        bundle: bundle
    ) }
    static var forever: String { String(localized: "Forever", bundle: bundle) }
    static var shortenBatchAudioRetentionPeriodTitle: String { String(
        localized: "Shorten Recording Retention?",
        bundle: bundle
    ) }
    static var shortenBatchAudioRetentionPeriodMessage: String { String(
        localized: "Existing batch recordings older than the new retention period may be permanently deleted immediately.",
        bundle: bundle
    ) }

    static func days(_ days: Int) -> String {
        localizedCount(days, singular: "%lld day", plural: "%lld days")
    }

    static var liveSubtitleTranslation: String { String(localized: "Live Subtitle Translation", bundle: bundle) }
    static var liveSubtitleTranslationDescription: String { String(
        localized: "Translate live subtitles for display. This does not change the language of the saved transcript.",
        bundle: bundle
    ) }
    static var translationTargetLanguage: String { String(localized: "Target Language", bundle: bundle) }
    static var liveSubtitleTranslationTargetLanguageDescription: String { String(
        localized: "Choose which language translated live subtitles should use.",
        bundle: bundle
    ) }
    static var liveSubtitleTranslationDisabledForMatchingLiveTranscriptionLanguage: String { String(
        localized: "liveSubtitleTranslationDisabledForMatchingLiveTranscriptionLanguage",
        bundle: bundle
    ) }
    static var enableLiveSubtitleTranslationToChooseLanguage: String { String(
        localized: "Turn on live subtitle translation to choose a target language.",
        bundle: bundle
    ) }
    static var googleCalendar: String { String(localized: "Google Calendar", bundle: bundle) }
    static var macOSCalendar: String { String(localized: "macOS Calendar", bundle: bundle) }
    static var calendarSources: String { String(localized: "Calendar Sources", bundle: bundle) }
    static var calendarSourcesDescription: String { String(
        localized: "Turn on registered providers to combine their calendars. Add Google accounts in Providers. Each connection keeps its own calendar selection.",
        bundle: bundle
    ) }
    static var calendarProviders: String { String(localized: "Calendar Providers", bundle: bundle) }
    static var renameProviderAccount: String { String(localized: "Rename Provider Account", bundle: bundle) }
    static var providerAccounts: String { String(localized: "Providers", bundle: bundle) }
    static var providerAccountsDescription: String { String(
        localized: "Sign in to the services Dahlia uses. Models, MCP servers, and calendars choose among these providers.",
        bundle: bundle
    ) }
    static var providerAccountSignInToKeep: String { String(localized: "Added earlier · Sign in again", bundle: bundle) }
    static var manageProviders: String { String(localized: "Manage Providers…", bundle: bundle) }
    static var cloudStorage: String { String(localized: "settings.storage.title", bundle: bundle) }
    static var storageSettings: String { String(localized: "settings.storage.open", bundle: bundle) }
    static var storageLocations: String { String(localized: "settings.storage.locations", bundle: bundle) }
    static var storageNoProviders: String { String(localized: "settings.storage.noProviders", bundle: bundle) }
    static func storageGoogleDrivePath(_ folder: String) -> String {
        String(format: String(localized: "settings.storage.googleDrivePath", bundle: bundle), folder)
    }

    static func storageDatabricksVolumePath(_ catalog: String, _ schema: String) -> String {
        String(format: String(localized: "settings.storage.databricksVolumePath", bundle: bundle), catalog, schema)
    }

    static var settingsStorageIntro: String { String(localized: "settings.storage.intro", bundle: bundle) }
    static var storageLocationChangeDescription: String { String(localized: "settings.storage.locationChangeDescription", bundle: bundle) }
    static var databricksCatalog: String { String(localized: "settings.providers.catalog", bundle: bundle) }
    static var databricksSchema: String { String(localized: "settings.providers.schema", bundle: bundle) }
    static var databricksSelectCatalog: String { String(localized: "settings.providers.selectCatalog", bundle: bundle) }
    static var databricksSelectSchema: String { String(localized: "settings.providers.selectSchema", bundle: bundle) }
    static var databricksNoCatalogs: String { String(localized: "settings.providers.noCatalogs", bundle: bundle) }
    static var databricksNoSchemas: String { String(localized: "settings.providers.noSchemas", bundle: bundle) }
    static var databricksCreateSchema: String { String(localized: "settings.providers.createSchema", bundle: bundle) }
    static var databricksSchemaName: String { String(localized: "settings.providers.schemaName", bundle: bundle) }
    static var databricksClearCatalogSchema: String { String(localized: "settings.providers.clearCatalogSchema", bundle: bundle) }
    static var databricksCatalogAccountChanged: String { String(localized: "settings.providers.catalogAccountChanged", bundle: bundle) }
    static func databricksCreateSchemaDescription(_ catalog: String) -> String {
        String(format: String(localized: "settings.providers.createSchemaDescription", bundle: bundle), catalog)
    }

    static func databricksSchemaCreated(_ name: String) -> String {
        String(format: String(localized: "settings.providers.schemaCreated", bundle: bundle), name)
    }

    static var databricksCatalogSchema: String { String(localized: "settings.providers.catalogSchema", bundle: bundle) }
    static var databricksCatalogSchemaEdit: String { String(localized: "settings.providers.catalogSchemaEdit", bundle: bundle) }
    static var databricksCatalogSchemaDescription: String { String(localized: "settings.providers.catalogSchemaDescription", bundle: bundle) }
    static func databricksCatalogSchemaValue(_ value: String) -> String {
        String(format: String(localized: "settings.providers.catalogSchemaValue", bundle: bundle), value)
    }

    static var databricksCatalogSchemaUnset: String { String(localized: "settings.providers.catalogSchemaUnset", bundle: bundle) }
    static var googleDrive: String { String(localized: "Google Drive", bundle: bundle) }
    static var googleProviderAccountMismatch: String { String(
        localized: "Sign in with the same Google account. To use another account, add a provider.",
        bundle: bundle
    ) }
    static var googleProviderDisconnectPending: String { String(
        localized: "Sign-out incomplete. Retry to remove the saved credential.",
        bundle: bundle
    ) }
    static var googleProviderSignOutDescription: String { String(
        localized: "Disconnect this Google account from Calendar and Drive in Dahlia? Databricks connections are not affected.",
        bundle: bundle
    ) }
    static var googleProviderSignInDescription: String { String(
        localized: "Allow read-only Calendar access and manage Drive files Dahlia creates for backups. Enable each feature in Settings. Drive access is optional.",
        bundle: bundle
    ) }
    static var googleProviderAuthorizeBoth: String { String(
        localized: "Authorize Calendar and Drive",
        bundle: bundle
    ) }

    static var renameProviderAccountDescription: String { String(
        localized: "The name shows only in Dahlia. Leave it empty to show the account details.",
        bundle: bundle
    ) }
    static var google: String { String(localized: "Google", bundle: bundle) }
    static var calendarProviderTurnOnToConnect: String { String(
        localized: "Turn this provider on to connect it.",
        bundle: bundle
    ) }
    static var calendarEventsToInclude: String { String(localized: "Events to Include", bundle: bundle) }
    static var calendarEventsToIncludeDescription: String { String(
        localized: "Turn on the event types to show in Home, the menu bar, and calendar notifications.",
        bundle: bundle
    ) }
    static var calendarFilterAllDayEvents: String { String(localized: "All-day events", bundle: bundle) }
    static var calendarIncludeAllDayEventsDescription: String { String(
        localized: "Include events marked as all-day.",
        bundle: bundle
    ) }
    static var calendarFilterUserOnlyEvents: String { String(localized: "Events without other attendees", bundle: bundle) }
    static var calendarIncludeUserOnlyEventsDescription: String { String(
        localized: "Include events with no attendees other than you.",
        bundle: bundle
    ) }
    static var calendarFilterEventsWithoutMeetingURL: String { String(
        localized: "Events without a meeting URL",
        bundle: bundle
    ) }
    static var calendarIncludeEventsWithoutMeetingURLDescription: String { String(
        localized: "Include events that do not have a supported meeting URL.",
        bundle: bundle
    ) }
    static var calendarFilterUnconfirmedEvents: String { String(localized: "Unconfirmed events", bundle: bundle) }
    static var calendarIncludeUnconfirmedEventsDescription: String { String(
        localized: "Include events you have not accepted, except declined events.",
        bundle: bundle
    ) }
    static var calendarFilterDeclinedEvents: String { String(localized: "Declined events", bundle: bundle) }
    static var calendarIncludeDeclinedEventsDescription: String { String(
        localized: "Include events you declined.",
        bundle: bundle
    ) }
    static var calendarFilterOutOfOfficeEvents: String { String(localized: "OOO / OOTO events", bundle: bundle) }
    static var calendarIncludeOutOfOfficeEventsDescription: String { String(
        localized: "Include out-of-office events and events whose title includes OOO or OOTO.",
        bundle: bundle
    ) }
    static var calendarNoEventsMatchFiltersTitle: String { String(
        localized: "No events match your inclusion settings",
        bundle: bundle
    ) }
    static var calendarNoEventsMatchFiltersMessage: String { String(
        localized: "Upcoming events were found, but none match the event types you chose to include.",
        bundle: bundle
    ) }
    static var calendarScheduleTitle: String { String(localized: "Upcoming schedule", bundle: bundle) }

    static func calendarOpenSource(_ name: String) -> String {
        String(format: String(localized: "Open %@", bundle: bundle), name)
    }

    static var calendarAutoRecording: String { String(localized: "Auto-record", bundle: bundle) }
    static var calendarAutoRecordingScheduled: String { String(localized: "Auto-record scheduled", bundle: bundle) }
    static var calendarAutoRecordingHelp: String { String(
        localized: "Automatically start recording when this event begins.",
        bundle: bundle
    ) }

    static func calendarEventOrigin(_ title: String) -> String {
        String(localized: "Calendar event: \(title)", bundle: bundle)
    }

    static var googleCalendarDisplayCalendars: String { String(localized: "Display Calendars", bundle: bundle) }
    static var googleCalendarConnect: String { String(localized: "Connect", bundle: bundle) }
    static var googleCalendarDisconnect: String { String(localized: "Disconnect", bundle: bundle) }
    static var googleCalendarConnectDescription: String { String(
        localized: "Sign in with Google to load your upcoming schedule.",
        bundle: bundle
    ) }
    static var googleCalendarDatabricksConnectDescription: String { String(
        localized: "Sign in with Google in your Databricks workspace. The browser opens the connection page; Dahlia connects once you finish.",
        bundle: bundle
    ) }
    static var googleCalendarDatabricksConnected: String { String(
        localized: "Connected through your Databricks workspace. To revoke access, open the connection page in Databricks.",
        bundle: bundle
    ) }
    static var googleCalendarConnected: String { String(localized: "Connected", bundle: bundle) }
    static var googleCalendarNotConnected: String { String(localized: "No Google account connected", bundle: bundle) }
    static var googleCalendarOAuthDisclosureTitle: String { String(localized: "Connect Google Calendar", bundle: bundle) }
    static var googleCalendarOAuthDisclosureOverview: String { String(
        localized: """
        Dahlia requests read-only access to your Google account and the upcoming events in calendars you choose.
        """,
        bundle: bundle
    ) }
    static var googleOAuthDisclosureDataAccess: String { String(localized: "Data Dahlia Accesses", bundle: bundle) }
    static var googleCalendarOAuthDisclosureAccess: String { String(
        localized: """
        Your Google account name and email address, calendar names, and event titles, descriptions, dates, attendance status, and meeting links.
        """,
        bundle: bundle
    ) }
    static var googleOAuthDisclosureUseAndStorage: String { String(localized: "How Dahlia Uses and Stores It", bundle: bundle) }
    static var googleCalendarOAuthDisclosureUseAndStorage: String { String(
        localized: """
        OAuth tokens and your account ID, name, and email address are stored in Keychain. Upcoming events are shown in Dahlia. \
        Auto-recording stores the selected event occurrence identifier and its start and end dates in local settings until the recording attempt or event end. \
        Linked event details are stored in the local meeting database and any database backups you create while a saved meeting refers to them.
        """,
        bundle: bundle
    ) }
    static var googleOAuthDisclosureExternalSharing: String { String(localized: "External Sharing", bundle: bundle) }
    static var googleCalendarOAuthDisclosureExternalSharing: String { String(
        localized: """
        When you generate a summary, enable automatic summary generation, or use AI chat, \
        the linked event's title, description, and dates may be sent \
        to the AI provider you configured. Dahlia does not use Google data to train general-purpose AI models.
        """,
        bundle: bundle
    ) }
    static var googleOAuthDisclosureManageAndDelete: String { String(localized: "Manage and Delete", bundle: bundle) }
    static var googleCalendarOAuthDisclosureDeletion: String { String(
        localized: """
        Disconnecting Calendar stops its use in Dahlia and clears its calendar selection. The shared Google credential remains for Drive. \
        Sign out of the provider to remove it from this Mac. \
        Delete linked meetings to remove saved calendar details from the active database, and delete database backups separately.
        """,
        bundle: bundle
    ) }
    static var viewPrivacyPolicy: String { String(localized: "View Privacy Policy", bundle: bundle) }
    static var continueToGoogle: String { String(localized: "Continue to Google", bundle: bundle) }
    static var googleCalendarNoCalendars: String { String(localized: "No calendars are available for this Google account.", bundle: bundle) }
    static var macOSCalendarNoCalendars: String { String(localized: "No calendars are available in macOS Calendar.", bundle: bundle) }
    static var calendarLoading: String { String(localized: "Loading calendars…", bundle: bundle) }
    static var googleCalendarLoading: String { String(localized: "Loading Google Calendar…", bundle: bundle) }
    static var macOSCalendarLoading: String { String(localized: "Loading macOS Calendar…", bundle: bundle) }
    static var googleCalendarRetry: String { String(localized: "Retry", bundle: bundle) }
    static var googleCalendarAllDay: String { String(localized: "All day", bundle: bundle) }
    static var calendarAllDay: String { googleCalendarAllDay }
}
