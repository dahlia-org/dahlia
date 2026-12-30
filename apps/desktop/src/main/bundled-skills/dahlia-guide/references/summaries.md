# How a summary is made

**Text sent for generation:** meeting title and date, entered participants, notes, saved captions on visible screenshots, and current transcript text with available times and source labels. This is different from Local MCP access: notes are not a Local MCP resource. The old summary, Canvas and chat history are not the meeting text for regeneration.

**Instructions:** the profile, answer language, applicable project instructions, summary prompt and style guide the result. General instructions apply to summaries only when enabled. In Settings → Recording & transcription, select Summary generation in the meeting data processing diagram to choose the default style or override it for one generation. Brief focuses on outcomes, standard groups by topic and detailed includes alternatives and open questions. Talk and timeline styles replace the default minutes prompt with an event prompt, but keep a custom prompt. Edit an exported Markdown file for a standalone copy. To revise a saved summary inside Dahlia, regenerate it or use the authorized Local MCP summary editor.

## Progress and cancellation

Summary activity (要約の進捗) in the main window toolbar follows manual, automatic and batch summaries even on Dashboard. Open it and choose a meeting to go to its Summary tab. Cancel a single run or the whole batch; already saved versions remain. Dismiss a canceled or failed run with Close. Check failed meetings and close the batch result before starting another batch. Returning to a meeting never sends it again. To retry, review the inputs and start a new generation there.

## Screenshots

Generation uses saved captions on visible screenshots. It does not analyze the images or create captions. In Images, copy a screenshot’s Markdown and paste it into regeneration instructions to request an inline image.

## Google Drive

Saving to Drive sends the selected summary, its embedded visible screenshots and rendered diagrams to a new Google Doc. The full finalized transcript goes into a separate tab when available. You can deselect it for a manual export. Use the Summary export menu to check the destination first.

Automatic saving is off by default. If ADC lacks Drive access, enable the Drive and Docs APIs, create a Desktop app OAuth client in Google Cloud and download its JSON. Use Sign in with gcloud in Summary settings to select that file and approve the browser prompt. This updates shared ADC on this Mac. For existing Drive access use Check again. Enable automatic saving before starting a recording, transcription, manual generation or batch. Keep it enabled for the same account through export. Each successful generation saves a new document with the summary, embedded images and full finalized transcript. Turning it off cancels pending sends. Turning it back on applies only to new runs. Use the Summary export menu for any skipped run after checking Drive for an existing document. Documents already created remain in Drive.

## Versions

In a structured summary, select a visible screenshot reference to open the image, then go Back to return. Hidden images are not shown. Edits to an exported file do not change the saved summary. Restoring a version changes the summary, not the meeting title, description or tags. Review or edit the description and tags in Details (⌘6).

Open the model label to inspect recorded generation details. Browsing history does not change the current summary. The Summary menu copies or exports the selected version to Markdown or Drive. Search and whole-meeting export use the current version. Earlier versions remain available. When the app reports a newer version, reread before editing. Do not assume current settings describe an old generation.
