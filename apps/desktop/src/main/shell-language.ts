import type { Appearance, DisplayLanguage } from "../contract/appearance";
import { dataFolder } from "../storage/directory";

// The display language lives in the database that failed to open.
export function prototypeDatabaseRecovery(profile: string | undefined) {
  if (profile !== undefined) {
    return "旧試作版のデータを退避して新しく始めるには、Dahlia Bun を終了し、この worktree の apps/desktop で bun run dev --reset-db を実行してください。旧データを開くには対応する旧ビルドが必要です。\n\n" +
      "To archive the old prototype data and start fresh, quit Dahlia Bun. In this worktree’s apps/desktop directory, run “bun run dev --reset-db”. To open the old data, use the matching earlier build.";
  }
  const folder = `~/${dataFolder()}`;
  return `旧試作版のデータです。新しく始めるには Dahlia Bun を終了し、${folder} フォルダ全体を退避してから再起動してください。旧データを開くには対応する旧ビルドが必要です。\n\n` +
    `This data is from an earlier prototype. To start fresh, quit Dahlia Bun, move the entire ${folder} folder aside, then reopen the app. To open the old data, use the matching earlier build.`;
}

const english = {
  "Dahlia Bun について": "About Dahlia Bun",
  "設定…": "Settings…",
  "Dahlia Bun を非表示": "Hide Dahlia Bun",
  "ほかを非表示": "Hide Others",
  "すべてを表示": "Show All",
  "Dahlia Bun を終了": "Quit Dahlia Bun",
  "ファイル": "File",
  "新規ミーティング": "New Meeting",
  "新しい会話": "New Chat",
  "ウィンドウを閉じる": "Close Window",
  "編集": "Edit",
  "取り消す": "Undo",
  "やり直す": "Redo",
  "カット": "Cut",
  "コピー": "Copy",
  "ペースト": "Paste",
  "ペーストしてスタイルを合わせる": "Paste and Match Style",
  "すべてを選択": "Select All",
  "ウィンドウ": "Window",
  "しまう": "Minimize",
  "拡大／縮小": "Zoom",
  "ヘルプ": "Help",
  "診断…": "Diagnostics…",
  "ダイアログを閉じてから再度お試しください。": "Close the dialog and try again.",
  "処理と編集を完了し、ダイアログを閉じてから再起動してください。": "Finish pending work and edits, then close any dialogs before restarting.",
  "アップデートを確認できませんでした。": "Couldn’t check for updates.",
  "操作できませんでした。もう一度お試しください。": "Couldn’t complete this action. Try again.",
  "会議が見つかりません。": "Meeting not found.",
  "Bot のリンクを開けませんでした。": "Could not open the bot link.",
  "準備中": "Preparing",
  "● 録音中": "● Recording",
  "保存中": "Saving",
  "文字起こし中": "Transcribing",
  "処理中の会議を表示": "Show active meeting",
  "Dahlia Bun を表示": "Show Dahlia Bun",
  "新規ミーティングで録音": "Record a new meeting",
  "録音を停止": "Stop recording",
  "字幕ウィンドウを閉じる": "Close floating captions",
  "字幕を別ウィンドウで表示": "Show floating captions",
  "字幕言語 · 今回のみ": "Captions · This recording only",
  "字幕を切り替え中…": "Switching captions…",
  "自動判定": "Auto-detect",
  "字幕をオフ": "Captions off",
  "マイクを再開": "Resume microphone",
  "録音元 · 今回のみ": "Sources · This recording only",
  "録音元を切り替え中…": "Switching sources…",
  "マイクをオフ": "Microphone off",
  "Mac の音声": "Mac audio",
  "システムのデフォルト": "System default",
  "指定した機器（未接続）": "Selected device (disconnected)",
  "選択中のマイク": "Selected microphone",
  "マイク一覧を更新": "Refresh microphones",
  "マイクの取得を再試行": "Retry loading microphones",
  "Mac の音声を再開": "Resume Mac audio",
  "再開中…": "Resuming…",
  "範囲を選択して撮影…": "Capture selection…",
  "文字起こしを中止": "Cancel transcription",
  "今日の予定 · 会議を開く": "Today · Open meeting",
  "今日の予定 · 一部を取得できませんでした": "Today · Some calendars unavailable",
  "会議に参加": "Join meeting",
  "参加のみ": "Join only",
  "録音を開始": "Start recording",
  "閉じる": "Dismiss",
  "予定": "Event",
  "カレンダーの予定": "Calendar event",
  "通話を検知しました": "Call detected",
  "新しい会議として録音できます。": "Record this call as a new meeting.",
  "マイクと Mac の音声": "Microphone and Mac audio",
  "マイクのみ": "Microphone only",
  "Mac の音声のみ": "Mac audio only",
  "参加して録音": "Join and record",
  "会議ウィンドウのみ自動撮影": "Capture only the meeting window",
  "主画面全体を自動撮影": "Capture the entire main display",
  "自動撮影なし": "No automatic screenshots",
  "ライブ Canvas に送信": "Share with Live Canvas",
  "撮影画像を AI に送信": "Send screenshots to AI",
  "会議を開く": "Open meeting",
  "今日の残りの予定はありません": "No more events today",
  "再起動して更新": "Restart to update",
  "アップデートがあります…": "Update available…",
  "アップデートを確認…": "Check for updates…",
  "操作できませんでした。会議の状態をご確認ください。": "Couldn’t complete the action. Check the meeting status.",
  "通話を検知しました。メニューバーから録音できます。": "Call detected. Start recording from the menu bar.",
  "Bot の受信箱に更新があります。": "You have an update in your bot inbox.",
  "Bot の会話に確認待ちの操作があります。": "An action in a Bot chat needs your review.",
  "まもなく会議が始まります。": "Your meeting starts soon.",
  "予定の自動録音を開始しています。メニューバーで停止できます。": "Starting a scheduled recording. Stop it from the menu bar.",
  "予定の自動録音を見送りました。会議の状態を確認してください。": "Scheduled recording skipped. Check the meeting status.",
  "音声の保存期間を短縮": "Shorten audio retention?",
  "期限を過ぎた文字起こし済みの録音は削除されます。元に戻せません。": "Transcribed recordings older than the new limit will be deleted. This can’t be undone.",
  "期間を短縮": "Shorten retention",
  "書き出せなかったファイルがあります": "Some files could not be exported",
  "保存先を確認し、アプリを開き直してもう一度書き出してください。": "Check the destination, reopen the app and export again.",
  "Google Drive に保存中です": "Saving to Google Drive",
  "今終了すると、画像や文字起こしが欠けた文書が残る場合があります。": "If you quit now, the document may be missing images or the transcript.",
  "保存を中断して終了": "Stop Saving and Quit",
  "キャンセル": "Cancel",
  "ローカルアプリを起動しますか？": "Launch this local app?",
  "コードは一時コピーで実行されます。機密情報を含めず、内容を確認したプロジェクトだけを起動してください。": "Code runs in a temporary copy. Only launch projects you have reviewed that contain no sensitive information.",
  "起動": "Launch",
} as const;

export function shellLanguage(choice: Appearance["appLanguage"]) {
  let system: DisplayLanguage = "en";
  const language = () => choice === "system" ? system : choice;
  return {
    language,
    text: (message: keyof typeof english) => language() === "en" ? english[message] : message,
    setChoice(next: Appearance["appLanguage"]) { choice = next; },
    setSystem(next: DisplayLanguage) {
      const previous = language();
      if (next === "ja" || next === "en") system = next;
      return previous !== language();
    },
  };
}

export type ShellLanguage = ReturnType<typeof shellLanguage>;
