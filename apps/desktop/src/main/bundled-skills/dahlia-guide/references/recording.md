# Recording and transcription

Open Audio & captions (音声と字幕) above Settings in any sidebar tab. The panel overlays the list. Before recording, source, microphone, live captions and Canvas updates set defaults for future recordings. Confirm the vision destination before enabling automatic sharing; disable it here to stop future automatic sharing. Recording opens the sidebar panel automatically. Collapse it to keep only the meeting, timer, stop button and levels. Switch live captions off and back on to resume the last language. Canvas updates require live draft saving and confirmation before sending. During recording, change the microphone, toggle Mac audio, change caption language or turn captions off for this recording only. Keep at least one audio source on. With captions enabled, you can also show or close the floating caption window. Built-in microphone volume changes apply system-wide.

In Images (画像), click a screenshot to enlarge it. Use Left and Right to browse adjacent images. Crop, information (including recognized text), copy, save and close are at the top right. Crop replaces the preview with the original image. Arrow keys adjust the selected crop handle until you save or cancel. Click the zoom percentage below to fit the image. Click the dimmed background or press Esc to close. Edit the description from the caption below the thumbnail.

The Images slider adjusts thumbnail size. After recording and transcription finish, choose Select (選択), click thumbnails, Shift-click a range or use ⌘A for all. Done or Esc exits selection. Confirming Delete permanently removes the originals and recognition results. Summaries and their history retain image captions as text.

From any Dahlia window, use File → New Meeting (⌘N) or Dahlia Bun → Settings (⌘,) to open the main window. Window → Show recording panel opens the controls without starting capture. Help → Diagnostics opens the diagnostics settings directly.

To check a microphone before a meeting, open Settings → Recording & transcription or Permissions → Test microphone and speech recognition. The test uses the selected microphone for at most 30 seconds. It does not create a meeting, save audio or persist the text. Stop it manually or leave the page. Use Clear results to dismiss the preview.

For troubleshooting, open Settings → Diagnostics. App log shows up to 2,000 local events, not meeting content or raw errors. Pause freezes the display, not the log. Search or select Issues only to limit what is copied. Clear log deletes all events, even hidden ones, after confirmation. Audio activity → Start monitoring shows meeting apps using input or output and groups other apps together. No audio is recorded. Stop monitoring or leave the page to discard the history. Neither view is available to AI tools.

1. Choose **Start recording** above Settings for the current meeting, or a new meeting when none is open. With the sidebar hidden use the toolbar microphone. To start with a note, use Home. ⌘N opens a draft; typing a nonblank title or note, recording, or successfully capturing an image saves the meeting. No project is required.
2. In Settings → Permissions (アクセス権), check only the sources needed. Microphone and Mac audio are separate. A screen capture failure does not mean the audio stopped. Wait for the recording indicator before speaking. Use the recording bar to return to the active meeting or stop, even while viewing another one.
3. Live captions and their translations are previews. Enable live transcript saving **before** recording for durable finalized speech. It needs an installed recognition language. Stopping normally starts on-device Apple Speech transcription, saved as a separate version. In Transcript (⌘4), choose a start time or version when available. Select a timestamp to play available audio. To correct an editable utterance in the current version, double-click its text or focus it and press F2, then save or cancel.

While the recording panel is idle, choose the audio sources, microphone and live caption language (or Off). Changes are saved in Settings for future recordings. Check any automatic display capture and Live Canvas notices before starting a new recording.

In Transcript, **Finalized speech** shows saved live speech in arrival order with microphone and Mac icons, even when captions are off. Scroll up or press **Auto-scrolling** to hold the reading position. The up arrow jumps to the first utterance; the left and right arrows page through speech. **Jump to latest** or **Resume auto-scroll** follows new speech again. These controls only affect the display, not capture or saving.

## Floating captions

With live captions on, use the button beside the panel's caption language, the sidebar’s floating captions button, or the menu bar to show captions above other apps. Drag the text to move the window. Dahlia remembers its position until you quit. Screen sharing and display capture may include it. Use × or the same control to hide it. Collapsing the panel preview is separate. Neither action stops audio or finalized speech saving. The floating window closes when recording stops or all caption sources disconnect; reopen it manually after recovery.

## Meeting alerts

**Meeting start notifications** is shared between General and Calendar. Select microphone use and one-minute calendar reminders separately (both off by default). Turning the main switch off and saving closes interactive alerts while keeping source choices, scheduled recordings and automatic stop. `meetings.meetingDetection` is the main switch, not the microphone choice. Check `meetings.microphoneNotifications` and `meetings.calendarNotifications` separately. These settings can be found and opened, not changed, through chat.

**Meeting notification style** applies to both sources. macOS notifications (default) omit event titles. An **Interactive pop-up** at the bottom right shows the title, time and conference host, which can appear in screen shares. Review the sources, screenshot target and Live Canvas sharing before recording. Choose **Join only** to avoid recording, or open the meeting without recording for an event without a link. A call alert starts a new meeting if you choose to record. Dismiss with ×; this does not cancel a scheduled recording. Alerts expire one minute after call detection or event start. The calendar is checked again before acting.

## Joining a scheduled meeting

Open a selected calendar from the Home agenda, or go straight to Calendar settings if a source could not be loaded. In the sidebar, hover over an event or focus it with the keyboard for a quick look at the time, call service, location, rooms and description. Esc dismisses the preview. Select the event for participants and actions. **Open in calendar** opens the original event without creating a meeting or recording.

Creating a meeting from an event fills Participants from available calendar names (or Google email addresses when names are missing). This is not verified attendance. Linking an existing meeting does not replace its participants. In Details (⌘6), edit one person per field and save. This does not modify the invitation. Move to Trash or restore at the bottom of Details.

In Meeting info, expand **Calendar invitees** for the names and email addresses saved when the event was linked. For longer lists, filter by name or email. This snapshot is separate from the editable Participants field and does not establish attendance or speaker identity. Turning off Calendar does not erase it. **Unlink event** removes the snapshot, not the Participants text, the original calendar event or earlier backups.

**Join meeting** just opens the link. **Join and record** (参加して録音) starts recording in the meeting for that occurrence and opens its link. Use the event on Home, in the sidebar or the menu bar, or the linked meeting’s information. All-day events support joining only. Both actions check the current event first. If it is unavailable, hidden, over or on a different host, refresh the agenda instead of using a saved link. Starting a recording clears that occurrence’s reservation. Scheduled recordings never open the link. Check the recording indicator even if opening the link fails after recording starts.

In Settings → Recording & transcription → Screenshots, optionally enable meeting window capture for **Join and record** only. This takes precedence over main display capture and uses a 20-second interval if the display interval is off. Only a newly opened or retitled window of the destination app is considered. If there is no clear match, choose a window manually. Dahlia does not switch to the entire screen. Stop selection or capture in the meeting or panel without stopping the recording. Live Canvas shares new screenshots when enabled.

## Missing or incomplete text

- Check the recording, version, input device and language before trying again. A microphone or Mac audio label identifies a source, not a person. Do not infer silence from an empty preview.
- When processing stalls, the timeout measures time **without progress**, not total duration. Closing the notice does not restart the job. Home → Pending recordings (未処理の録音) retries with the previous conditions. To change language or request another summary, open the meeting's Transcript tab. Canceling transcription retains saved audio and earlier versions. Retry needs the original audio.
- If recording files change during transcription, Dahlia keeps the saved version and does not schedule the changed files for deletion. Check the original audio before retrying. The normal retention period (three days by default) applies after successful transcription of an intact recording, not to interrupted recordings or folders with unrecognized files.
- In Recording and transcription → Recognition languages (録音と文字起こし → 認識言語の候補), search by name, region or code. Use all Apple Speech languages on this Mac or select a subset (initially Japanese and English). Regional variants are grouped, except Simplified and Traditional Chinese. Switching to all languages preserves the subset. Removing the current fixed language keeps it until changed. The list applies to transcription, captions and manual reprocessing, not translation targets or recordings already in progress.
- Live recognition uses a fixed language. Automatic detection after stopping is a separate switch. It downloads a model on first use. A fallback notice means some segments used a candidate language instead of a detection result. Retrying a pending recording reuses its original conditions. For a one-time change, use Transcript (文字起こし) and choose a language or detection with the current candidates.
- The sidebar and separate recording panel show a separate input level for each active source, even with captions off. The arrow opens the meeting. A meter shows recent input, not proof that the audio or text was saved.
- If one source stops while the other keeps recording, check the device and choose **Resume microphone** or **Resume Mac audio** in the main window, recording panel, or menu bar. Dismissing a warning does not resume capture. The new range preserves the time gap and the interruption marker. If all inputs stop, recording ends.
- For a single screenshot, use the camera and drag a region; Esc cancels. During recording choose **Auto screenshots** in the sidebar or separate recording panel, select one window or the entire main display, then confirm. Refresh clears the selection. Live Canvas receives new screenshots when enabled. Stop capture in either window to change the target without stopping audio. A missing window never falls back to the whole display. The red **Stop** button ends the recording, including capture.

## Screenshot processing

Apple Vision recognizes screenshot text on this Mac and resumes unfinished OCR on launch. AI descriptions are paused. Previous upload settings and pending uploads are cleared at startup. Live Canvas sharing is separate.

Edit captions manually in Images (画像). You can remove earlier AI results while keeping local recognition and manually edited captions. Existing summaries and exports are unchanged.

## Editing screenshots

In Images (画像), choose Crop (切り抜く) on the image or in its context menu. Drag to select, move inside the frame, or resize at a corner. Arrow keys adjust by one pixel, Shift by ten; numeric fields use percentages of the original. Esc cancels. Saving reruns local recognition and keeps the original. A changed crop removes automatic results for the old area, not manually edited captions. Copy and save use the saved area. To restore the original, choose 画像全体を使う and save. Review any existing caption separately before sharing.
