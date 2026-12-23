# How a summary is made

**Text sent for generation:** meeting title and date, entered participants, notes, saved captions on visible screenshots, and current transcript text with available times and source labels. This is different from Local MCP access: notes are not a Local MCP resource. The old summary, Canvas and chat history are not the meeting text for regeneration.

**Instructions:** the profile, answer language, applicable project instructions, summary prompt and style guide the result. General instructions apply to summaries only when enabled. In Settings → Recording & transcription → Summary, choose the default style or override it for one generation. Brief focuses on outcomes, standard groups by topic and detailed includes alternatives and open questions. Talk and timeline styles replace the default minutes prompt with an event prompt, but keep a custom prompt. Edit the saved Markdown directly for a small correction instead of regenerating the whole document.

## Progress and cancellation

Summary activity (要約の進捗) in the main window toolbar follows manual, automatic and batch summaries even on Home. Open it and choose a meeting to go to its Summary tab. Cancel a single run or the whole batch; already saved versions remain. Dismiss a canceled or failed run with Close. Check failed meetings and close the batch result before starting another batch. Returning to a meeting never sends it again. To retry, review the inputs and start a new generation there.

## Screenshots

Summary image analysis is off by default. It does not enable automatic analysis after capture or Live Canvas. When enabled, up to eight images are sampled in time order, excluding hidden and already captioned shots. For a single manual summary, review the cropped previews and destination, deselect images or cancel before sending. Clearing this selection does not remove saved captions, including automatic captions, from the text. Automatic and batch runs do not pause for that review.

The vision step reduces the long edge to at most 1280 pixels, groups duplicates and sends up to four images together. It asks for distinct shared material and visible details rather than cameras, notifications or cursor changes. The summary model receives descriptions, not these image bytes. Partial analysis can still produce a summary. Check the generation details before concluding there were no slides. Explicitly enabled fallback models may receive the same input on a model failure.

## Versions

In a structured summary, select a visible screenshot reference to open the image, then go Back to return. Hidden images are not shown. Editing the body as Markdown creates a new version without structured references; the original remains in history. Restoring a version changes the summary, not the meeting title, description or tags. Review or edit the description and tags in Details (⌘6).

Open the model label to inspect recorded generation details. Browsing history does not change the current summary. Make a version current to use it in search and exports; earlier versions remain available. When the app reports a newer version, reread before editing. Do not assume current settings describe an old generation.
