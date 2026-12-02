#!/bin/bash
# Run the suites that pin the bounded-projection and lane-isolation contracts in ARCHITECTURE.md
# ("UI and Interaction Responsiveness" and "Conformance Status"). Extra arguments go to `swift test`.
# Add a suite here when it pins one of those contracts.
set -euo pipefail

cd "$(dirname "$0")/../../.."
if [[ -z "${DEVELOPER_DIR:-}" ]] \
    && [[ "$(xcode-select -p 2>/dev/null || true)" == "/Library/Developer/CommandLineTools" ]] \
    && [[ -d "/Applications/Xcode.app/Contents/Developer" ]]; then
    export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
fi

suites=(
    AgentLearningTests                  # bounded settings previews preserve the complete learning ledger
    AgentSkillSettingsTests             # skill path resolution never blocks MainActor
    UserProfileTests                    # profile editor rejects stale and cancelled file reads
    TranscriptionEventPipelineTests       # the UI lane never gates audio acceptance or durable persistence
    TranscriptionEventRouterTests         # realtime, batch, and live-caption projections stay separate
    LiveCaptionEventRelayTests            # bounded latest-wins relay for batch live captions
    LiveCaptionStoreTests                 # stale sessions cannot reach the caption projection
    LiveSubtitleOverlayCoordinatorTests   # bounded overlay publish cadence
    TranscriptPagingTests                 # bounded TranscriptStore window over SQLite
    MeetingSidebarRepositoryTests         # indexed per-project candidates stay bounded as history grows
    MeetingSidebarProjectionBudgetTests   # sidebar projection limit
    SummaryHistoryTests                   # paged summary history and stale version selection
    ChatCoordinatorTests              # stale sidebar refresh and settled pagination
    ChatWindowViewTests               # represented window identity changes before old-session cleanup
    ChatMeetingActionTests            # moving a live chat to a window preserves its streaming projection
    ChatSessionModelRestoreTests      # shared history loading survives window handoff and rejects released results
    DahliaBotPanelModelTests               # Task pages reject overlapping and stale refresh results
    preparingAnAgentHomeDoesNotHoldTheSharedDatabaseWriter # home I/O never holds the durable SQLite writer
    ChatRunTests                         # bounded run subscriptions and history projections
    ChatSubscriptionTests           # dropped readers reattach or reload completed history
    ChatHistoryPagingTests           # bounded initial chat history and stale page cancellation
    ChatThinkingPresentationTests    # immediate submission acknowledgement before Pi startup
    ChatStreamingUpdateLimiterTests  # coalesced streaming updates
    ChatSlashCommandTests            # bounded slash command candidate projection
    MeetingSidebarHoverControllerTests # stale calendar updates and cancelled hover presentations
    CalendarEventHoverPreviewWorkerTests # bounded resource-free calendar hover extraction
    GoogleCalendarConnectionTests         # disabled connections reject late transport completions
    CalendarProviderCollectionTests       # a blocked or removed provider cannot gate healthy calendar projections
    BackupStorageModelTests               # destination switches discard stale backup lists
    ScreenshotImageLoaderTests            # interactive decode never waits behind cacheable decode
    MeetingCanvasDisplayTests             # stale meeting reads are dropped; only changed blocks reach the page
    SlidesSurfaceTests                    # hidden slide updates preserve the displayed DOM
    LiveCanvasReceiptTests                # attached readers see one receipt before model output
    LiveCanvasCoordinatorTests            # stopped deliveries cannot interfere with the next recording
    LiveCanvasTranscriptTests             # frozen drafts remain paged after canonical replacement
    stoppingDuringScreenshotPreparationDoesNotSendThePrompt # stopping during image I/O cannot start a turn afterwards
    TranscriptWebSurfaceTests             # transcript rows render out of process and recover from a stalled page
    ChatConversationWindowTests           # adjacent bounded pages and stale history publication
    ChatWebSurfaceTests                   # chat rows render out of process, stream by block, and recover from a stalled page
    MainActorHangMonitorTests             # stall reports carry only fixed tags
)
filter="$(IFS='|'; echo "${suites[*]}")"
exec swift test --filter "(${filter})" "$@"
