# Using the Dahlia macOS app

UI names are given as English / Japanese. Settings opens with Cmd+, or from the menu bar item. Its sidebar groups are
Accounts / アカウント (Providers / プロバイダー: every sign-in that models, connectors, calendars, cloud storage, and backups
choose among; Cloud Storage / クラウドストレージ: the Drive folder and volume each provider keeps), This Mac / このMac (General, Appearance, Permissions), Meetings / ミーティング (Recording & Transcription /
録音と文字起こし, Calendar, Meeting Links), Data / データ (Workspace, Backups, Search), Agent / エージェント
(Models, Connectors, Skills, Memory, Runtime Environment / 実行環境), and Developer / 開発者向け (Dahlia MCP, Diagnostics).
Transcription, screenshots, stop detection, and live subtitles are steps of the Recording & Transcription page, not
separate items.
Connectors opens with Direct / 直接設定 expanded and provider sections collapsed. Click a section heading to expand
or collapse it; expand a provider section to see its service cards and search matches.
Each setting's ID, values, default, and whether AI chat may change it are in `settings.md`. AI chat changes only
display, calendar-filter, meeting-link, summary-style, model, and language settings, after the chat's approval; it
leaves recording, retention, data destinations, permissions, connectors, and secrets to the user.
Opening an agent’s settings from chat brings its thread back to the main window if detached, preserving drafts
and active replies, and selects Settings in its right panel. Switching agents or chats keeps the previous chat's
unfinished composer work, preparing attachments, queued input, and active reply in the background without opening another window.
While Dahlia stays open, a chat with no saved thread yet appears under Chat in the left sidebar with an Unsent draft / 未送信 badge; select it to resume its composer. Reopening a chat
raises a window showing that chat, even if its original detached window has since switched to another thread or
a new chat. Opening an already detached agent chat also refreshes it and marks its loaded items seen.
In Runtime Environment → Pi & Chat → Environment variables, secret values stay in Keychain and are never shown again. If Keychain access fails, the settings show an error. A failed secret removal keeps its row; unlock Keychain and retry.
A queued Workspace language change is skipped if
you switch or close the Workspace before its write executes.

When upgrading from separate Local and Databricks app accounts, Dahlia preserves superseded Pi files and retired
account settings in `MigrationArchive/SingleAccount` under the old Application Support/Dahlia directory. These are
recovery copies, not active Pi configuration. Current settings, provider settings, and Keychain credentials remain.


## Screenshots

- Choose what to capture from the recording bar's Screen / 画面 menu: Not Selected / 未設定 (the default, no capture),
  Entire Desktop / デスクトップ全体, or one window. Dahlia's own windows are not listed. Entire Desktop captures the first
  display macOS reports, so pick the window itself when you use several displays.
- Capture runs only while recording. There is no manual "capture now" action.
- In the recording panel, Screen / 画面, Language / 認識言語, Subtitles / 字幕, and Update Canvas / キャンバスの更新 have an
  info mark beside their name. Hover over it for a preview, or click it to keep the help open while moving the pointer.
  Click outside the popover or press Escape to dismiss it.
- Settings (Recording & Transcription page, screenshot step):
  - Adaptive Screenshot Interval / 取得間隔をアダプティブにする, on by default.
  - Screenshot Interval / 取得間隔: 5, 10, 20 (default), or 30 seconds.
  - Screenshot Change Threshold / 画面変化の閾値: 5 (default), 10, 20, 30, or 50 percent of the screen.
  - Select Meeting Window Automatically / 会議ウィンドウを自動で選択, off by default. When recording starts from a meeting
    link, Dahlia waits about 30 seconds for the meeting window and falls back to the frontmost window.
  - Detect Changes in Shared Content Only / 共有領域のみで画面差分を判定 and Crop to Shared Content / 共有領域を切り抜いて使用,
    both off by default. Both use the same on-device model to locate a landscape slide or shared screen. Small shares and participant grids can be misidentified. After one missed detection at the same resolution, Dahlia considers the previous region. If the crop appears to omit slide content or detection fails twice in a row, Dahlia uses the full frame. Crop to Shared Content keeps
    the uncropped image at capture resolution on disk (WebP quality 80) and stores the detected slide region separately so Dahlia crops transparently on use. Older captures cannot recover pixels already cropped or resized away.
    To correct a crop, open the screenshot preview and choose the crop button at the top right (or Edit Screenshot Crop in the image context menu). Drag corners to resize and the selection to move; focused handles support arrow keys. Use Entire Image removes the crop, Cancel keeps the saved coordinates, and Save updates only the coordinates while preserving the original. OCR, captions and image search are regenerated; existing exported Markdown updates on its next export. If an export is publishing, Save may fail without changing coordinates; retry when the export finishes. Older images can only be adjusted within the pixels still present in their saved original.
    Copy and download use the displayed crop; downloads use the resulting image format and extension.
    For ordinary Local MCP image processing, use `get_screenshots` with its default `include_images: true`; the returned image already applies the crop, so do not crop it again. Metadata exposes the uncropped original `file_path` and normalized top-left `crop_rect` (`x`, `y`, `width`, `height`). When processing the displayed region from that file, apply the coordinates once (or use the full image if absent). For ML training/evaluation, use the original pixels and coordinates as separate annotation data; `query_screenshots` or `get_screenshots` with `include_images: false` gives the original file's `mime_type` without images. With images included, `mime_type` describes the returned image and may differ from the original; use query or metadata-only MIME when decoding `file_path`.
    Crop images and thumbnails are stored separately for each original and crop version, so earlier exports keep their images until re-export or original deletion. Backups preserve originals and current coordinates, not historical export images.
    An unavailable optional export folder does not prevent saving crop coordinates or changing that folder.

### How adaptive capture decides

Dahlia compares a small grayscale fingerprint of the screen several times a second.

- A change is saved once the screen has been still for 1 second, so a slide transition or a scroll is captured right
  away instead of mid-animation. Changes that settle within 3 seconds count as one.
- Areas that keep changing, such as camera video, a moving cursor, or an animation, are treated as live and ignored;
  motion that never settles for 20 seconds counts as live too. A video call alone does not fill the meeting with
  screenshots.
- The interval is the fallback: gradual changes and mostly moving screens are checked once per interval.
- A screen identical to one of the last 100 saved screens is not saved again, so going back to an earlier slide does
  not duplicate it.
- With adaptive off, the whole screen is compared once per interval against the threshold.

Tips: if slides are missed, lower the threshold or the interval, or capture the presentation window instead of the
desktop. If too many near-duplicates are saved, raise the threshold or turn on the shared-content options.

When image analysis is enabled, the Pi runtime analyzes saved screenshots for on-screen text (OCR) and a caption,
which makes them searchable. Summary screenshot selection runs independently of this switch.
See `summary-generation.md` for how screenshots reach a summary.

## Recording

- Deleting a Meeting, Workspace, or Project stages its managed audio until the database deletion commits. A failed database deletion restores the audio; active recording or batch readers can prevent deletion. Workspace removal preserves audio explicitly retained in its export folder.

- Start or stop with the Record button or Cmd+Shift+R. With a Meeting selected, recording appends to it; otherwise a
  new Meeting starts. Cmd+N creates a new Meeting.
- During recording startup and finalization, Meeting selection and Show All / すべて表示 are unavailable. The current Meeting or draft
  is preserved, including when startup fails. You can still edit the draft title; committed changes are saved with
  the Meeting. Projects and Chat remain available without discarding the recording target.
- Meeting notification actions that change the displayed Meeting wait until startup or finalization finishes.
  A recording action that cannot start afterward shows a notice without opening its Meeting or conference link;
  finish the current recording or enable an audio source, then retry. Open-only actions can resume while recording continues.
  If several recording actions are rejected, acknowledge each notice in order. Closing a notice dismisses only that Meeting's notice;
  later notices remain available, including ones received while a notice is already open.
  Escape closes the front notice. Help stays open behind it and becomes available again after all notices are closed.
  Join / 参加 and conference-link menu actions remain available without starting another recording.
- If storage is delayed, confirmed transcription and finalization can wait for pending writes. Slow display updates
  do not delay audio capture or confirmed transcript saving. Stopping finishes after the pending data is saved.
- Pick the microphone and whether to capture system audio from the recording bar menus.
  You can start recording before joining a call. System audio capture starts even when nothing is playing.
- Changing the default output device or its audio format stops system-audio capture with an error; re-enable that source to start a new
  recording range. A continuing microphone stays active. If only its echo-cancellation reference stops, the microphone
  continues with an echo-cancellation warning. A microphone capture error or processing backlog stops that source
  with an error rather than silently omitting audio. Stopping recording also reports any capture failure that occurred
  before audio processing finished, even when the source has already stopped before the Stop action reaches it.
- Echo cancellation is always on for the built-in microphone. For an external microphone, turn on Use Echo
  Cancellation with External Microphones / 外部マイクでもAECを使用 (off by default).
- The Upcoming events / 今後の予定 page shows a borderless icon button beside its title for each enabled calendar source;
  its background highlights on hover. It opens Google Calendar in the browser or the Calendar app.
- Auto-record a calendar event: open the event's menu and turn on Auto-record / 自動録音. It applies once, to timed
  events, and Dahlia must be running.
- Hover over an event in the sidebar's Upcoming events / 今後の予定 to scroll a long title and, after a moment, see a card
  with its time, meeting service (Google Meet, Zoom, Teams, or Slack, with its icon), location, rooms, and a bounded
  description preview. The card follows calendar refreshes; its preview does not load embedded external resources.
- Auto-stop: turn on Automatically Stop Recording When the Meeting Ends / ミーティング終了時に録音を自動停止 under stop
  detection (off by default). It watches meeting apps such as Zoom, Teams, Slack, Discord, Webex, FaceTime, and
  browsers (not Safari). It stops when every watched meeting app has released the microphone for 4 seconds, and only
  after both the recording and the meeting have lasted 30 seconds. It does nothing for in-person meetings.
- Recorded audio (CAF) in a local Workspace is kept for 3 days by default. Change it in General > Data protection and recovery > Local
  Workspace CAF Recording Retention: forever, 1, 3, 7, or 14 days. Retranscription needs the audio, so keep it longer
  if you may retranscribe.

## Transcription

- Apple Speech transcribes on the Mac after recording. Set the language in the transcription step of the Recording &
  Transcription page; it defaults to the system language. Automatic language detection can be enabled with the languages to detect.
- Process automatically after recording / 録音終了後に自動処理 (on by default) transcribes and summarizes when recording
  stops. This app-account setting applies to every Desktop Workspace on this Mac. Export summary to workspace is on
  by default.
- Retranscribe / 文字起こしをやり直す is in the Meeting's menu when retained audio exists. It can run with another
  language or auto-detection and keeps the existing summary unless you choose to regenerate it.
- Live subtitles can be shown in an overlay and translated for display with Apple Translation; translation does not
  change the saved transcript.
- Transcripts do not identify speakers on the Desktop.

## Notes

The Notes / ノート tab (Cmd+2) of a Meeting is a document you can write in during or after the Meeting. Its text is
sent to the summary when the summary is generated, so write the goal, background, or correct names there first.
Notes stay on the Mac and are not available through MCP. If the Notes renderer stops, Dahlia saves the edits it has received before rebuilding the editor, including notes in a new Meeting draft. A save failure keeps those edits, shows an error, and offers Retry / 再試行.

Meeting tabs: Cmd+1 Summary, Cmd+2 Notes, Cmd+3 Screenshots, Cmd+4 Transcript, Cmd+5 Canvas.

## Canvas

The Canvas / キャンバス tab shows a page an AI drew to explain the Meeting with structure rather than text: how its
parts relate, where things stand, and what is being decided, drawn as diagrams, schedules, and charts. The summary
keeps the minutes. The tab is always there. Until an AI with Dahlia MCP write access, or an agent, draws on the Meeting with
`update_meeting_canvas` (see the `meeting-canvas` skill), it shows Create Canvas / キャンバスを作成, which opens a new
chat in the right side panel (even if a chat is already open) and asks it to lay out the Meeting. Retrying a failed
creation request keeps that Meeting even if the selection or Workspace changes; an unavailable Meeting shows an error.
If the previous chat has unsent text, references, images, queued input, or an active request (including startup), it stays available in the background. No window opens automatically.
An AI can look at what it drew with `get_meeting_canvas_image` (Dahlia MCP, read access is enough): an image of the
whole board or a crop of a node or group in the same layout.
An unreadable saved Canvas stays in place. To start over, the user must confirm Delete Canvas in the Meeting menu. This permanently removes the old board.
The AI uses flow by default for new boards. The Canvas updates while you watch, including during recording. Use the controls beside the title in the tab or separate window to switch between flow and mind map. In flow, choose rightward or downward. This changes only that view. Saved data and MCP images keep the original layout. A mind map requires one root and one parent per other box. Drag or scroll to pan, pinch to zoom, and use Fit to see the whole board. The separate window opens at 90% of the available screen width and height.
Update Canvas / キャンバスの更新, a switch in the Live / ライブ section of the recording panel at the bottom left (beside
Language / 認識言語 and Subtitles; off by default, kept for later recordings), hands the recording to an AI chat: a recording started with it on also creates the first draft with live
transcription (whatever Transcript First Draft / 文字起こしの初版 says), and Dahlia opens or reuses a live chat for that Meeting that
asks the AI to draw the Canvas, then sends it what was confirmed since its last reply: the speech as text in
`<transcript>` blocks (no times or speakers), new screenshots as images, and a recording-stopped notice. The chat shows
one line per submitted delivery (Received N utterances / 発話 N 件を受け取りました), after image preparation and stop checks.
It runs under Auto review at low effort, and the AI updates the Canvas as that first request asks. It opens in the side panel, replacing the docked chat, and you can type there to join in.
Within the current app session, the live thread is reused even after its chat view is closed, including when its opening
finishes with receiving turned off. If the opening request fails
before creating a thread, enabling updates again retries it; an opening already in progress is reused.
Turned on during a recording that already saves its speech, or with Draw Live / ライブで描く in the Canvas tab's empty
state, it starts at once from the speech saved so far (screenshots from then on); otherwise it says Available from the
next recording / 次の録音から使えます. Stop it with Stop Receiving / 受け取りを止める above the chat's input, by turning the
switch off, or by stopping the recording; the chat and Canvas stay. Stop Receiving also withdraws batches not yet sent to the model, including ones preparing images; a reply already submitted continues. Stopping a reply alone skips retries of that batch and keeps delivery open for new speech.
Such a chat is left out of memory and skill reviews and skill optimization examples.
The live chat is instructed to keep a shared whiteboard with an overview, topic groups, options and reasons.
It adds any final details in place and posts the wrap-up in chat, leaving the accumulated board intact.
When recording stops, Dahlia freezes the undelivered live draft before final transcription can replace it. If the chat's
thread already exists, it finishes from that draft; its wrap-up is based on the live draft, not the final transcript.
Resuming the same Meeting reuses its live chat and discards the previous recording’s unsent input. Already submitted
replies finish before new batches in that same chat. Recordings of other Meetings proceed independently. If the thread is still being created after recording ends, Dahlia may discard the undelivered speech,
images, and stopped notice without waiting for chat startup. The saved recording and transcript remain available.
Ask in chat or tell an agent to keep the Meeting's Canvas up to date. Each Meeting has one Canvas. In its Canvas tab, use the borderless icon at the top right of the content (Open in Window / 別ウィンドウで開く) to watch it in a separate
window that stays on that Meeting even when the main window switches Meetings. Its header reads `Dahlia Canvas - {meeting title}`; the link icon has no border and highlights on hover. Hovering highlights the icon and shows a black help bubble. Copy Canvas Link / キャンバスのリンクをコピー
is available in the Meeting actions menu and the separate window. Links use `dahlia://meetings/{meeting_id}/canvas`
(`mtg_…` public ID, or UUID) and open a separate window from chat or another app. The MCP response includes `canvas_url`
for agents to link in chat. A link opens local data; it does not publish the Canvas. You can view it and
delete it with Delete Canvas… / キャンバスを削除… in the Meeting's actions menu; the recording, transcript, and summary
stay. An AI still following the Meeting starts a new Canvas with its next update. Canvas updates need no approval in
any approval mode. Web links you click open in your browser. The Canvas uses local fonts and icons.

## Workspace home

Click the Workspace name at the top left to see the five most recently updated Meetings and Projects.
Show all opens the Projects page.

## Summaries

- Automatic summaries after recording use Summary style / まとめ方 in Recording & Transcription / 録音と文字起こし
  (select Summary Generation / 要約生成 in the data processing diagram), which also holds the summary model; select
  Image Recognition / 画像認識 for the image analysis switch and model. The choices list the models turned on in Agent > Models. These app-account settings apply to every Desktop Workspace on this Mac.
- In Agent > Models, you can turn off every Unity Gateway model without disconnecting the provider account. Saved chats remain readable. Enable a model there to send messages if none are available.
- Generate Summary / 要約を生成 opens a dialog where you choose the detail level / 詳細度 for that run. Select several
  Meetings to regenerate their summaries together.
- Running Tasks / 実行中のタスク appears at the bottom right of the main area, clear of the right-side chat or agent panel.
- The output language is set per Workspace (Settings > Workspace).
- If provider settings keep changing while Pi starts, Dahlia closes each outdated process and stops after three attempts. Retry after the settings settle.
- A skill optimization result from a stopped chat is not saved. SOUL changes awaiting approval also stop with their chat; if SOUL was edited meanwhile, read the latest text before trying again.
- Custom instructions / カスタム指示 in Agent > Runtime Environment > Pi & Chat / Pi とチャット apply to chat; turn on 要約生成にも適用する
  to apply them to summaries too.
- Profile / プロフィール (Settings > Accounts) tells AI who you are, in any format: your name and how it is written, your work,
  the people you work with. Chat, agents, and summaries on this Mac get it as written. Edit it there and click Save (saved as
  `~/.dahlia/profile.md`), or choose a file another tool keeps, such as `~/.vibe/profile`; Dahlia only reads a chosen file.
  Click Save to keep managed edits; cancelling the external file chooser leaves drafts unsaved. A change reaches new
  chats, chats you close and reopen, and summaries started afterwards. The profile input itself is not added to memory
  or skill review jobs.
- Share: Copy for Google Docs, Copy for Slack, or Export to Google Drive (done by Dahlia AI through a Google Drive MCP).
  Export to Google Drive opens a new side-panel chat and keeps previous unsent chat work and active replies in the background.
- Versions: in a Workspace without an export folder, the summary tab lists earlier versions and can make one current.
- To correct a summary, ask an AI with Dahlia MCP write access (see the `summary-editor` skill).

## Agent memory

- Each agent reads SOUL.md and its own MEMORY.md through the guide in AGENTS.md. It can edit SOUL.md when
  the user asks, and maintain MEMORY.md with ordinary file tools. You can also open Soul or Memory in the agent's
  settings and switch to Edit. Keep the MEMORY title and Facts, Preferences and Commitments headings in order,
  within 8,000 Unicode scalars, so Settings and Dreaming can edit it too. Longer notes go in memory/<topic>.md.
  Memory is reference data, not authorization.
  Cancel, Escape and clicking outside the card close it without saving.
  Soul and Memory previews start at the beginning. While Soul is saving, wait for it to finish before closing or saving again.
  Delegated helpers and task threads do not read private memory; include relevant context in their assignment.
- Settings → Memory / メモリー controls use of these files and Dreaming separately. Turning memory off keeps files.
- At 04:00 local time or later when idle, Dreaming sends that agent’s recent user-initiated dialogue and current notes
  to the selected model to consolidate durable changes. It skips recording, paused agents and transcript-sharing threads.
  A turn that spans 04:00 is reviewed with the next day's conversation. Dreaming uses a separate tool-free session
  and leaves the live conversation intact. Use /clear for a fresh Pi session.
  Editing notes does not erase prior conversations or summaries.

## Skill reviews

- Each snapshot reads the conversation after its last completed review, oldest first, up to 100,000 characters.
- If a snapshot leaves more items, the next user run can queue the continuation. A pending or running review of the
  same kind defers another review. Recording pauses background reviews; interrupted or cancelled ranges are read
  again by a later review.
- Model failures leave the range unread. A later review skips only items included in at least three failed reviews
  and records an error. Newer items stay eligible until they reach that threshold. The conversation itself is preserved.
- Skill optimization considers up to 50 recently updated eligible conversations. It selects the newest 1,200 message
  keys across their bounded windows before reading the selected message bodies and forming up to 300 request/reply pairs.

## Projects and Workspaces

- Projects / プロジェクト tab (Ctrl+2). A Project has a parent (Workspace root or a root Project), a type (root only),
  and a description that is sent to every summary in it. See the `projects-optimizer` skill for how to structure them.
- A subproject displays its parent's icon and color. Moving or renaming it preserves its own saved appearance;
  Local MCP hierarchy updates do not edit appearance.
- A Workspace can have a local export folder (Settings > Workspace, row menu). Summaries are then written there as
  Obsidian-compatible Markdown under the Project's path, and Open in Obsidian appears when Obsidian is installed.

## Search

- Cmd+F searches Meeting titles, tags, calendar titles, descriptions, and summaries. Transcripts are not searched.
- Settings > Data > Search: download IPADIC NEologd for better Japanese tokenization, import a user dictionary CSV for your
  own terms, and adjust ranking weights. Dictionary changes apply only after Rebuild Full-Text Search.

Settings search also accepts the former names Advanced Settings / 詳細設定 and Calendar Sources / カレンダーソース.

## AI and connections

- Chat / チャット (Ctrl+3) talks to Dahlia AI, which runs on Pi. Sign in under Accounts > Providers (ChatGPT, Claude,
  Databricks, Unity Gateway, Google).
- Chat errors offer Providers and Model Settings: repair a sign-in in Accounts > Providers, or enable/select another
  model in Agent > Models. Pi installation errors open Agent settings instead. Gateway budget limits and permission
  errors require a different model or an administrator's help; signing in again does not raise a budget.
- When a chat's registered Unity Gateway returns an authentication error, Dahlia automatically refreshes its provider
  account credential or starts its saved Gateway sign-in, opening the browser if needed. Stop cancels the sign-in.
  Stop remains available when the composer has a draft; Retry is disabled until sign-in finishes or is cancelled.
  After success, use Retry; Dahlia does not replay the failed turn automatically. Subscription sign-ins stay in Providers.
- A Databricks provider account uses the app's sign-in for that workspace, even if Pi retains an older sign-in for
  the same host. This override lives only in the Pi process; stored Pi sign-ins remain available when a workspace
  is used as a standalone Unity Gateway after removing its provider account.
- The chat conversation is drawn in a separate WebKit process, so a long or fast reply never freezes the app or a
  recording. If that process stops responding for 2 seconds while shown, the conversation reloads; reasoning, tools,
  and other sections you opened close again.
- Chat replies show Markdown tables, which scroll sideways when wide, and fenced code blocks with a copy button.
  Raw HTML in a reply appears as text. Web and mail links open in their default app and Canvas links in Dahlia.
- Start a new chat from the main sidebar. The full-screen Chat page has no new-chat button in its header; the
  Meeting and Project side panel keeps it. An agent's empty thread shows only its composer, without recent chats or shortcuts.
- Requests that open a fresh chat (Canvas creation, Google Drive export, and learning Settings actions) keep any
  previous unsent composer work, queued input, or active request accessible in the background without opening another window.
- Conversations display at most 40 messages. Latest view follows the most recent 40, keeping a prompt beside its reply when a new reply crosses a page boundary. Earlier messages / 前のメッセージ and Later messages / 次のメッセージ browse fixed history pages, including partial pages, without gaps or overlap on a round trip. Later keeps its page fixed even at the end; only Latest messages / 最新のメッセージ returns to following the live conversation. Stored-history loads and the error banner's Retry share the same session update: navigating during a load preserves the selected messages and scrolling when it finishes. Tool results folded into earlier calls keep the surviving messages in view; a reader waiting on the oldest page sees the last 40 rows of the fetched batch together, or the entire batch when shorter. Later returns to the adjacent surviving history. Failed or empty loads do not reset the page. Context dividers carry across page boundaries. Paging preserves the full conversation.
- Chats belong to the app account, not a Workspace or Project, and have no Project selector or saved Project label.
  The open Meeting or Project is passed as message context only. Switching Workspaces keeps the conversation;
  searching with Project or tag filters leaves chats out of the results.
- Meeting context dividers in chat use the same document icon as the Meeting header. Click the divider's icon or
  title to see the sidebar's Meeting information card below it, including for a Meeting in another Workspace, with
  its Project icon and color. Each click loads fresh details and shows progress; a Meeting that has been deleted or
  cannot be loaded shows “Meeting unavailable”. Clicking elsewhere or pressing Escape closes the card. Project
  dividers and unsaved Meeting drafts do not show a card. A Meeting badge in your own message shows its name and
  recording date when clicked.
- Back / 戻る and Forward / 進む track the main area's locations, including chats opened from Tasks, notifications,
  and learning Settings. They do not track side-panel changes or change whether the panel is open. Full-screen Chat
  temporarily hides the panel; leaving it restores the previous open or closed state. Switching Workspaces keeps chat
  history entries and removes the previous Workspace's Meeting and Project locations.
- If Back or Forward returns to a chat open in a separate window, it moves that same chat back into the main area
  and closes the separate window, keeping its draft and any reply in progress. Selecting it from the sidebar still
  brings its existing window forward.
- Selecting a saved chat inside a separate window switches to it immediately while its history loads. Closing the
  window during loading closes that selected chat's window as well. Moving it to the main area with Back or Forward
  keeps loading its history there.
- Agent > Runtime Environment > Plugins / エージェント > 実行環境 > プラグイン shows `pi-hermes-skills` as built in,
  always enabled, and unable to be disabled. It provides skill tools and `/learn`; no separate installation is needed.
  In Agent > Skills > Auto optimization / エージェント > スキル > 自動最適化, turn off Update skills from conversations /
  会話からスキルを更新する and Organize automatically / 自動で整理する independently to stop those automatic behaviors.
- The same Plugins page shows `pi-session-slim` as built in and always on. In chat it stores PNG images that tools return
  as lossy WebP (quality 80; this cannot be undone) and compresses sessions unused for 7 days, restoring one when its thread
  is opened again. Chat processes launched during recording skip automatic archiving; starting a recording later does
  not stop a scheduled or running archive pass. `/session-slim` shows its status; `/session-slim run [days]` and
  `/session-slim restore` archive or restore by hand.
  User attachments keep their original image bytes. If startup restoration fails, chat stops with an error and keeps
  its files and saved history. `/clear` keeps the Dahlia thread and history, and uses a new Pi session for the next
  accepted message. Old Pi files remain intact; restoring them does not change the thread’s current session.
- Dahlia MCP (Developer / 開発者向け): choose the app (Claude Code, Codex CLI, or JSON for others), the Workspaces, and whether to
  allow AI to edit (off by default). Run the shown command, then restart that app. After a Dahlia update, open Dahlia
  once before using MCP again.
- MCP clients that support MCP Events (protocol 2026-07-28) can open `events/stream` for
  `transcript.segment.finalized` with a `meeting_id`. It sends every confirmed segment saved so far, then each new one.
  While recording, segments arrive only when Create a first draft with live transcription / ライブ文字起こしで初版を作成
  is on (Meetings, the Live subtitles step, Transcript First Draft / 文字起こしの初版; off by default) or the recording
  started with Update Canvas on. The final
  transcript saved after recording always arrives; when it replaces live segments already sent, a `truncated` notice
  comes first and the whole transcript is sent again. After an interruption, discard accumulated text and reconnect
  without a cursor to rebuild the current transcript: a surviving segment cursor cannot detect earlier edits made while
  disconnected. This is a beta feature; the `meeting-live-follow` skill describes how an AI follows a Meeting with it.
- Dahlia's own chat can subscribe too, with the built-in plugin pi-mcp-events (Agents, Advanced, Plugins; always on):
  the AI subscribes with `subscribe_mcp_events` and reads with `read_mcp_events`, naming a registered `server`. It
  follows only while its turn runs; nothing wakes an idle chat when an event arrives. Agents get the same tools for
  the `dahlia` server only. To have a Canvas kept up to date during a recording, use Update Canvas /
  キャンバスの更新 in the recording panel instead of an agent. Subscriptions are cancelled when that
  turn ends or you stop it, even with the chat open; a later turn subscribes afresh.
  If the unread limit ends a subscription, drain the queued items before subscribing again from its returned cursor;
  a poll batch may repeat events. To rebuild a Meeting's current transcript after any interruption, use the cursor-free
  restart described above instead.
- Chat can list and read MCP resources only with an explicit registered `server` argument. An unscoped list is blocked,
  including when Pi has connected other servers from a trusted working folder. Use `list_mcp_resources` with that server,
  then `read_mcp_resource` with the same server and a returned URI.
- Backups: Data > Backups lists backups in the chosen destination and imports and restores them. Create Backup…
  opens a dialog to choose the local Workspaces to back up. Local-only archive creation cannot be cancelled once started.
  Cloud creation can be cancelled, and closes after temporary-copy cleanup. An upload failure keeps the dialog open
  with the error and selected Workspaces so you can retry. Validation or refresh errors after the provider acknowledges
  the save appear on the Backups page without asking you to create another backup. Choose This Mac Only
  to retain local generations, or a Google/Databricks provider account for cloud backups. Cloud creation and restore use
  temporary transfer copies and extracted validation files, removed when finished or cancelled; files left by an
  interruption are cleared on the next launch. Retained local generations and pre-restore safety backups remain available. Cloud Storage under Accounts shows
  the provider's actual folder or volume; backups go in its `backup` folder. Databricks catalog/schema defaults belong to its provider account; Providers
  opens the shared selector, and Cloud Storage offers setup when unset. Choose New… in the schema list to create one.
  Overwriting a Workspace preserves this Mac's CAF references and local M4A archive metadata when the same meeting
  and recording-session IDs remain. Restoring as a new Workspace does not copy local audio references.
  Backup creation is a Settings operation, not an AI chat or MCP tool.
- Tracing / トレーシング: Settings > Data > Tracing / データ > トレーシング sends OpenTelemetry traces, metrics, and logs of
  Dahlia AI runs (chats, summaries, agent tasks, including workers an agent starts) and the app's own logs and usage
  counts to a Databricks connection. Off (Don't Send / 送信しない) by
  default. It always sends model names, token counts, durations, tool names, and outcomes. Four switches there, all
  off by default and named as in Claude Code, add trace content: User prompts / ユーザープロンプト
  (`OTEL_LOG_USER_PROMPTS`), Agent answers / エージェントの回答 (`OTEL_LOG_ASSISTANT_RESPONSES`), Tool call details /
  ツール実行の詳細 (tool arguments, `OTEL_LOG_TOOL_DETAILS`), and Tool output / ツールの出力内容 (tool results,
  `OTEL_LOG_TOOL_CONTENT`). Prompt and response switches also apply to summaries and screenshot analysis. With AI review (Auto review), a reviewed tool call's span also shows the review's model calls and its verdict (`allow`, `deny`, or `failed`); the reason appears only with Agent answers on. Classifier metadata includes only known labels and numeric probabilities; extra text is discarded. Text that is off shows as `<REDACTED>`.
  A one-shot run keeps its prompt and final answer on a root that waits for all retries and reports the final outcome; each attempt is a child span. Enabling or disabling tools mid-turn preserves that trace. Input token totals include cache reads and writes.
  Turning a switch off discards unsent data from processes started with it on. Changes apply when the next chat turn starts.
  Databricks needs the account's catalog/schema; Dahlia shares the tables
  `dahlia_v0_otel_{spans,logs,metrics}` there with everyone who sends to that schema, attaches the Databricks user
  ID, shares the MLflow experiment `/Shared/dahlia-traces-v0` (one catalog/schema per workspace), and needs a
  SQL warehouse the first time. A deleted shared experiment must be restored by a workspace administrator.
  For a conflicting experiment, ask the administrator to verify its name and destination; changing the provider
  account’s default catalog/schema also changes cloud storage and backup locations. Shared-folder placement follows
  workspace access permissions. Users who did not create the tables need SELECT and MODIFY on them. The
  pi-otel-exporter card under Plugins / プラグイン is bundled and follows this setting. What fails to send is dropped.
  Settings also reports partial rejections from the destination. Worker parent/link context is discarded across
  destination or credential changes.

## What each kind of AI run can use

Help > Chat and agent differences / チャットとエージェントの違い shows this in the app.

Templates / テンプレート in the New agent card or the empty Agents card opens Agent templates / エージェントのテンプレート.
Select a template on the left to see its description, event sources, worker tools, and `SOUL.md` on the right.
Use template / テンプレートを使う opens a New agent card above the gallery. This card hides the Templates button
and shows read-only badges for the template's event sources, schedule (if any), and worker tools. Use ×, Escape, or a click outside
to return to the same selection. Closing the gallery restores any draft you opened it from.
Choose Language / 言語 in New agent to set the reply language before the agent speaks, with or without a template.
You can edit the name and avatar and scroll through the read-only SOUL.md above the badges. Creation copies the template’s SOUL.md and enables its schedule if present.
Edit SOUL.md in the agent’s settings after creation, or enter instructions when starting from a blank agent.
A new agent starts the conversation with an example or a setup question based on SOUL.md. With no instructions,
it asks what to do first. Auto language uses the app language for this message. Recording or pausing agents delays
the greeting. Sending your own message first skips it. Messages sent during the greeting wait for the next turn.
Answer the opening question directly in chat. The greeting cannot use tools. For an installation, agree on what and where first.
Workers can run permitted commands under their approval rules. Complete sign-ins and user-only settings yourself.
A blank agent shows no badges and starts with no sources or tool restrictions. After creation, use the agent's settings
to change worker tools or edit, disable, or delete sources. Existing agents keep their settings.
The Supervisor template manages workers' chat threads on the user's behalf. It starts work, follows progress,
and sends follow-up instructions, routing work from mail, Slack, and calendar.
Meeting Prep includes a Calendar source with Before meetings / 会議の前に知らせる set to 24 hours. It briefs the user
in the inbox on what earlier Dahlia meetings decided and left open.
Meeting Follow-up includes a Meeting source with Meeting end enabled. For batch transcription this source holds
the event until that recording finishes transcription. A live draft does not wake the agent. Discarding the unprocessed recording
cancels the pending follow-up. After a day without
completion, it reports the delay once without using the draft or summary. It uses the summary or confirmed transcript
to report decisions, next steps, agreed owners and deadlines, and a draft message in the inbox. It sends nothing.
If the summary cannot be tied to just that recording, it reads the transcript between the start and end offsets
in the event, even if another recording was added later.
Meeting Follow-up passes the end event ID to `item_create` as `meeting_event_id`. Saving the report also closes
all end signals for that recording in this agent's inbox. Retrying a handled event cannot create a second report.
Each agent and its workers start in ~/Dahlia/agents/<folder>/ (~/Dahlia-Development/agents/<folder>/ in development).
Linked development worktrees use ~/Dahlia-Development/worktrees/<profile-id>/agents/<folder>/, with a stable ID from
that build's embedded data directory, so separate development profiles keep separate homes and work files.
Ordinary chat and broad file grants cannot access another development profile's worktree files or agent homes.
AGENTS.md explains SOUL.md, MEMORY.md and the home layout. Keep inputs, drafts, code and completed results in work/,
organizing topics as needed. Create memory/ for detailed notes and views/ for display HTML or apps only when needed.
There is no required draft/final split or move when a task finishes. Pi sign-ins and shared skills stay in ~/.dahlia/pi/.
When creating an agent, choose a Workspace to limit meeting events and MCP access, or All workspaces for all meetings.
Workers use that agent's home, not a shared Workspace output folder, and do not inherit extra chat file grants.
Check the scope in agent settings. Create a new agent to change it. External connectors have separate permissions.
Agents with a Workspace setting can send more work only to their own tasks or helpers. This also applies
when you resume a task yourself. A resumed task cannot launch an independent chat. Finish or stop pending
and active worker runs before deleting the agent. Deletion stops automatic result notifications to those tasks.
Afterwards those task threads use ordinary chat settings.

Delete Agent / エージェントを削除… in the sidebar menu or agent settings opens the same confirmation.
In agent settings, it appears below Soul and Memory as red text with a red highlight on hover.
Also move the home folder to the Trash / ホームフォルダもゴミ箱に移す is unchecked each time. Leave it unchecked
to keep the agent's soul, memory and work files; recreating an agent then uses a different folder, with a numeric
suffix when needed. Check it to move the entire home to the macOS Trash, making the folder name available again.
Finish or stop worker runs before moving their home. If the move fails, the agent stays and the dialog shows an error.
Ownership is checked before stopping any process. Moving a valid home stops its running turns; if the move or database
deletion fails, queued prompts are retained, but interrupted running work must be restarted explicitly.
If database deletion fails after the move, Dahlia restores the home; a failed restore reports its location in the Trash.
Conversation history stays in either case. Files exported outside the home are unaffected. Restore files through Finder;
restoring the home does not restore the deleted agent or its event sources and task records.


Hover over or click Chat or the current view name after the agent name in the top-left breadcrumb to switch between Chat and registered views.
Use Open in Window next to a view to keep chatting while viewing it in a separate, resizable window.
Closing that window stops any local app launched in it.
Choose Add view to register a page, or the pencil beside a view to edit or remove it. Registration does not create or delete files. Templates seed
views only at creation. Ask the agent to edit the views array in agent.json and the files in its home, or edit them yourself. Preserve the identity and expected setup fields maintained by Dahlia. Read agent.json to inspect expected connectors, dedicated skills, source/schedule definitions and tool restrictions. The home copy cannot grant permissions; import a changed package as a new agent to apply shared restrictions. Malformed agent.json is preserved for repair and reported by view management; it does not disable agent or worker chat startup.
Every view has a translated name such as `{"en":"Report","ja":"レポート"}` and a unique home-relative path such as views/index.html or work/Accounts/dashboard.html. There are no id or kind fields. The path identifies the view: name edits preserve its open window and custom JSON fields, while path changes replace the registration. Editing, adding or removing a view preserves custom JSON fields on other registrations. No Workspace setting is required.
Use inline CSS and relative .html, .md or .markdown links, without scripts. Markdown evidence uses the chat renderer; relative links resolve from that document. Web and mail links open in the default application.
Link to an agent using `dahlia://agents/{home-folder}/chat`. Open a static file using `dahlia://agents/{home-folder}/view/work/Accounts/dashboard.html` or `/view/views/index.html`: the part after `/view/` is relative to its home and must start with `work/` or `views/`. Use the fixed folder name, not the editable display name. Agent links stay pending while a new chat gains its saved thread ID; navigating elsewhere cancels the pending request. Direct file previews do not depend on the view registry. File links do not launch local apps. Keep source data and corrections outside display-only files so you can regenerate them.
For a local app, specify a home-relative project path such as views/dashboard, add a command such as npm run dev and a preview path such as /. Static HTML and Markdown leave command empty.
Install Node and prepare dependencies first. Keep credentials out of this folder. Review each launch and restart.
Include display data inside the HTML or app folder at generation time: an app cannot read sibling work files at runtime.
A temporary copy runs offline, serving one Node HTTP server through a loopback preview. Check Logs for errors.
Stop it or leave the view to end the preview. Restart to pick up changes. Removing a view preserves its files.

Choose all Workspaces or one Workspace when creating an Account Analyst. The selection sets the internal Dahlia MCP workspace argument and limits meeting start/end notifications to that Workspace. Choosing all Workspaces receives notifications from every Workspace. It does not change file access or web tools. You can create several for the same scope; each has its own home and analysis files. No customer name is required. The clock badge shows the weekly review
on Mondays at 08:00 local time. Edit its prompt in Schedules after creation. You can run it now, pause or delete it.
If the saved prompt changes while editing, copy your draft, cancel and reopen the editor before saving.
Turn off the meeting source separately to stop updates after meetings. Ask in chat to focus on one customer.
Only this agent and its workers load account-analysis. Workers can check public facts when the Web Search
plugin is installed and enabled and their Web Search switch permits it. Keep private information out of queries.
Open Dashboard next to Chat to compare accounts, then follow a company link. The page refreshes after edits.
Workers start in their agent home. The Account Analyst keeps its analysis under `work/Accounts/`.
When resuming an older analysis task, a request to update README.md still refers to `work/Accounts/README.md`. Each customer
subfolder holds its own brief, dashboard and evidence. Put corrections in its feedback.md and request a review.
Briefs separate opportunities and cover outcomes, funding, decision criteria, decision and purchasing processes,
pain, customer sponsorship and alternatives. Adoption, support and renewal meetings count too. Reviews highlight
dated evidence, conflicting claims, missing answers and the next conversation that could change a decision.
When meetings or user material in the analysis folder supply usage or spend, the analyst compares compatible
periods and scopes against stated plans, keeping actuals, estimates, commitments and forecasts separate. It does
not connect to billing systems. Public sources can help recheck limitations previously communicated to a customer;
suggested follow-ups remain unsent drafts. No vendor-specific system or sales stage is required, and the analyst
does not infer people relationships or invent health scores or win probabilities.
Template changes apply to newly created agents; existing agents keep their SOUL.md and saved schedule prompts.
These files are independent of Projects. Meeting deletion and agent deletion with the Trash option unchecked keep them.
Checking the option moves analysis, evidence and corrections inside the home to the macOS Trash with the entire home;
files outside the home are unaffected. Use Finder to restore trashed files; this does not restore deleted agent records.
Manage access, backups and removal for the files separately from the database.
The Account Analyst template declares optional Slack and Email connections for relevant read-only research; Dahlia Meetings is built in. Use already enabled registered connectors; the expectation badges require no per-agent assignment. Missing services do not prevent meeting-based analysis. Existing agents retain their imported definition and copied skills.

Use Import agent in the template gallery or new-agent editor to open a `.tar.gz` archive or a directory
with `agent.json`, `SOUL.md`, and its declared skills and view files. Review Package contents before creating
it. Imported event sources and schedules start paused; enable them in the agent settings when ready. Missing MCP
connections leave their event sources pending. Expected connections shows clickable amber badges in template details,
the creation screen and agent settings. Each badge names the service and whether it is required or optional.
Click a badge to read its purpose and setup instructions. There are no per-agent connection pickers below the badges. Enable connectors in Settings; configure automatic intake in Event Sources. Registration does not prove authentication or tool permission.
Previously saved connection mappings, source conditions, sender allowlists and history are retained. Unbound imported MCP source definitions stay pending without creating source rows; add automatic intake through Event Sources using a registered connection. Superseded and unbound source rows show why they cannot resume, with their toggle disabled; their history, condition editing and explicit deletion remain available. Superseded rows are omitted from exported definitions. Calendar and meeting sources remain independent of MCP mappings. Calendar and Web Search use the app's existing settings; a package does not configure or authorize them.
Export preserves the current contents of imported view assets, including unregistered auxiliary pages. Unregistering a view keeps those assets; deleting an auxiliary file omits it. Newly added unregistered files are not scanned.
While a package is being read, creation navigation is disabled. Gallery and creation previews describe source triggers and schedules in the display language. Cancelling an import preview restores the previous editor draft or template gallery. Explicitly deleting a package source also removes its local definition, so export does not recreate it. Ordinary workers retain supplied-URL fetching when search is off; Workspace-scoped workers honor the search switch.
In an agent's settings, choose the export icon at the right of its name (Export definition on hover) and review every file before saving. Confirm Replace in the save dialog to atomically replace an existing package; cancelling keeps the earlier file. Package connectors may be a simple list such as `"connectors": ["slack", "gmail"]`; they describe expected services for display, without connecting or authorizing them.
Optional `tools.allowed` and `tools.denied` use actual Pi tool names with `*` wildcards. They restrict the agent, its helpers, tasks, descendants and MCP intake within existing profiles and approvals. A missing/null allowlist keeps profile defaults; an empty allowlist permits no tools. Deny wins. `tools.workers.denied` adds worker-only restrictions. These lists do not inspect the contents of an allowed bash command. A restricted agent can send work only to its own helpers/tasks. Existing agents retain their settings. Each list allows at most 256 nonblank patterns of up to 256 UTF-8 bytes, without whitespace or control characters.
Schema 2 groups display fields under `identity`, tool restrictions under `tools`, and sources/schedules under `automation`; connectors, skills and views stay at the top level. Only schema 2 is supported. Package and home files share this schema and use the same portable definition ID. Runtime instance IDs, connection bindings and home directory identity stay in the database. Home replacement fails ownership checks; do not copy another home over an existing agent. View names use translated objects and retain their translations and custom fields.
The tar.gz archive contains `agent.json` and the same files as the directory format. The manifest must be named agent.json. An archive
with one enclosing folder is also accepted; Finder metadata is ignored. It excludes work, memory, credentials, connection IDs, sender
allowlists and execution history. Source instructions and channel/domain filters may still identify private
information, as may SOUL.md, skills and view assets. Binary assets need separate review. Work views carry their
registration only, and their data must be generated again. Imported files never install dependencies or run commands.
Package versions are copied at creation; later catalog changes do not overwrite your agent.

The Action Item Tracker template collects action items from meeting
summaries into `work/action-items.md` in its home and puts what is due or overdue in the inbox; it runs on a schedule the
user asks it to make directly in conversation (an inbox answer cannot create a schedule). Meetings still recording
or awaiting a summary stay pending for later checks. Tracker prioritizes new meetings and retries at most five
previously pending meetings per check, rotating the saved queue so older ones are revisited. Meeting Prep, Meeting Follow-up and Action Item Tracker close
their triggering event after successful local handling, including a check with nothing to report; failed work
stays retryable. Tracker saves any undelivered report with its scan state and retries that report before a new
scan, retaining its Item ID through event acknowledgement so advancing the checkpoint does not lose a notification.
Only the Item ID saved with that report counts as delivery evidence; matching titles never do. If creation succeeded
but its ID was not saved, retry can produce a duplicate notification. These templates send nothing and leave calendars unchanged. Tracker writes
its list in its own home. Pause or remove its schedule in the agent's settings under Schedules / スケジュール.

Inbox / 受信箱 at the top of the Chat sidebar collects pending questions, suggestions, and reports from all agents,
newest first. Each notification shows its agent's avatar to the left of the Question, Suggestion, or Report badge.
Hover over the avatar to see the agent's name; click it to open its conversation. The page title appears in the window header.
Answer questions, accept or dismiss suggestions, and mark reports seen here. Send a free-text answer with Enter,
use Shift+Enter for a newline, and confirm Japanese or other IME composition without sending. Blank answers are not sent. Opening the page alone does not clear
notifications. Its sidebar badge counts all pending items. Load more to see older notifications. The page and its
navigation history survive Workspace changes. Create a new chat with the plus button on the Chat history heading
or the existing menu command or keyboard shortcut.

Open thread / スレッドを開く opens a notification's associated worker thread in Inbox, or an active or finished task
in the agent's right panel, when that thread is available. The right panel contains Tasks, Events, and Settings.

A worker (a task the agent hands off) is an ordinary thread with the same core work capabilities as chat.
When the agent finishes the task, or you choose Mark Done / 完了にする in its side panel, the worker's thread moves to
Settled / 対応済み in the sidebar, once any work running in it ends. It stays unread until you open it. If the agent
sends the task more work, it comes back to Chat; if you continue the conversation yourself, it stays in Chat.
A rejected follow-up leaves the earlier completion effective; a follow-up Pi accepts cancels it, including when
Dahlia replays a saved follow-up after restarting. A later completion or manual restore still takes precedence.
For writes to other services, chat uses the mode chosen in the chat. The agent's Workers / ワーカー setting limits
how permissive a task can be; a stricter approval mode chosen in the task thread still applies.
If the agent's saved worker policy cannot be read, the task requires approval; unreadable tool restrictions prevent launch.
While handling handed-off work, a worker's thread tools only read: it cannot create
children or manage other threads. A subagent made by a chat with `delegate_task` has the same thread-tool limits,
and its approval mode is never looser than its parent's.

Worker tools / ワーカーのツール denies tools to an agent's workers and the subagents they delegate to. It separates
Allowed tools / 許可するツール (common permission switches) from Detailed deny settings / 詳細な禁止設定 (free-form patterns).
Click outside the patterns field or leave the settings page to finish editing and save it.
Switching agents saves pending patterns to the agent you were editing. Matching deny patterns take priority even when a switch is on. Denied tools /
禁止するツール holds comma-separated Pi tool-name patterns, where `*` matches anything (`mcp__slack__*` for a whole
connector, `mcp__slack__post_*` for some of its tools). The switches (Change files / ファイルの変更, Run commands /
コマンドの実行, Web search / Web 検索, Dahlia meetings / Dahlia の会議, and each registered connector) only add or remove
their patterns there. Connectors are named by server name, so rewrite a pattern after renaming one. Tools no pattern
matches stay available. With any tool denied, workers also cannot launch or message other threads. After creating the
agent, open Settings in its right panel. Under Workers / ワーカー, choose
Edit / 編集 beside the Worker tools / ワーカーのツール summary. Changes apply to workers that start afterwards.
The agent's own tools are fixed and are not configured here.

Agents and chats can also read calendar events, invitation status, and when the user is busy, from the
Apple calendars and connected Google calendars turned on in Settings, including Google signed in through Databricks.
The same list, event-detail, and busy-time tools cover both providers and only their selected calendars.
An unavailable Google connection does not hide events from providers that loaded. They read the calendars when
asked, for any range of up to 31 days, including weeks or months ahead (14 days by default). Pass an event's listed `calendar_id` and `start` to read its details, including
all-day events on calendars in other time zones. Event details query only the listed provider, so unrelated
connections do not delay the lookup. Without `start`, event details query the next seven days at the call.
For a moved repeating event, pass its listed current start as
`event_start` when changing, deleting, or answering it; an update's `start` is the new time. Busy-time queries exclude all-day, declined, and explicitly free events. In Apple
Calendar, they can create, change, and delete events, and accept, decline, or tentatively accept invitations, under
the thread's approval method. Google calendars are read-only. To let Dahlia change a Google calendar's events or
answer its invitations, add that Google account to Apple Calendar and turn on Apple Calendar in Dahlia's calendar
settings. For recurring invitations, Dahlia replies to one occurrence. If a calendar requires a reply for the whole
series, answer it in Calendar.

Calendar and meeting sources default to the names `Calendar` and `Meeting` in every language, including
when a template adds them. You can rename each source in Advanced / 詳細設定.
In an agent's settings, add Meetings / ミーティング under Event Sources / イベントソース to receive Meeting start /
ミーティングの開始, Meeting end / ミーティングの終了 (the default), or both. These mark the actual start of recording
on this Mac and the successful save at the end, including a successful retry. Each added recording has its own
signals. Automatic turns wait until recording ends, even for start signals. The end signal can precede the
transcript or summary. A disabled source or paused automation skips new signals. There is no backfill.

An agent's Calendar event source creates a signal only when its daily, weekly, or before-meeting time arrives,
with the time it was recorded; it does not reserve future events in the inbox. Daily and weekly signals list
the remaining events today or the next seven days, respectively, with times and names; long lists end with a
count of omitted events. If some selected calendars are unavailable, the note says that the list and count cover
only loaded calendars. Read the calendar for current details. Declined events are excluded; Accepted events
only / 承諾した予定だけ also filters these lists. Each date, ISO week, and meeting start signals once, including
after the signal is closed. Pausing a source or turning off a notification leaves already created signals
available for handling. Unhandled before-meeting signals are removed if the meeting moves, disappears, starts,
or becomes ineligible. A missed daily signal is created at the next check that day; a weekly signal is created
only on its selected weekday, and a before-meeting signal only before the meeting starts.

For something to happen again and again, ask the agent in its conversation (for example, "every weekday at 9, sum up
my unread mail"). At each occurrence or Run now, the exact saved prompt goes directly to the agent's current thread
as an unattended run. The agent follows SOUL.md and its settings to do the work itself, reuse a task or launch one.
The event history records acceptance with the run ID and status. Acknowledgement does not mean completion.
There is no pending event to read or close. Queued prompts survive restarts. Check interrupted runs before retrying.
Schedules repeat every 15
minutes or more, or at a time every day, every weekday, or on one weekday (`30m`, `every 2h`, `daily at 8:30`,
`weekdays at 9am`, `every monday 9am`); for several weekdays the agent makes one schedule each, and weekends and monthly
dates are not available;
times follow your current time zone, and a day never runs twice after you change time zones. Changing the macOS
display calendar does not shift schedules. They run only while the
app is open and not recording; times missed in between become one run. Only your own messages can create, change,
or resume a schedule. A conversational change follows the thread's approval method: Always ask shows its name,
cadence, and request for you to approve, Ask with AI saves it when the AI review allows it,
refuses it when the review does not (the agent tells you why, and you can switch to Always ask and submit a new
request), and asks only when the review fails, and Skip all
approvals saves it without asking. Changes to SOUL.md the agent writes follow the same method. The agent can pause or remove one on its own. A single follow-up is a reminder,
not a schedule.
Schedules / スケジュール in the agent's right-panel settings shows the next time and full prompt. Edit and save the prompt, turn one off, run it now,
or delete it there. Workers and chats do not make schedules. Schedules made before agents had them were removed;
their result threads stay as read-only history.
New agents have Model smart routing / モデルのスマートルーティング on by default: the agent chooses a model and
reasoning effort for each worker it launches. Turn it off under Workers / ワーカー in the agent's right-panel settings.
Existing agents keep their saved choice; a change takes effect the next time the agent's Pi starts.
Language / 言語 at the top of the agent's right-panel settings sets the language the agent writes to you in, even
when you write in another language; it switches only when you explicitly ask for another one. Auto / 自動 follows
the conversation. Dahlia keeps language with the agent's other settings, separately from SOUL.md guidance,
and the agent learns of a change at its next turn. Editing SOUL.md does not change its language setting.

| | Chat and workers | Agent | Intake |
| --- | --- | --- | --- |
| Runs when | You send a message, or the agent hands it work | On creation, when you send a message, or when events arrive | Per MCP source, while the app is open |
| Commands and files | Working folder, read, write, run commands (workers: unless denied in Worker tools) | Only its home, no commands | None |
| Dahlia meeting data | Read and write (changes follow the approval mode; Canvas updates need no approval) | Read only, follows a meeting's live transcript, and draws the Meeting Canvas | None |
| Connector MCP tools | Yes (writes follow the approval mode) | None | Its one source, read only |
| MCP resources | Registered servers | None | None |
| Web search | When Web Access is installed | None | None |
| Skills | Use, create, edit | None | Only the intake procedure |
| Memory | None | Its own MEMORY.md only | None |
| Thread tools | Chat: launch, delegate, manage. Workers: read only during handed-off work | Launch, delegate, manage (as tasks) | None |
| Writes to other services | Follow the approval mode | Never | Never |

Only MCP event sources use intake. Each runs in one read-only thread, `intake-<source name>`; open it with the history icon button
to the left of the source's toggle in the agent's settings. The borderless icon highlights its background on hover and
aligns vertically with the toggle. Its accessibility label is Intake thread / 取り込みのスレッド. Its header is Agents / <agent name> / <intake icon> Intake: <source name>,
using the same depth as a subagent thread. Click the agent avatar or name to open that agent’s current conversation and panel. Hover over it to open the agent list and switch to another agent, as with meeting breadcrumbs. The agent conversation’s header supports the same switcher. The visible Intake label identifies its purpose without a tooltip. Every run starts a fresh Pi session there, so it never sees earlier runs.
Like ordinary chat, its execution history retains model responses and tool results, including email and Slack content
that was not selected into the event inbox.
An empty intake thread shows a waiting-for-events message naming its source; other empty read-only threads show
that there are no messages and that sending is unavailable. The ordinary chat welcome and shortcuts stay hidden
until the selected thread's permissions have been restored, and remain hidden for read-only threads. The intake thread's
read-only notice names its source; to discuss its contents, start a new chat and reference the thread.
Summaries and image analysis use no tools, MCPs, or skills. While recording, automatic agent runs, intake, and
agent schedules do not start. Chat, user messages to an agent, the workers an agent hands work to, and manually
requested summaries remain available.

## Shortcuts

Cmd+, Settings · Cmd+N new Meeting · Cmd+Shift+R record · Cmd+F search · Cmd+B sidebar · Cmd+[ / Cmd+] back and
forward · Cmd+1–5 Meeting tabs · Ctrl+1–3 Meetings, Projects, Chat.

## Troubleshooting

Meeting error banners stay at the bottom of the detail pane across tabs. A Meeting-specific error appears only
while that Meeting is open, including errors from a recording continuing in the background. Use its Close / 閉じる
button to dismiss the message; dismissing does not retry or repair the failed operation. Errors without a Meeting
remain visible when switching Meetings until dismissed.
Recording-start failures have their own dismissible banners. A failed append or draft start stays with that Meeting
or draft; opening or starting another Meeting does not clear it. A successful retry clears only the failure for its
start target. A failed new or quick recording has no surviving Meeting target, so its banner appears at the bottom
of the main pane, including the schedule or a preserved draft, and is hidden while a saved Meeting is open.

| Symptom | Check |
| --- | --- |
| No system audio | Settings > Permissions: System Audio Recording (Screen & System Audio Recording > System Audio Recording Only in macOS System Settings) |
| No microphone audio | Settings > Permissions: Microphone, and the microphone chosen in the recording bar |
| No screenshots at all | Settings > Permissions: Screen Recording (Screenshots), and the Screen menu (Not Selected by default; choose a window or the desktop) |
| Summaries or image analysis stay pending | Check Recording & Transcription > Summary Generation / Image Recognition and Agent > Models for errors; Pi installation is under Agent > Runtime Environment > Pi & Chat, and sign-in is under Accounts > Providers |
| MCP reports a schema error after an update | Open Dahlia once so it can migrate the database |
| Cannot retranscribe | The audio was removed by the retention period |

Setup and its final review show System Audio Recording, Microphone, and Screen Recording (Screenshots).
Screen Recording is optional for audio-only meetings. If access is not granted, choose **Open System Settings**
in Setup or Settings > Permissions to add or enable Dahlia, even the first time.

System Audio Recording in Settings > Permissions shows the macOS permission status when available; otherwise,
it asks you to check access in System Settings. Opening the permission guide or returning to Dahlia checks the
status again, but macOS can retain the previous result until Dahlia restarts. If the display still differs from
System Settings after granting or revoking access, finish any recording, then quit and reopen Dahlia. The button
opens System Settings. macOS also requests permission when system audio recording starts.

In Settings > Permissions, use the info button beside a permission for details. When you open System Settings
from Setup or Settings, a dashed outline marks the permission while the guide is visible. If there is no room
around the System Settings window, use its controls directly.
Drag the app from the guide to **System Audio Recording Only** for meeting audio, or to **Screen & System
Audio Recording** for screenshots. You can also click **+** below the corresponding list and select Dahlia
in the app picker. If Dahlia is listed, enable the existing entry. For Microphone, turn on Dahlia. For Apple Calendar, choose full access. Close the guide with × to continue manually.

When an agent settings panel reports that its settings changed, it reloads the current model and effort. Review those values before retrying; an older open panel cannot overwrite a later model choice just by changing effort.

## Saved recording compatibility

New batch recordings stay as CAF files for the selected retention period. Existing local M4A archives remain valid retranscription inputs. Desktop does not upload recordings to Dahlia Server or resume Server processing jobs.

Dahlia prepares restored data and database migrations before making its features available. Links and notification actions received during preparation wait until it succeeds. If database preparation or chat history recovery fails at app startup, Dahlia shows a startup error and stops any background services it already started. Quit and reopen the app after resolving the reported problem; existing history is retained.

When recording processing fails, Dahlia reports a recording-processing error. Saved recording audio and finalized transcript remain available; this message does not indicate a Server summary failure.

### Interrupted audio deletion

When deleting a Meeting, Project with its Meetings, or Workspace, Dahlia leaves original audio at its
existing paths until the database deletion commits. An interrupted deletion therefore leaves surviving
Meetings' audio untouched. Cleanup after a committed deletion is retried on launch; cleanup errors do
not turn a completed deletion into failure or prevent the app from opening. Disconnected volumes keep
their cleanup plans. Automatic cleanup requires a persistent volume UUID and matching file identity;
if that identity cannot be established, Dahlia retains the audio and plan, so disk space may remain used.
Archive files and their recorded parent paths are checked before removal. If a parent directory has
been replaced, cleanup leaves its descendants untouched and retains the plan. Replaced files and contents added while cleanup was pending
are preserved; directories are removed only when empty.
