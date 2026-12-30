import { processingStages, workspaceStep, workspaceSteps } from "./meeting-processing";
import { settingPages, type SettingsPage } from "../../contract/setting-navigation";
import { colorThemes } from "../../contract/appearance";

const meetingNotifications = "会議検知 会議の開始を通知 通話 マイク使用時の通知 会議の通知方法 ポップアップ 予定の通知 リマインダー meeting detection microphone notifications reminders meeting notification style interactive popup pop-up";

const keywords = {
  general: `表示言語 日本語 英語 display language english japanese 音声 保存期間 retention ${meetingNotifications}`,
  workspace: "回答言語 出力言語 output language",
  connectors: "外部 MCP サービス 接続を管理 一覧を更新 直接追加 external services connectors manage connections",
  connections: "Databricks MCP Unity Gateway アカウント ワークスペース モデル サーバー インポート CLI Codex Claude Code Pi import account workspace",
  runtime: "Pi 内蔵 Bun インストール npm レジストリ 取得先 環境変数 キーチェーン registry environment variables managed runtime",
  chat: "チャットのファイル Chat files 手動タスクのモデル Manual task model AI チャット 実行中の追加送信 待機列 追加指示 Queue Steer chat follow-up クラッシュのあとにチャットを続ける 再起動 復帰 再開 crash restart resume AI 審査モデル 承認 auto review approval OpenJev 事前審査 トリアージ triage カスタム指示 instructions ファイルアクセス 作業フォルダ 追加の許可 アクセス権 読み取りのみ 読み書き セキュリティ 文書 file access working folder directory read write security",
  vision: "画像解析 スクリーンショット 文字認識 Apple Vision OCR screenshots ライブ Canvas vision fallback model",
  recording: `録音元 内蔵マイク 入力音量 サウンド設定 入力機器 Mac の音声 エコー 音声解析 待機時間 初版 確定 発話 自動停止 認識言語の候補 範囲 地域 自動判定 処理場所 端末内 ローカル Apple Speech WhisperKit recording transcription input volume sound settings recognition languages region scope processing location local`,
  subtitles: "録音 認識言語 対象 マイク Mac の音声 発話数 翻訳先 インストール captions subtitles source microphone language translation translate installed",
  screenshots: "録音 主画面 自動撮影 間隔 共有コンテンツ 切り抜き 変化量 参加して録音 会議ウィンドウ 自動選択 screenshot join window",
  appearance: `テーマ 配色 カラーテーマ 色 アクセント ダークモード ライト システム テキストサイズ 文字サイズ フォント チャット 幅 サイドバー 行間 コンパクト メニューバー 今日の予定 予定名 残り時間 カウントダウン theme color scheme accent ${Object.values(colorThemes).join(" ")} dark light font text size sidebar width menu bar countdown`,
  search: "全文検索 辞書 ユーザー辞書 索引 再構築 日本語 CSV Lindera IPADIC NEologd dictionary index rebuild 重み 優先順位 順位 ランキング カスタム 評価 検索例 推奨 再測定 search ranking weights benchmark evaluate examples recommendation ndcg mrr",
  calendar: `アカウント 接続 解除 予定表 選択 複数 取得元 カレンダーソース 絞り込み 終日 不在 未回答 仮承諾 辞退 通話リンク 参加者 自動録音 Mac Google Drive Calendar Sources select calendars filters all day invitations ${meetingNotifications}`,
  meetingLinks: "カレンダー 通話リンク 開く アプリ ブラウザ 参加 既定 Google Meet Zoom Microsoft Teams Slack macOS default browser app join conference",
  permissions: "Mac の音声 権限 許可 マイク 画面収録 撮影 カレンダー システム設定 システムオーディオ privacy permissions system audio microphone screen recording",
  providers: "モデルの表示設定 候補 非表示 モデルの API キー model visibility hidden models model API keys AI と接続 AI connections プロバイダーアカウントを追加 再ログイン Pi SDK 内蔵 Bun 管理版 インストール アンインストール uninstall パス 実行ファイル 環境変数 binary path environment variables provider accounts add ログイン サブスクリプション ChatGPT Subscription OpenAI Anthropic Claude Databricks Unity Gateway ワークスペース URL 詳細設定 Advanced Settings workspace",
  generation: "生成と要約 AI 代替モデル フォールバック 推論強度 要約生成 自動要約 自動保存 Google Drive gcloud ADC 要約スタイル 詳細度 簡潔 標準 講演 セッション イベント時系列 指示 summary fallback model reasoning effort",
  profile: "AI チャット 自己紹介 外部テキストファイル 要約 profile",
  skills: "マイスキル 組み込み 作成 保存 履歴 復元 固定 ロック 保管 skills learn",
  plugins: "Pi npm Git チャット スキル プロンプト パッケージ インストール 追加 削除 実行環境 Web アクセス Web 検索 出典 API キー Node.js pi-web-access skills prompts packages install plugins chat web search API keys",
  mcp: "Local MCP 外部 AI Mac アクセス 読み取り 書き込み 更新 クライアント 登録 公開範囲 配信スキル Claude Codex mcp.json access permissions skills registration",
  storage: "保存場所 storage locations ストレージ 保存先 バックアップ Mac Google Drive Databricks カタログ スキーマ ボリューム Unity Catalog schema volume storage location",
  backup: "会議 保存先 Mac Google Drive Databricks 作成 ファイル 復元 書き出し 保管 読み込み tar.gz backup restore export import",
  diagnostics: "アプリログ 端末内 ログを検索 音声の使用状況 入力 出力 通話検知 デバッグ application log audio activity input output usage debug",
} satisfies Record<SettingsPage, string>;

export type Category = SettingsPage;
export const settingsGroups = [
  {title:"アプリ", hidden:true, pages:["general","appearance","permissions"]},
  {title:"ミーティング", pages:["recording","calendar","meetingLinks"]},
  {title:"Bots", pages:["providers","chat","profile","skills","plugins","connectors","runtime"]},
  {title:"データと接続", pages:["connections","backup","storage","search","mcp"]},
  {title:"サポート", hidden:true, pages:["diagnostics"]},
] as const satisfies readonly {title:string;hidden?:boolean;pages:readonly Category[]}[];

export const detailPages:Partial<Record<Category,Category[]>> = {
  recording:["recording","subtitles","screenshots","generation","vision","workspace"],
};

const parents = new Map<Category,Category>();
for (const group of settingsGroups) {
  for (const root of group.pages) {
    for (const page of detailPages[root] ?? [root]) parents.set(page,root);
  }
}

export function parentPage(page:Category) {
  return parents.get(page) ?? page;
}

const movedPages:Record<string,Category> = {models:"providers", files:"chat", tracing:"diagnostics"};

export function restoredCategory(saved:string|null):Category {
  const page = saved===null ? undefined : movedPages[saved] ?? [...parents.keys()].find(id=>id===saved);
  return page ? parentPage(page) : "general";
}

const selectionKey = (workspace:string) => `settings-category:${workspace}`;

export function savedCategory(workspace:string):Category {
  try { return restoredCategory(localStorage.getItem(selectionKey(workspace))); } catch { return "general"; }
}

export function rememberCategory(workspace:string,page:Category) {
  try { localStorage.setItem(selectionKey(workspace),parentPage(page)); } catch { return; }
}

export const categories = [...parents.keys()].map(id => ({
  id, title: settingPages[id].ja, terms: keywords[id] + (id==="recording" || id==="permissions"
    ? " マイクテスト マイクと音声認識のテスト 音声診断 入力レベル microphone test audio diagnostics speech recognition input level" : ""),
}));

function searchWords(query: string) {
  return query.normalize("NFKC").toLowerCase().trim().split(/\s+/);
}

export function matchesSetupGuide(query: string) {
  const terms = "初期設定ガイド 初期設定を再開 セットアップ setup guide resume onboarding";
  return searchWords(query).every(word => terms.includes(word));
}

export function matchingCategories(query: string) {
  const words = searchWords(query);
  return categories.filter(({ id, title, terms }) => {
    const label = [...processingStages,workspaceStep,...workspaceSteps].find(step=>step.page===id)?.label;
    const text = `${title} ${settingPages[id].en} ${terms} ${label?.ja ?? ""} ${label?.en ?? ""}`.normalize("NFKC").toLowerCase();
    return words.every(word => text.includes(word)) ||
      id==="providers" && words.every(word => "use dahlia-managed pi".includes(word));
  });
}
