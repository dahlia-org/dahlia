# デスクトップアプリ（macOS）アーキテクチャ ゼロベースレビューと再設計プラン

- **対象**: GA リリース済みの Swift 製 macOS デスクトップアプリ（`apps/macos/Sources` 配下の 13 ターゲット、`Tools/SearchRankingBenchmark`、および `PiExtension` / `packages/ui` との接続境界）。Server / Private Web / Electron alpha / Desktop v2 は対象外（共有契約の境界のみ扱う）。
- **役割**: 既存実装の維持や改修コストを前提にしないゼロベースのアーキテクチャレビュー結果と、別担当の実装者へ引き渡すための目標アーキテクチャ・データ保護契約・計測駆動のパフォーマンス改善設計・段階的移行計画。
- **実行範囲**: ユーザー指示により Phase 6 の実機手動検証は今回の対象外。自動検証と署名・パッケージ検証は実施する。
- **状態**: Phase 0〜5 の構造変更を実装済み。Phase 6 の層別テスト移設・ガバナンス・自動検証・署名パッケージ検証を完了。実機操作・実機負荷計測は対象外（2026-12-09 時点、基準コミット: `9a0fb7513` / PR #956 マージ直後）。
- **先行計画との関係**: [2026-12-08 デスクトップアプリ再構築計画](2026-12-08-desktop-architecture-review-plan.md)（PR #956）は、単一ターゲット `Dahlia` を 14 の SwiftPM ターゲットへ分離する「第 1 次分割」を完遂した。本計画はその成果を既成事実として追認せず、**現在のコードベース（`apps/macos/Sources` 1,619 `.swift` ファイル / 171,668 行）をゼロベースで再診断し、「シンプルさ（保守性）」「実測に基づく動作速度・応答性（パフォーマンス）」「リリース済みユーザーデータ保護」の 3 軸で洗練させる再設計プラン**である。

### 設計を貫く 4 つの基本方針（ユーザー合意・必須制約）

1. **シンプルさを最優先の保守性指標にする**: **ターゲットは増やさない（既存 14 ターゲット維持・改名なし）**。無用な層追加・プロトコル量産・二重マッパーを避け、**削除は追加に勝る**原則で 51 本の `*+AppDataStore`・互換ファサード・Service Locator・逆依存ハックを削ぎ落とす。
2. **動作速度・体感応答性（パフォーマンス）は必ず実測で判断する**: 明らかな契約違反（MainActor 同期 DB/ファイル I/O、`ScreenshotFileStore` の `busyMode` 欠如）は即修正し、起動最適化・`PreferencesStore` 粒度・`DocumentPersistence` 共有・`ChatSessionEngine` 分離は **Phase 0 で実測ベースラインを取得した上で採否と優先度を決める**。推測で副作用（T3 退行・JSC 直列化・Actor 間再入）を持ち込まない。
3. **リリース済みユーザーデータの保護は非妥協（ただし既存バックアップ機能は低優先・改変可）**: 既存ユーザーの SQLite 本番データ・録音音声 CAF・スクリーンショット原本・Keychain・UserDefaults・`~/.dahlia/` は 1 件も失わない。一方、**既存のバックアップ機能は本格リリースではない暫定実装であり改変可能**なため、過剰な改修・テスト投資は行わず、将来作り直しやすいよう薄く隔離するだけに留める。
4. **段階的に進め、単一の PR にまとめる**: 実装・検証は **Phase 0 〜 Phase 6 の段階（フェーズ単位のコミット＋ゲート検証）** で順次進め、最終的に **1 本の PR** として提出する。単一 PR のレビュー性を守るため、**純粋なファイル移動（`git mv`）と挙動変更のコミットを厳格に分離**する。

---

## 1. エグゼクティブサマリー

PR #956 により、単一ターゲットからの脱却、`ObservableObject` の全廃（`@Observable` 82 箇所へ統一）、`Task.detached` の全廃、UI からの `import GRDB` 禁止、および `.shared` シングルトンの 30+ → 5 箇所への削減は達成された。

一方で、ゼロベースで実コードを精査すると、**① 非 UI サービスの UI 滞留と 2 つの逆依存、② 299 ファイルのフラットドメインと 51 本のラッパー・互換ファサード、③ MainActor 同期 DB/ファイル I/O と削除順序不整合、④ 巨大 God Object と 96.3% のテストモノリス**が中長期の保守性と動作速度を阻害している。

### 現状の定量スナップショット（2026-12-09 実測）

> **計測条件**: 特記ない限り `apps/macos/Sources` または `apps/macos/Tests` 配下の `.swift` ファイルのみを対象とし、`.md`・リソース・`Tools/` は除外。`UserDefaults` の行数は `//` 行頭コメントを除いた `.swift` 内の該当行数。

| 指標 | 実測値 | 保守性・パフォーマンス上の意味 |
| --- | --- | --- |
| Swift ソース総量（`apps/macos/Sources`） | 1,619 ファイル / 171,668 行（13 ターゲット + `Tools/` 1 ターゲット） | ターゲット間の粗密とボイラープレートが極端に偏っている |
| `DahliaUI` の規模と中身 | **678 ファイル / 76,546 行（全体の 44.6%）** | UI 層に純粋な非 UI サービス 38 ファイルと DB 起動処理が滞留 |
| `DahliaUI/Services`（84 ファイル）の内訳 | UI import あり 18 / UI import なし・`@MainActor` or `@Observable` 28 / **純粋な非 UI 38** | 38 ファイルは既存の下位ターゲットへ直接移設可能。28 ファイルは UI 型依存の有無で仕分けが必要 |
| `DahliaDomain` の規模と構造 | **299 ファイル / 29,783 行（サブディレクトリ 0・全フラット）** | AI/録音/アカウント/カレンダーの Store・Keychain・Preferences・JSC・会議中核が 1 フォルダに混在 |
| `*+AppDataStore.swift` ラッパー数 | **51 ファイル** | 11 行クラス `AppDataStore` を隠すためだけの機械的ボイラープレート |
| `DahliaFoundation` の `*Record` 露出 | 56 テーブル中 **30 テーブルは `DahliaStorage` / `DahliaDomain` 外から参照ゼロ** | 内部専用の物理テーブル型まで最下層に公開され、一部は 3 ターゲットに跨る |
| 水平分割された God Object 群 | `ChatSessionEngine` 16 ファイル 3,708 行、`DahliaMCPServer` 11 ファイル 2,819 行、`RecordingSessionController` 9 ファイル 2,545 行、`RecordingStore` 10 ファイル 2,439 行、`ChatSessionModel` 17 ファイル 2,308 行 | 状態と責務が 1 オブジェクトに集中し、SwiftUI 広域再評価・保守困難の温床 |
| `UserDefaults`（`.swift` 非コメント行） | **293 行**（型注釈・引数 126 行 / API 呼び出し・クロージャ生アクセス 167 行） | `PreferencesStore` 外での生アクセスが残存 |
| `NotificationCenter`（`.swift` 出現箇所） | **79 箇所** | 起動順同期やプロセス内ドメインイベントがグローバル通知に依存 |
| テストターゲット偏り（`apps/macos/Tests` 計 490 ファイル / 117,999 行） | `DahliaTests` **445 ファイル / 113,619 行（96.3%）** vs 層別 10 ターゲット計 44 ファイル / 4,154 行（3.5%）+ `WindowHarnesses` 1 ファイル 226 行 | 下位層の変更でもアプリ全体のビルド・テストに引きずられる |

### 再設計の要点（ターゲット増ゼロ、削って、測って、速くする）

1. **ターゲットは 1 つも増やさない（既存 14 ターゲット維持・改名なし・2 バンドル名不変）**:
   新しい中間ターゲット（`DahliaApplication` 等）を UI の下に挟むと、`AppSettings` / `RecordingStore` / `SidebarViewModel` / `MainWindowNavigation` への依存を切るためのプロトコル量産が起き、かえって複雑化する。代わりに **純粋な非 UI 38 ファイルを既存の下位ターゲット（`DahliaAI`, `DahliaRecordingWorkflow`, `DahliaDomain`）へ戻し、DB 起動逆依存は `Dahlia`（または `DahliaDomain`）へ移し、UI に結びついた Coordinator は `DahliaUI/Features/` に整理する**ことで、最小の複雑さで最大の構造純度を得る。
2. **確実な欠陥の即時修正＋全パフォーマンス項目の計測駆動ゲート**:
   - **無条件に即修正（Phase 0）**: `MeetingRepository` / `ProjectWorkspaceService` の MainActor 同期 DB/ファイル I/O の非同期化＋既存 `BatchAudioCleanupService.stageFiles` 統一、`ScreenshotFileStore` の `busyMode` 設定と削除順序反転。
   - **計測してから採否・範囲を決定（Phase 0 で計測 → Phase 1/4 で適用）**: ① 起動各ステップの区間時間（T3 保護のため `ScreenshotStorageMaintenance.compactAtStartup` の `VACUUM` は表示前に固定、遅い処理のみ安全条件付きで後ろ倒し）、② `SingleAccountDataMigration.moveRows` の実コスト、③ `PreferencesStore` の録音中発火頻度、④ `DocumentPersistence` の初期化コスト（共有時のユーザー編集直列化リスクを評価）、⑤ `ChatSessionEngine` の共有 Actor 競合遅延。
3. **ボイラープレートと二重構造の大量削除**:
   51 本の `*+AppDataStore.swift`、`MeetingRepository` 互換ファサード、37 プロパティの `AppPresentationServices`、`Bundle.appModule` 動的探索ハック、30 個の内部専用 Record の最下層露出、同名重複ファイルを削ぎ落とす。
4. **暫定バックアップの割り切り**:
   既存バックアップ機能は暫定実装であり改変可能なため、`DahliaDomain/Backup/` へ薄く隔離するだけに留め、過剰な改修投資はしない。

---

## 2. 現状アーキテクチャのゼロベース診断（保守性 × パフォーマンス × データ保護）

すべての指摘は 2026-12-09 時点の実コードに基づく。

### A. 確実な欠陥（計測を待たず是正すべき事項）

#### A1. MainActor 上の同期 DB 書き込み＋ファイル I/O と音声先行削除（応答性・データ整合）
- **事実と根拠**:
  - `MeetingRepository` は `@MainActor` クラスであり、`deleteMeeting(id:)`（`MeetingRepository.swift:133-140`）・`deleteMeetings(ids:)`（`143-151`）・`renameMeeting`・`addTag`・`removeTag`・`commitMeetingMove` が **`@MainActor` 同期メソッド**のまま残っている。
  - `SidebarViewModel+MeetingManagement.swift:36-83` と `SidebarViewModel+ProjectsAndInstructions.swift:19-217` から、`meetingRepository.deleteMeetingsSafely` / `renameMeeting` / `addTag` / `createInstruction` および `projectWorkspaceService.moveMeeting(s)` / `createProject` / `renameProject` / `reparentProject` / `updateRootProjectType` / `fetchOrCreateRootProject` が MainActor 上で同期実行されている（`ARCHITECTURE.md` の MainActor budget 違反）。
  - さらに `deleteWorkspace` / `deleteMeeting` / `deleteMeetings` は、`BatchAudioCleanupService.deleteFiles` でディスク上の音声ファイルを先に消してから `dbQueue.write` で DB 行を削除している。DB 削除が失敗すると「音声ファイルだけ欠落した不整合な会議レコード」が残る。
  - 安全な 2 段階削除の仕組み（`BatchAudioCleanupService.stageFiles` / `restoreStagedFiles` / `discardStagedFiles`）は既に実装済みで `ProjectOperationsStore` が利用しているため、新規テーブルや起動時掃除を増やさずそこへ揃えるのが最小・安全である。

#### A2. `ScreenshotFileStore` の `busyMode` 欠如と削除順序逆転
- **事実と根拠**:
  - `DahliaStorage/ScreenshotFileStore.swift:22-24` が `FileStore/index.sqlite` をデフォルトの `Configuration()`（`busyMode` 未設定＝競合時即 `SQLITE_BUSY`）で開いている。`dahlia-mcp` の `readOnly` 読取とアプリの書込みが衝突した際に即時失敗しやすい。
  - `ScreenshotFileStore.swift:130-140`（`remove`）はトランザクション内で**先に実ファイルを削除してから `DELETE FROM images`** を実行しており、DB コミット失敗時にファイルだけ消えて index に壊れた行が残る。

---

### B. 計測して最適化対象を見極めるパフォーマンス候補

#### B1. コールドスタートの直列実行（`AppLifecycleCoordinator.initializeServices`）
- **事実と根拠**:
  - `AppBootstrap.start` → `PreparedAppDatabase.prepare` → `AppLifecycleCoordinator.initializeServices`（`AppLifecycleCoordinator.swift:129-208`）が、最初のワークスペース画面を開く前に複数処理を直列 `await` している。
  - **制約（T3 と初回画面依存の厳守）**:
    - `ScreenshotStorageMaintenance.compactAtStartup`（`ScreenshotStorageMaintenance.swift:12-26`）は `barrierWriteWithoutTransaction` 内で `VACUUM` を実行する（通常は `freelist >= 128 MiB` でなければ即 return）。これを画面表示後に回すと `VACUUM` 中に画面読み取りと録音開始 DB transaction（R2）が止まり **T3 と応答性に反する**ため、**必ず表示前（録音・検索ワーカー開始前）に維持する**。
    - 最初の画面が直接依存する処理（サムネイルの `imageProvider.configure`、チャット一覧・復旧の `chat.configureHistory`、バッチ復旧確認の `batch.configureBatchTranscription`、「続ける」まで録音しない復元警告制御）は表示前に完了させる。
    - `SingleAccountDataMigration.moveRows`（`SingleAccountDataMigration.swift:20-25`）は `source == nil` なら `workspaces` への `UPDATE` 1 回のみであり、`source != nil` でも `pragma_table_info` スキャン＋`accountID` 列テーブルへの `UPDATE` に留まる（旧バックアップ復元後にも収束させる意図あり）。
  - **方針**: Phase 0 で各ステップの実行時間（ms）を計測し、**実際に遅延原因であり、かつ初期画面・T3 と独立な処理（例：`googleAccounts.activate`, `calendarProviders.activateAfterAccountMigration`, `BackgroundJobWorker.start`, `DahliaImageBrokerServer.start`, `Housekeeping.start`, レガシー移行バックフィル）だけを画面表示後の並列タスクへ移す**。後ろ倒ししたタスクは必ず `ShutdownCoordinator` が所有し、起動途中の終了要求時にキャンセル＋完了待機する。

#### B2. `PreferencesStore` の単一 `revision` による広域再評価
- **事実と根拠**:
  - `DahliaDomain/PreferencesStore.swift:13, 36, 41, 52` が全設定キーの読み取りを単一の `revision: UInt64` に結合している。`UserDefaults.didChangeNotification` のたびに全 `@Preference` 購読者が再評価される。
  - 一方、設定変更自体はまれな操作であり、実害が出るかは「録音中や通常操作中に `UserDefaults.didChangeNotification`（SDK や自前の頻繁な書込み）がどれだけ発火するか」に依存する。また `MeetingDetectionService.swift:128` と `MenuBarCalendarViewModel.swift:83` が `preferences.observationRevision` を「いずれかの設定が変わった合図」として利用している。
  - **方針**: Phase 0 で通常操作・録音中の `revision` 増加頻度を計測する。頻繁な発火が確認された場合のみ、最小の実装（**setter は該当キーのみ無効化＋外部 `didChangeNotification` は全体無効化、`observationRevision` は後方互換維持または対象キー購読へ移行**）を適用する。またフォールバックでの一時 `PreferencesStore()` 生成（`MainWindowNavigation.swift:121`, `SummaryGenerationSettings.swift:14`）は不要な observer 登録なので除去する。

#### B3. `DocumentPersistence`（JSC スレッド）の要約時都度生成
- **事実と根拠**:
  - `SummaryWorkflowEngine.swift:116` が要約生成のたびに `DocumentPersistence`（専用 `Thread` + `JSContext` + Yjs パース）を生成・破棄している。
  - ただし要約全体の時間は LLM 応答が大半であり、単純に `MeetingDetailStore` と 1 つの JSC スレッド mailbox を共有すると、**要約の `materialize` の後ろにユーザーのノート編集 `commit` が直列で待たされる**（`ARCHITECTURE.md` の「User intent before speculation」に反するおそれ）。
  - **方針**: Phase 0 で `DocumentPersistence` の初期化コストを実測する。微小であれば独立維持（ユーザー編集優先の安全性を優先）し、実測で有意なコストが確認された場合のみ「ユーザー編集優先レーン付き共有」または「要約用アイドルキャッシュ（ノート編集とは別スレッド）」を検討する。

#### B4. 巨大 `@Observable`・IPC スレッド待機・共有 Actor 競合
- `ChatSessionModel`（17 ファイル・2,308 行・60 超プロパティ）と `RecordingStore`（10 ファイル・2,439 行）による View 再評価範囲の肥大化。
- `DahliaImageBrokerServer.swift:118-177` の接続ごと生 POSIX `Thread` + `DispatchSemaphore`（テキスト解決の `.distantFuture` はページごとのネットワーク期限に委ねる意図があり、全体上限の要否はサイズ根拠と合わせて判断）。
- `ChatSessionEngine`（16 ファイル・3,708 行）の共有セッション Actor 競合（Phase 0/4 で負荷計測を先行）。

---

### C. 保守性・責務境界の構造的課題

#### C1. `DahliaUI` への非 UI 滞留と 2 つの逆依存
- `DahliaUI`（678 ファイル・76,546 行＝全体の 44.6%）の `Services/` 84 ファイルのうち **38 ファイルが純粋な非 UI**（UI import も `@MainActor`/`@Observable` もなし：`PiInstaller`, `PiSandbox`, `PiBundle`, `PiPackageService`, `OmnigentService`, `HermesLearning`, `AgentLearningServiceFactory`, `SummaryExportFileWatcher`, `MCPRegistrationCommands`, `TranscriptTranslationService`, `MeetingStartNotificationPlanner` 等）。
- **逆依存①**: `PreparedAppDatabase.swift:18` が `DahliaUI.AppStartupModel.prepareDatabase` を呼び、DB 起動が UI に依存。
- **逆依存②**: `DahliaUI/Utilities/Bundle+AppModule.swift:7-20` が `"Dahlia_Dahlia.bundle"` をファイルシステム上で 5 階層遡って動的探索し、実行ターゲット `Dahlia` に逆依存。`PiBundle` がこれを呼ぶせいで Pi 関連サービス一式が `DahliaUI` に釘付けになっている。
- 残る `DahliaUI/Services` の `@MainActor`/`@Observable` 28 ファイルは、`MeetingLaunchCoordinator`（`RecordingStore`/`SidebarViewModel`/`MainWindowNavigation` 依存）、`SettingsCatalog`（`AppSettings`/`WorkspaceAISettingsModel` 依存）、`MeetingDetectionService`（`AppSettings` 依存）、`MeetingPersistenceService`（`TranscriptStore` 依存）のように UI 型と強く結合しているため、無理に下位新ターゲットへ移すより役割に応じた整理（`MeetingPersistenceService` の永続化本体のみ抽出、UI Coordinator は `DahliaUI/Features/` へ整理）がシンプル。

#### C2. `DahliaDomain`（299 ファイル・フラット）の過密と 51 本のボイラープレート
- `apps/macos/Sources/DahliaDomain/` は **299 ファイル・29,783 行がサブディレクトリなしでフラット配置**、うち 142 ファイルが直接 `import GRDB`。
- AI/Chat/Agent Store、録音永続 Store、ProviderAccount Store、Calendar Store、Keychain、Preferences、Yjs Document、Backup、会議中核が混在。
- `AppDataStore`（11 行）を包むためだけの **`*+AppDataStore.swift` が 51 ファイル**存在し、さらに `MeetingRepository` 互換ファサード（3 ファイル・544 行、23 呼び出し元）が並存。

#### C3. 内部専用 DB Record 30 種の最下層露出と 3 ターゲット分断
- PR #956 の「共有値型は `DahliaFoundation`、GRDB 準拠は `DahliaStorage`」という分離は単純で合理的だが、56 テーブル中 **30 個は `DahliaStorage`/`DahliaDomain` 外から未参照の内部専用レコード**。
- さらに `MeetingRecord.swift` / `TranscriptSegmentRecord.swift` 等は `DahliaDomain/` にも同名ファイルで生 SQL ヘルパを持ち、3 ターゲットへ分断している。

#### C4. Composition Root の過密・AppKit 例外・WebView 分散・動的 MCP・テストモノリス
- `AppContainer.swift`（36 プロパティ・153 行 `init`）、`AppPresentationServices.swift`（37 プロパティ Service Locator）、`AppLifecycleCoordinator.swift`（22 引数）、`AppContainer.swift:227` の `"calendar.selection"` 文字列パッチ。
- `DahliaProviderAccounts`（3 ファイル）と `DahliaCalendar`（2 ファイル）に `import AppKit` 例外が残存。
- 5 系統 WebView に対し共通層 `DahliaWebSurface.swift` が 25 行のみで watchdog・クラッシュ復帰が重複。
- `DahliaMCPServer`（11 ファイル・2,819 行）が `[String: Any]` / `JSONSerialization` の動的辞書処理。
- 非コメント `.swift` 行で `UserDefaults` API 生アクセスが 167 行、`NotificationCenter` が 79 箇所残存。
- `apps/macos/Tests`（490 ファイル / 117,999 行）のうち `DahliaTests` が **445 ファイル / 113,619 行（96.3%）** を占有。

---

## 3. 必須要件：リリース済みユーザーデータの保護契約

### 3.1 死守するリリース済みデータ資産（5 ストア）

| # | ストア / 配置先 | 正本データ | 保護契約 |
| :-: | --- | --- | --- |
| 1 | `~/Library/Application Support/Dahlia/dahlia.sqlite`（+ `-wal`, `-shm`） | Workspace, Project, Meeting, RecordingSession, Transcript（本文分離）, Summary（履歴・本文分離）, Notes/Documents（Yjs）, Screenshots metadata + OCR/Caption, Canvas, Slides/Artifacts, Chat threads/items/runs, Agents/Inbox/Tasks/Timers/Memory/Skills, ProviderAccounts | **v3〜v74 の出荷済みマイグレーションは名前・順序・本文を完全凍結**。`eraseDatabaseOnSchemaChange = false`。新規マイグレーションを追加せず既存スキーマで完結させる |
| 2 | `Application Support/Dahlia/FileStore/`（`index.sqlite` + `local/files/`）および録音音声（CAF / 旧 M4A） | スクリーンショット原本、未処理・保持期間内の録音音声セグメント | 会議/Workspace 削除は既存の **stage → 非同期 DB コミット → discard（失敗時 restore）** へ統一。`ScreenshotFileStore.remove` は DB 削除確定後に実ファイル削除 |
| 3 | macOS Keychain（`service: com.dahlia.app`） | Databricks / Google OAuth トークン、Pi 起動時シークレット環境変数 | キー命名規則・`com.dahlia.app` サービス名・署名/未署名フォールバックを維持 |
| 4 | `UserDefaults`（既定 suite および注入 suite） | 録音・字幕・AI・外観・カレンダー選択・検索・単一アカウント移行マーカー等の設定値 | キー名・型・JSON 形式・既定値・旧値フォールバックを維持し、リファクタリングで設定をリセットしない |
| 5 | `~/.dahlia/pi/` および `~/.dahlia/agents/<folder>/` | Pi サインイン（`auth.json`）、セッション再開ファイル、スキル、`SOUL.md` 等 | 配置・パーミッション（`0700`/`0600`）・`MigrationArchive/SingleAccount` 退避契約を維持 |

### 3.2 絶対に破ってはならない 8 つの不変条件

1. **Frozen Migration 不変性**: `ReleaseSchemaMigrationTests` が列挙する v3〜v74 の識別子・順序・SQL 本文を変更しない。**現行 `*Record` の形状・フィールド変更は Issue #955（Frozen Migration からの現行 Record 依存切り離し）の完了を必須前提**とする。
2. **スキーマ変更ゼロとダウングレード安全**: 本再設計では **新規 DB マイグレーションを追加しない**（新スキーマは旧版アプリで開けなくなるため）。既存スキーマのままコードを洗練させる。
3. **非破壊スキーマ保持**: 廃止された Server Sync / Customer Intelligence / Vector Search の物理テーブル・カラムは削除せず、ランタイムからの隔離のみ行う。
4. **安全な削除順序と非 MainActor 実行**: 会議・Workspace 削除は既存の `BatchAudioCleanupService.stageFiles` → MainActor 外 `dbQueue.write` → `discardStagedFiles`（失敗時 `restoreStagedFiles`）に統一し、`ScreenshotFileStore.remove` は DB 行削除コミット後に実ファイルを削除する。誤削除リスクのある起動時無条件孤立ファイル掃除は導入しない。
5. **T3 録音クリティカルパス不変**: capture callback は短時間・有界・同期・MainActor 非依存を維持し、確定文字起こし・翻訳・録音セグメントの永続化は UI・プレビュー・検索索引・AI を一切待たない。`ScreenshotStorageMaintenance.compactAtStartup`（`VACUUM`）も録音・画面読み取りと競合させない（表示前実行を維持）。
6. **Yjs Document の終了時保全**: 受理済みの Notes 編集が SQLite へ永続化完了するまでアプリ終了を完了させない。
7. **配布 2 バンドル契約の維持**: `Dahlia_Dahlia.bundle` と `Dahlia_DahliaFoundation.bundle` の 2 バンドル名・署名・`dahlia-mcp` 共有・Sparkle 更新互換を維持する。
8. **開発・テストの隔離**: すべての自動テストは `:memory:` または一時ディレクトリのみを使い、`~/Library/Application Support/Dahlia/dahlia.sqlite` を読み書きしない。

### 3.3 既存バックアップ機能の扱い（暫定実装としての割り切り）

既存のバックアップ／復元機能（`BackupService*.swift`, `BackupRestoreStartupProcessor.swift`, `WorkspaceBackupTransfer.swift` 等、計 8 ファイル・1,630 行）は本格リリース前の暫定実装であり、改変可能・優先度低とする：

- **やること**: `DahliaDomain/Backup/` へ薄く隔離して他ドメインとの結合を断つ。最小コストの改善（`BackupRestoreStartupProcessor` 内のファイル毎 `ScreenshotFileStore` 再オープンを 1 インスタンス再利用にする程度）のみ行う。
- **やらないこと**: 暫定バックアップのための 2 段階 FileStore ステージング機構の新設や、専用ゴールデンテストへの過剰投資。

---

## 4. ゼロベース目標アーキテクチャ（ターゲット増ゼロ・シンプル・実測駆動）

### 4.1 設計原則（6 つの軸）

1. **ターゲットは増やさない（既存 14 ターゲット維持・改名なし）**:
   コンパイラで守るべき防波堤は ① `DahliaCapture` の完全独立（T3/T5）、② `DahliaUI` からの DB/GRDB 遮断、③ `DahliaMCP` からの UI/AI/Capture 遮断、④ 配布 2 バンドル契約、の 4 本である。これらは **既存 14 ターゲットのまま**完全に守れる。中間ターゲットを増やすと UI 型依存を切るためのプロトコル量産・アダプタ増を招きシンプルさを損なう。
2. **削除によるシンプル化**:
   51 本の `*+AppDataStore.swift`、`MeetingRepository` 互換ファサード、37 プロパティの `AppPresentationServices`、`Bundle.appModule` 動的探索ハック、30 個の内部専用 Record 露出、重複ファイルを**削除**する。全テーブルの Domain Model 二重化はしない。
3. **明確な責務配置（純粋非 UI は下位へ、UI 結合 Coordinator は Feature フォルダへ）**:
   - `DahliaUI/Services` の **純粋非 UI 38 ファイル** は既存の `DahliaAI` / `DahliaRecordingWorkflow` / `DahliaDomain` へ戻す。
   - **DB 起動処理（`prepareDatabase`）**は `Dahlia`（`PreparedAppDatabase`）または `DahliaDomain` へ移し、UI への逆依存を断つ。
   - **`AppSettings` と UI 結合 Coordinator**（`MeetingLaunchCoordinator`, `SettingsCatalog`, `SettingsUIRouter`, `MeetingDetectionService`）は無理に下位へ引っ剥がさず、`DahliaUI/Features/` 配下の該当 Feature へ整理する（非 UI 層は従来どおり `AppPreferences` を参照するため循環依存ゼロ）。`MeetingPersistenceService` は永続化本体を `DahliaRecordingWorkflow` へ移し、`TranscriptStore`（UI projection）更新は呼び出し側コールバックへ戻す。
4. **リソース解決の正順化（2 バンドル名不変）**:
   `Dahlia_DahliaFoundation.bundle`（L10n + Skills）は `DahliaFoundation` に維持し、実行ターゲット `Dahlia` 所有の `Dahlia_Dahlia.bundle`（`Resources`, `AgentSkills`, `PiExtension`）は Composition Root から `ResourceLocator` として下位へ注入する。`PiBundle` を `DahliaAI` へ移す前提として、`ResourceLocator` 導入を先に行う。
5. **計測に基づくパフォーマンス最適化**:
   起動の後ろ倒し、`PreferencesStore` のキー単位化、`DocumentPersistence` の扱い、`ChatSessionEngine` の分離はすべて Phase 0 の実測結果に基づいて採否を決定する。
6. **最小の公開面変更**:
   既存 `package` 9,824 箇所の一括書き換えは差分が膨大になる割に効果が薄いため行わず、**今回新規に作成・移設するファイルと境界 API に限定して `internal` 優先を徹底する**。

### 4.2 目標モジュールトポロジー（既存 14 ターゲット維持・内部を大幅簡素化）

```text
Layer 4: Executables (Composition Roots & External SDK Adapters)
  ├── Dahlia (App, PreparedAppDatabase[DB起動回収], AppLifecycleStateMachine, ResourceLocator実装,
  │           Sentry, TelemetryDeck, Sparkle, OTel, DahliaImageBrokerServer)
  ├── DahliaMCP (stdio helper, TelemetryDeck) ──→ DahliaMCPServerLib
  └── DahliaSearchRankingBenchmark (dev CLI)

Layer 3: Presentation (SwiftUI / AppKit + UI結合 Coordinator のみ。純粋非UI・DB起動・GRDB 禁止)
  └── DahliaUI
        ├── DesignSystem/  (Typography, Controls, Modals, DahliaWebSurfaceHost [5 WebView 共通ホスト])
        ├── Features/      (垂直 Feature スライス：Recording, MeetingDetail, SidebarSearch,
        │                   Chat, Agents, Calendar, Artifacts, Settings, Workspace)
        └── depends on: Layer 2 + DahliaCapture + DahliaWebSupport + DahliaFoundation (GRDB/Storage 禁止)

Layer 2: Bounded Domain & Feature Engines (既存ターゲット維持・サブディレクトリ整理)
  ├── DahliaDomain (会議中核へスリム化：Workspaces/, Projects/, Meetings/, Transcripts/, Summary/,
  │                 Screenshots/, Search/, Documents/[Yjs+JSC], Access/, Backup/[暫定隔離])
  │     └── depends on: DahliaStorage, DahliaFoundation
  ├── DahliaRecordingWorkflow (RecordingSession 永続化[MeetingPersistenceService 本体回収],
  │                            TranscriptPersistenceWriter, TranscriptTranslationService,
  │                            RecordingAudioStore/Metadata, BatchTranscriptionCoordinator, PostRecordingPipeline)
  │     └── depends on: DahliaCapture, DahliaDomain, DahliaStorage, DahliaFoundation
  ├── DahliaProviderAccounts (ProviderAccount Store, Databricks/Google OAuth, Drive/Volume — AppKit 0件)
  │     └── depends on: DahliaStorage, DahliaFoundation
  ├── DahliaCalendar (Apple/Google Calendar Stores & Cache — AppKit 0件。ProviderAccounts と分離維持)
  │     └── depends on: DahliaProviderAccounts, DahliaStorage, DahliaFoundation
  ├── DahliaAI (PiRuntime/Installer/Sandbox/Bundle[UIから回収], ChatThread/Agent 永続Store,
  │             ChatSessionEngine[計測後に必要部整理], AgentOrchestrator, AgentLearning,
  │             SummaryWorkflowEngine, BackgroundJobWorker)
  │     └── depends on: DahliaDomain, DahliaProviderAccounts, DahliaStorage, DahliaFoundation
  └── DahliaMCPServerLib (型付き JSON-RPC 2.0, MCP Events, Canvas/Slides 画像描画)
        └── depends on: DahliaDomain, DahliaWebSupport, DahliaFoundation  ※SwiftUI 非依存

Layer 1: Storage, Capture & WebSupport
  ├── DahliaStorage (GRDB, DatabaseEngine, Frozen Migrations v3-v74, DatabaseSession[Read/Write],
  │                  30 内部専用 Record 閉鎖 + 26 共有 Record GRDB 準拠, ScreenshotFileStore, Lindera FTS5)
  │     └── depends on: DahliaFoundation, DahliaLindera, GRDB
  ├── DahliaCapture (Mic/System Audio, AEC3, Apple Speech, WhisperKit 言語判定, AutoScreenshot)
  │     └── depends on: DahliaFoundation, DahliaAEC3, WhisperKit  ※DB/UI/AI/Network 依存ゼロ (T3/T5)
  └── DahliaWebSupport (ローカルファイル Scheme Handler — UI と MCP で共有、SwiftUI 非依存のまま独立維持)
        └── depends on: なし

Layer 0: Shared Kernel & Shared Resource Bundle
  └── DahliaFoundation (Core/, Platform/[PreferencesStore, Keychain, AdvisoryFileLock], Media/[libwebp],
                        Values/[共有値型 26 種のみ], Notation/, L10n + ja/en + Skills)
        └── depends on: libwebp（バンドル名 Dahlia_DahliaFoundation.bundle を完全維持）
```

---

## 5. パフォーマンス・保守性を高める横断設計

### 5.1 確実な修正（Phase 0 で即適用）

1. **MainActor 同期 DB/ファイル I/O の根絶＋既存 staging 統一**:
   - `MeetingRepository.deleteMeeting(s)` / `deleteWorkspace`（および `deleteMeeting(s)Safely`、`renameMeeting`, `addTag`, `removeTag`, `createInstruction`、`ProjectWorkspaceService.moveMeeting(s)` / `createProject` / `renameProject` / `reparentProject` / `updateRootProjectType` / `fetchOrCreateRootProject`）から MainActor 同期 DB 書込み・ファイル I/O を排除し、非同期化する。
   - 音声削除は既存の **`BatchAudioCleanupService.stageFiles` → 非同期 `dbQueue.write` → `discardStagedFiles`（DB 失敗時 `restoreStagedFiles`）** へ統一する。
2. **`ScreenshotFileStore` の並行性能・安全順序修正**:
   - `index.sqlite` に `busyMode = .timeout(5)` を設定し、`remove(_:)` を「DB 行削除コミット後 → 実ファイル削除」へ反転する。
   - WAL 化は `readOnly: true` 接続（`dahlia-mcp`）と既存 DELETE モード DB からの切替をテスト検証した上で採否を確定する。
3. **一時 `PreferencesStore()` フォールバック生成の除去**:
   - `MainWindowNavigation.swift:121`、`SummaryGenerationSettings.swift:14` のような一時インスタンス生成（不要な `NotificationCenter` observer 登録）を廃止し、注入インスタンスを使う。

### 5.2 実測に基づく条件付きパフォーマンス最適化（Phase 0 計測 → Phase 1/4 で採否判定）

| 項目 | Phase 0 の計測対象 | 採用条件と安全ガードレール |
| --- | --- | --- |
| **起動後ろ倒し** | `PreparedAppDatabase` と `AppLifecycleCoordinator.initializeServices` の各ステップの実行時間（ms） | **実測で有意な遅延要因かつ、初回画面・T3 非依存の処理のみ**を表示後の並列タスクへ移す。`ScreenshotStorageMaintenance.compactAtStartup`（`VACUUM`）・`imageProvider.configure`・`chat.configureHistory`・`batch.configureBatchTranscription`・復元警告制御は表示前に維持。後ろ倒しタスクは必ず `ShutdownCoordinator` が所有し、起動途中の終了要求でキャンセル＋完了待機する |
| **`SingleAccountDataMigration.moveRows`** | 移行済み通常起動時の `moveRows` 実行時間（ms） | 実測で起動遅延に寄与する場合のみ、復元直後限定スキップを導入。1 ms 未満等で十分安価なら既存の安全設計（毎起動収束）を維持 |
| **`PreferencesStore` キー単位化** | 通常操作・録音中における `revision` 増加回数と `UserDefaults.didChangeNotification` 発火頻度 | 高頻度発火が確認された場合のみ導入。最小実装として「setter は該当キーのみ無効化、外部 `didChangeNotification` は全体無効化」とし、既存の `observationRevision` 利用箇所（`MeetingDetectionService.swift:128`, `MenuBarCalendarViewModel.swift:83`）の動作を壊さない |
| **`DocumentPersistence` 共有検討** | 要約生成時の `DocumentPersistence` 初期化時間（ms）vs 要約全体時間 | 無視できる小ささなら独立維持（ユーザーノート編集の直列化を回避）。有意なコストが確認された場合のみ、ユーザー編集と別レーン／優先度付きでキャッシュする |
| **`ChatSessionEngine` 競合改善** | Always-on 取り込み・学習実行中におけるユーザー対話（ターン受付・ストリーミング・承認応答）の待機遅延（ms） | 実測でボトルネックとなる処理だけを `@concurrent` サービスまたは独立 Actor へ逃がし、状態を持たないヘルパ（プロンプト・履歴整形・ツール検証）を純粋 struct へ抽出 |

### 5.3 永続化ボイラープレート根絶とシンプル Record 隔離

- **`ReadDatabase` / `WriteDatabase` による 51 ファイル削除**:
  `DahliaStorage` が `ReadDatabase`（読み取り＋`ValueObservation`）と `WriteDatabase: ReadDatabase` を公開し、`DatabaseEngine` が準拠する。`AppDataStore`（11 行）・**51 個の `*+AppDataStore.swift`**・`MeetingRepository` 互換ファサードをすべて削除する。
- **内部専用 30 Record の閉鎖（二重マッパー量産なし）**:
  `DahliaStorage`/`DahliaDomain` 外から未参照の 30 Record を `DahliaFoundation` から `DahliaStorage/Records/` の単一ファイルへ移設（形状不変）。共有 26 値型は「値型は `DahliaFoundation`、GRDB 準拠は `DahliaStorage`」を維持し、`DahliaDomain` に漏れた生 SQL ヘルパだけを Store へ回収して 3 ターゲット分断を 0 件にする。

### 5.4 God Object・WebView・MCP・Broker・DI・設定/通知のシンプル化

- **`ChatSessionModel`（17 ファイル・2,308 行）の 5 小モデル解体**: `ChatComposerState` / `ChatTimelineState` / `ChatTurnControlState` / `ChatApprovalState` / 薄い `ChatSessionController` へ分割し、ストリーミングや打鍵時の SwiftUI 再評価を局所化。
- **`RecordingStore`（10 ファイル・2,439 行）と `RecordingSessionController`（9 ファイル・2,545 行）のスリム化**: 5 つの Feature Store（`details`, `batch`, `summaries`, `notes`, `screenshotCapture`）を `RecordingStore` の `lazy var` 子プロパティから独立させ、`RecordingSessionController` の再構成プラン・認識プラン計算を値型プランナーへ抽出。
- **`DahliaMCPServer`（11 ファイル・2,819 行）の型付き JSON-RPC 化**: `[String: Any]` / `JSONSerialization` を `Codable` 型へ置換し、ツールハンドラを構造化。
- **`DahliaImageBrokerServer` の非ブロッキング化**: 生 POSIX `Thread` + `DispatchSemaphore` を有界同時実行の非同期ハンドラへ刷新（テキスト解決のタイムアウト契約は文字起こしサイズに基づき上限有無を明文化）。UID + `proc_pidpath` 検証は維持。
- **5 系統 WebView の共通ホスト `DahliaWebSurfaceHost`（`DahliaUI/DesignSystem/`）**: 非永続構成・外観・watchdog・WebContent 終了時の自動再構築・型付き `WebSurfaceMessage` デコードを 1 箇所へ集約。`DahliaWebSupport`（ローカルファイル Scheme Handler）は SwiftUI 非依存のまま独立維持し `DahliaMCPServerLib` と共有。
- **Scoped DI**: 37 プロパティの `AppPresentationServices` を廃止し、Feature ごとの最小 Scope（`WorkspaceScope`, `RecordingScope`, `ChatScope`, `AgentScope`, `SettingsScope`）のみを注入。`AppContainer` の `swiftlint:disable function_body_length` と `"calendar.selection"` 文字列パッチを撤去。
- **`UserDefaults` 呼び出し境界（`DahliaUI/AGENTS.md` 整合）**: `DahliaFoundation/Platform/` と Frozen Migration 外での `UserDefaults` API 呼び出し・`withDefaults` / `read { defaults in ... }` を 0 件化（テスト注入用 `init` 引数アダプタは規約どおり許容）。
- **`NotificationCenter` 整理**: OS / AppKit / 跨プロセス通知に限定し、プロセス内ドメイン通知を型付き `AsyncStream` / 直接観察へ移行。

---

## 6. 段階的移行ロードマップ（Phase 0 〜 Phase 6・単一 PR 構成）

**PR 運用方針（ユーザー指定）**: 実装作業と検証は **Phase 0 〜 Phase 6 の段階（フェーズ単位のコミット＋ゲート検証）** に分けて順次進め、**最終的に単一の PR としてまとめて提出する**。各 Phase の境界では必ず「ビルド通過・全テスト通過・リリース済みユーザーデータ無傷・配布 2 バンドル署名構成維持」を確認してコミットを区切る。また、**純粋なファイル移動（`git mv`・内容変更なし）と挙動変更のコミットを分離**し、単一 PR のレビュー性を保つ。

```text
Phase 0 (確実な修正：MainActor 同期削除排除・staging 統一・ScreenshotFileStore ＋ 全項目の実測ベースライン取得)
   │
   ▼
Phase 1 (順序厳守：① ResourceLocator 導入＆Bundle.appModule 撤去 → ② 純粋非UI 38ファイル移設＆prepareDatabase 逆依存解消
         → ③ Phase 0 計測に基づく安全な起動最適化＆ShutdownCoordinator 統合)
   │
   ▼
Phase 2 (51 *+AppDataStore & MeetingRepository 全廃 + 内部 30 Record 閉鎖 + Preferences/Keychain を Foundation へ)
   │      ※Record 形状変更を伴う部分は Issue #955 完了が前提
   ▼
Phase 3 (DahliaDomain 299ファイルの適所帰属・サブディレクトリ整理 + AppKit 例外 0 化 + 重複ファイル統合)
   │
   ▼
Phase 4 (ChatSessionEngine 計測ゲート反映 + ChatSessionModel 5小モデル化 + RecordingStore / MCP / Broker 改善)
   │
   ▼
Phase 5 (DahliaUI 垂直 Feature 構造化 + 5 WebView 共通ホスト統合 + Service Locator 廃止 + 設定/通知収束)
   │
   ▼
Phase 6 (DahliaTests 445ファイル層別移設[移動専用コミット] + check-architecture 最終化 + ベースライン比較 + 実機署名ゲート)
```

---

### Phase 0: 確実な欠陥修正＋全パフォーマンス候補のベースライン計測

- **目的**: 計測を待たずに直すべき契約違反（MainActor 同期 I/O・削除順序不整合・FileStore 競合）を修正し、後続 Phase の採否判断と効果検証に使う実測ベースラインを確定する（DB スキーマ変更・新規マイグレーションなし）。
- **具体的な変更**:
  1. **MainActor 同期 DB/ファイル I/O 排除＋既存 staging 統一**:
     - `MeetingRepository.deleteMeeting(s)` / `deleteWorkspace`（および `deleteMeeting(s)Safely`, `renameMeeting`, `addTag`, `removeTag`, `createInstruction`, `ProjectWorkspaceService.moveMeeting(s)` / `createProject` / `renameProject` / `reparentProject` / `updateRootProjectType` / `fetchOrCreateRootProject`）を MainActor 外の `async` 処理へ移す。
     - 音声削除を既存の **`BatchAudioCleanupService.stageFiles` → 非同期 `dbQueue.write` → `discardStagedFiles`（失敗時 `restoreStagedFiles`）** へ統一。
  2. **`ScreenshotFileStore` の強化**:
     - `index.sqlite` に `busyMode = .timeout(5)` を設定し、`remove(_:)` を「DB 行削除コミット後 → 実ファイル削除」へ反転。
     - WAL 化は `readOnly: true` 接続（`dahlia-mcp`）・既存 DELETE モード DB 切替の検証テスト通過を条件として採否を確定。
  3. **一時 `PreferencesStore()` フォールバック生成の除去**（`MainWindowNavigation.swift:121`, `SummaryGenerationSettings.swift:14`）。
  4. **失敗注入回帰テストの追加**:
     - SQLite `BEFORE DELETE ON meetings BEGIN SELECT RAISE(ABORT, 'injected'); END;` トリガで DB 削除失敗を注入し、音声ファイルが元パスへ復元されること・MainActor をブロックしないことを検証。
     - `ScreenshotFileStore` の `readOnly` 並行読取＋書込み（`SQLITE_BUSY` なし）および `BEFORE DELETE ON images` 失敗時の原本残存を検証。
  5. **ベースライン実測（PR 本文へ記録し、Phase 1/4 の条件付き項目の採否を決定）**:
     - 起動各ステップの区間時間（`PreparedAppDatabase`, `SingleAccountMigration.moveRows`, `initializeServices` の各処理）
     - 通常操作・録音中の `PreferencesStore.revision` 増加回数
     - 要約時の `DocumentPersistence` 初期化時間
     - `ChatSessionEngine` の共有 Actor 競合遅延（Always-on 取り込み・学習実行中の対話ターン遅延）
     - `swift build` クリーン＆インクリメンタル時間（`DahliaUI` / `DahliaDomain` / `DahliaCapture`）と、層別テスト vs `DahliaTests` 実行時間
- **完了条件**:
  - 回帰テストが `swift test --experimental-maximum-parallelization-width 4` の集計行で実行・全通過。
  - `CI=true ./scripts/lint.sh`・`apps/macos/scripts/test-responsiveness.sh` 通過、および 5 項目のベースライン実測値記録完了。

---

### Phase 0 の実装・検証記録

- 音声を持つ Meeting / Workspace / Project の削除は共通の `RecordingAudioDeletion` を使い、session lease を保持した staging と DB 失敗時の復元へ統一した。先行削除 API は削除した。未知の session 内ファイルは保持する。
- 会議・Project・Instruction の対象 mutation を MainActor 外へ移し、UI の呼出しを非同期化した。操作中の重複受付を止め、別 Meeting / Workspace へ移動した後の完了結果を表示へ反映しない。
- `ScreenshotFileStore` は5秒の busy timeout、WAL、index commit 後の原本削除を使う。既存 DELETE 方式の index と行を保持した切替、同一プロセスの読み取り専用接続、別プロセスの `sqlite3 -readonly` を検証した。
- WAL 採用の根拠: macOS 26.7.3 の標準 SQLite 3.51.0 で、独立した2接続の並行 read / write が `SQLITE_IOERR_LOCK`（3850、OS errno 9）になる。Dahlia / GRDB を使わない C の最小再現でも確認し、WAL では同じ1万回の並行処理が通過した。busy timeout の延長・テストの直列化・再試行では回避していない。
- 一時的な `PreferencesStore()` フォールバックを除去した。設定キー・値・suite・既定値、既存 DB schema / migration、依存パッケージは変更していない。

検証環境は Xcode の `DEVELOPER_DIR` をプロセス単位で指定し、`--build-system native` を使う。既定の Xcode build system は既存 XCFramework の重複 `module.modulemap` 出力で失敗するため、構成を切り替えている。

| 検証 | 結果 |
| --- | --- |
| 全 Swift テスト（parallelization width 4、ResourceLocator・Pi 基盤移設後） | 3,520 tests / 473 suites、90.232秒、全通過 |
| 応答性スクリプト（画面切替後の保存再試行を含む） | 483 tests / 56 suites、9.796秒、全通過 |
| lint / architecture policy | 通過（policy 17 tests を含む） |
| 配布構成と helper | `test-run-dev.py`・`test-release-scripts.sh`・`test-packaged-mcp.py Dahlia.app` 通過。fixture DB の非変更を確認 |
| ドキュメント検査 | 153 Markdown files、通過 |
| `swift build --build-system native` | 非 UI サービス・OS プリミティブ分離後の Debug build 通過 |
| `./scripts/run-dev.sh --build-only` | ResourceLocator・Pi 移設後の開発用 app / helper の署名検証通過。手動操作は対象外 |

計測点は `ApplicationDiagnostics.performance` の `com.dahlia / Performance` signpost のみを使う。内容・識別子・path を渡さず、telemetry / error sink へ転送しない。

| 計測対象 | signpost |
| --- | --- |
| 起動全体 / durable DB 準備 / service 起動 | `AppStartup` / `PrepareAppDatabase` / `InitializeServices` |
| Google / Calendar 起動 | `ActivateGoogleAccounts` / `ActivateCalendarProviders` |
| VACUUM / 画像 / chat 復旧 / runtime / 検索 / Workspace | `CompactScreenshotStorage` / `ConfigureImageProvider` / `ConfigureChatHistory` / `ConfigureRuntimeContext` / `StartSearchIndexer` / `ConfigureWorkspaces` |
| account 行の収束処理 | `SingleAccountMoveRows` |
| 設定 revision の無効化頻度 | `PreferencesInvalidated` event |
| JSC と document-core script 初期化 | `DocumentCoreInitialization` |
| 対話受付全体 / actor 入場後の準備 | `ChatTurnAdmission` / `ChatTurnPreparation`（差には actor 入場待ちと呼出元への復帰待ちが含まれる） |

署名済み Debug app を `run-dev.sh` で起動し、Time Profiler + os_signpost で1回計測した。プロファイルはこの作業ツリー専用 `.dahlia` で、Workspace / provider は未設定。ビルド・署名時間を以下の区間時間へ含めていない。`AppStartup` はアプリ内の起動処理であり、process launch から描画完了までの cold start 総時間ではない。

| 区間 | 時間 |
| --- | ---: |
| AppStartup | 365.474 ms |
| PrepareAppDatabase | 287.213 ms |
| SingleAccountMoveRows | 1.151 ms |
| InitializeServices | 13.822 ms |
| ActivateGoogleAccounts / ActivateCalendarProviders | 2.868 / 0.559 ms |
| CompactScreenshotStorage / ConfigureImageProvider | 0.179 / 1.693 ms |
| ConfigureChatHistory / ConfigureRuntimeContext | 1.015 / 0.085 ms |
| StartSearchIndexer / ConfigureWorkspaces | 0.260 / 1.031 ms |

起動中の `PreferencesInvalidated` は26件。未設定の空プロファイル1回だけでは通常操作・録音中の頻度を判定できない。文書編集・要約・chat の区間はこの起動では発火しておらず、0 ms と扱わない。

**計測による採否**: 空プロファイルの起動実測では service 起動は13.822 ms、account 行の収束は1.151 msだった。起動後ろ倒しと account 移行スキップを採る根拠は得られず、順序と毎起動の収束を維持する。録音・要約・Always-on 負荷下の測定は実機検証とともに対象外とし、設定通知のキー単位化、DocumentPersistence 共有、ChatSessionEngine の actor 分割は採用しない。これらの推測最適化は完了条件に含めず、計測後に必要性を再判断する。今回の型付き設定アクセス・owner ごとのイベント分離は責務と構成間隔離の変更であり、PreferencesStore の無効化粒度は変えていない。構造変更の現在の検証結果は Phase 6 の表に集約する。

---

### Phase 1: `ResourceLocator` 導入・純粋非 UI 38 ファイル回収・計測に基づく起動最適化

- **目的**: ターゲットを増やさずに `DahliaUI` からの 2 つの逆依存を断ち、純粋非 UI サービスを既存の下位ターゲットへ戻す。Phase 0 の実測に基づき安全な範囲で起動を高速化する。
- **実装済みの境界**: DB 起動準備に加え、翻訳・会議音声検出・開始通知の判定を `DahliaRecordingWorkflow`、Summary ファイル監視と MCP 登録コマンドを `DahliaDomain` に移設した。`MeetingPersistenceService` は `TranscriptStore` を保持せず、開始時の履歴・基準時刻と保存済み session を返す。UI は録音元の projection を保持し、開始・停止・保存再試行の結果を反映する。ResourceLocator は実行ターゲットから Runtime・画面・OAuth 完了ページへ注入した。主画面と独立ウィンドウは同じリソースを使用し、MCP helper も実行ターゲットから描画 URL を渡す。Pi 基盤8ファイルは AI 層へ移設した。テスト専用だった学習サービスの簡易 factory は統合テスト側へ移した。
- **具体的な変更（Pi 関連の移設は ResourceLocator 導入後）**:
  1. **Step 1: DB 起動逆依存の解消**:
     - `AppStartupModel.prepareDatabase` の実体を実行ターゲット `Dahlia`（`PreparedAppDatabase`）または `DahliaDomain` へ移し、`AppStartupModel` は起動状態を表示するだけの薄い UI モデルにする。
  2. **Step 2: `ResourceLocator` 導入と `Bundle.appModule` 撤去**:
     - `DahliaFoundation` に `ResourceLocator`（`Dahlia_Dahlia.bundle` 内の `Resources`, `AgentSkills`, `PiExtension` を解決）を定義し、実行ターゲット `Dahlia` から注入する。
     - `DahliaUI/Utilities/Bundle+AppModule.swift` の 5 階層探索ハックを削除する（これが `PiBundle` 移設の必須前提）。
  3. **Step 3: `DahliaUI/Services` の純粋非 UI 38 ファイル移設（移動コミットと微調整コミットを分離）**:
     - `PiInstaller`, `PiSandbox`, `PiBundle`, `PiPackageService`, `OmnigentService`, `HermesLearning`, `AgentLearningServiceFactory`, `PiProviderConfiguration+Resources`, `AgentAutoReviewSettings+Resources` 等 → `DahliaAI`
     - `TranscriptTranslationService`, `MeetingPersistenceService` の永続化本体（`TranscriptStore` 更新コールバックを呼び出し側へ戻す） → `DahliaRecordingWorkflow`
     - `SummaryExportFileWatcher`, `MCPRegistrationCommands`, `MeetingStartNotificationPlanner` 等 → `DahliaDomain`（または実行ターゲット `Dahlia`）
  4. **Step 4: Phase 0 実測に基づく起動最適化＆ライフサイクル統合**:
     - Phase 0 の区間実測で実際に遅く、かつ初期画面（`imageProvider.configure`, `chat.configureHistory`, `batch.configureBatchTranscription`, 復元警告）および T3（`ScreenshotStorageMaintenance.compactAtStartup` の `VACUUM` は表示前固定）に非依存な処理のみを画面表示後の並列起動へ移す。
     - 後ろ倒しにしたタスクはすべて `ShutdownCoordinator` / `AppLifecycleCoordinator` が所有し、起動途中の終了要求で確実にキャンセル＋完了待機する。
     - `SingleAccountDataMigration.moveRows` と `PreferencesStore` キー単位化は Phase 0 の実測が採用条件を満たした場合のみ適用する。
- **完了条件**:
  - `Bundle.appModule` 参照 = 0 件、`PreparedAppDatabase` → `DahliaUI` 逆依存 = 0 件。
  - 純粋非 UI 38 ファイルの `DahliaUI` からの移設完了。
  - 配布 2 バンドル検証（`test-packaged-mcp.py`, `test-run-dev.py`, `test-release-scripts.sh`）・起動途中終了テスト・全テスト通過。

---

### Phase 2: 永続化ボイラープレート根絶（51 ファイル＆互換ファサード全廃）と内部 Record 閉鎖

**実装済み**: `KeychainService`・`CredentialStore`・汎用 Preferences 型を `DahliaFoundation/Platform/` に移設した。機能固有のキー一覧と serializer は既存の Domain / AI 所有を維持する。バックアップ実装は `DahliaDomain/Backup/` に隔離し、復元元画像を扱う `ScreenshotFileStore` は復元処理内で初回利用時に一度開いて再利用する。内部専用 Record は現コードで参照を再確認した28型を Storage の定義・GRDB mapping の単一ファイルへ統合した。移設前の定義との完全一致を確認し、保存互換性・schema・文書保存の70 tests / 7 suites が通過した。Read/Write capability を導入し、51 ラッパーと AppDataStore を撤廃した。MeetingRepository と層をまたぐ拡張も廃止し、設定・会議・Workspace・削除の caller を機能別 Store へ接続した。Meeting / TranscriptSegment / CalendarEvent / CalendarEventSource の変換・SQL helper は既存 Storage mapping ファイルへ統合した。Record のフィールドと出荷済み migration は変更していない。全体 3,523 tests / 474 suites、lint、19 件の Architecture Policy tests が通過した。

- **前提条件**:
  - 51 本の `*+AppDataStore.swift` 撤廃、`MeetingRepository` 廃止、内部専用 30 Record の**形状不変移設**はそのまま着手可能。
  - **既存 `*Record` のフィールド名・型・形状を変更する作業**は、必ず **Issue #955（Frozen Migration からの現行 Record 依存切り離し）の完了後**に行う。
- **具体的な変更**:
  1. **`ReadDatabase` / `WriteDatabase` 導入と 51 ファイル削除（完了）**: `DahliaStorage` に Read/Write capability を導入し、`AppDataStore` と 51 個の `*+AppDataStore.swift` を全削除する。 実装後は 0 件。SQLite の接続同一性、同期・非同期トランザクションの rollback、既存の監視・復元・削除フェンスを保ち、全体 3,523 tests / 474 suites、lint、18 件の Architecture Policy tests を通過した。
  2. **`MeetingRepository` 完全廃止（完了）**: 残存 23 呼び出し元を集約別 Store へ移行し、`MeetingRepository*.swift` と `DahliaUI/Database/MeetingRepository+ScreenshotSearch.swift` を削除する。
  3. **内部専用 30 Record の `DahliaStorage` 閉鎖＋SQL ヘルパ回収**:
     - `DahliaStorage`/`DahliaDomain` 外から未参照の 30 Record を `DahliaFoundation` から `DahliaStorage/Records/` の単一ファイルへ統合（形状不変）。
     - 共有 26 値型は「値型は `DahliaFoundation`、GRDB 準拠は `DahliaStorage`」を維持し、`DahliaDomain` の同名ファイル上の生 SQL ヘルパを Store へ回収して 3 ターゲット分断を 0 件にする。
  4. **OS プリミティブと暫定バックアップの整理**:
     - `KeychainService`, `CredentialStore`, `PreferencesStore`, `PreferencesAccess`, `PreferenceKey*` を `DahliaFoundation/Platform/` へ移設（ターゲット増なし）。
     - 暫定実装の `Backup*`（8 ファイル）は `DahliaDomain/Backup/` へ薄く隔離し、`BackupRestoreStartupProcessor` のファイル毎 `ScreenshotFileStore` 再オープンを 1 インスタンス再利用へ簡素化するのみに留める。
- **完了条件**:
  - `*+AppDataStore.swift` = **0 ファイル**、`MeetingRepository` = **0 ファイル**、3 ターゲット分断ファイル = **0 件**。
  - `ReleaseSchemaMigrationTests` および全テスト通過。

---

### Phase 3: `DahliaDomain`（299 ファイル）の適所帰属・サブディレクトリ整理と `AppKit` 例外ゼロ化

**実装済み**: 認証ウィンドウ操作を UI の注入 adapter、Calendar の色変換を CoreGraphics へ移し、非 UI の AppKit 例外を 0 件にした。認証・Google Calendar の 107 tests / 4 suites が通過。AI / Chat / Agent、録音・バッチ、Provider、予定書込の永続 Store と共通設定値を77ファイル移設した。録音と要約の両方が使う `RecordingProcessingStore` は Domain に維持し、AI から Capture への依存を避ける。設定・migration・Calendar が共用する Calendar 保存 adapter と Provider の共通値は Foundation に置き、保存形式を維持する。機能 Store の SQL 依存を manifest / import 検査に反映し、MCP の AI / Capture / Calendar 非依存を検証する。移設後の Debug build と全体3,523 tests / 474 suites（86.939秒）が通過。Domain の153ファイルを機能フォルダへ整理し、トップレベルの直置きを0件にした。直接配置の再導入は検査で拒否する。学習設定の保存 adapter と要約の共有 render context は Foundation に集約し、UI の JSONValue alias と履歴変換拡張を除去した。認証・Calendar の UI composition は、その役割が分かる別名へ整理した。

- **目的**: 299 ファイルのフラットモノリス `DahliaDomain` をスリムな会議中核ドメインへ整理し、非 UI ターゲットの `import AppKit` 例外を全廃する。
- **具体的な変更**:
  1. **各既存ターゲットへの Store 適所帰属（改名・逆行統合なし、純移動コミット分離）**:
     - AI / Chat / Agent / Memory / Skill の永続 Store → `DahliaAI`
     - 録音・バッチ文字起こし永続 Store → `DahliaRecordingWorkflow`
     - ProviderAccount Store / 設定 → `DahliaProviderAccounts`
     - Calendar 設定・予定書込 Store → `DahliaCalendar`（`DahliaProviderAccounts` と分離維持）
     - 残る `DahliaDomain`（`Workspaces/`, `Projects/`, `Meetings/`, `Transcripts/`, `Summary/`, `Screenshots/`, `Search/`, `Documents/`, `Access/`, `Backup/`）を機能別サブディレクトリへ整理。
  2. **非 UI ターゲットの `import AppKit` 例外 5 件を 0 件化**:
     - `GoogleSignInAdapter`, `DatabricksProxyGoogleSignInProvider`, `DatabricksOAuthService`, `GoogleCalendarStore` のブラウザ認証ウィンドウ提示を `AuthenticationWindowPresenting` プロトコル注入へ置換。
     - `EventKitMacCalendarEventStore` の色変換を `CGColor`（`CoreGraphics`）へ置換。
  3. **残存する同名重複ファイルの統合**: `AgentLearningSettings`, `CalendarProviderCollection`, `DatabricksOAuthService`, `DatabricksOAuthStorage`, `ChatThreadStore+Presentation`, `JSONValue`, `ObsidianMarkdownSummaryRenderer` 等を単一ファイルへ統合。
- **完了条件**:
  - `DahliaDomain` のトップレベル直置きフラットファイル = 0 件。
  - `check-architecture.py` の `IMPORT_EXCEPTIONS["AppKit"]` = **空（0 件）**。
  - `DahliaMCP` が `DahliaAI` / `DahliaCapture` / `DahliaCalendar` に依存しないことを検証。

---

### Phase 4: 実測ベースの God Object 解体・型安全化・IPC 改善

**実装済み**: 全体テストで異常終了した子プロセスの stderr 取りこぼしを確認した。`AgentProcessTransport` がチャンクごとに Task を作ると EOF が本文の前に actor へ届くため、DispatchIO の直列コールバック内で最大16 KiBの末尾と終了状態を同期して保持する方式へ変更した。待ち時間は延長していない。64 KiB以上の stderr の末尾保持を回帰テストへ追加し、transport の15 tests と全体3,517 tests が通過した。画像 broker は DispatchSource / DispatchIO と所有する resolver Task へ変更した。同時2件の枠はタイムアウト後の未完了処理にも適用し、終了時は resolver を待ってから provider を止める。転送・信頼する helper・全文取得・終了・タイムアウト後の入場制限を含む10 tests / 2 suites と lint が通過した。チャットは入力・履歴・ターン制御・承認の4状態モデルと ChatSessionController へ分割し、入力の直列化・履歴の更新・承認待ちの操作も各状態へ移した。UI とテストは状態モデルを直接参照し、旧プロパティの転送ファサードは残していない。チャット関連556 tests / 70 suites、lint / architecture policy が通過した。RecordingSessionController のソース追加・交換・削除と認識器着脱の判断、音源順序とバッファ方針を RecordingSessionPlanner へ抽出した。実リソースと rollback / drain は controller が所有し、録音関連68 tests / 15 suites が通過した。RecordingStore の5つの Feature Store は構成時に生成して注入し、lazy 子プロパティを撤去した。MCP の JSON-RPC 要求・応答・イベント・ツール入力は Codable の JSONValue に統一し、wire の JSON object 形状と既存ツール契約を維持する。Swift と Pi の bridge method 一覧は共有契約テストで照合する。共有 actor 分割と JSC 共有は、上記の計測による採否に従い実施しない。

- **目的**: Phase 0 の計測結果を踏まえ、共有 Actor 競合・SwiftUI 再評価・MCP 動的辞書・IPC 同期スレッド待機を改善する。
- **具体的な変更**:
  1. **`ChatSessionEngine`（16 ファイル）の計測ベース整理**:
     - Phase 0 の競合負荷計測でボトルネックと特定された処理だけを `@concurrent` サービスまたは独立 Actor へ逃がし、状態を持たないヘルパ（プロンプト・履歴整形・ツール検証）を純粋 struct へ抽出して Actor 本体をスリム化する。
  2. **`DocumentPersistence` の計測ベース判断**: Phase 0 の実測で要約時コストが有意な場合のみ、ユーザー編集と別レーン／優先度制御付きで最適化（微小なら独立維持）。
  3. **`ChatSessionModel`（17 ファイル）の 5 小モデル解体**: `ChatComposerState`, `ChatTimelineState`, `ChatTurnControlState`, `ChatApprovalState`, 薄い `ChatSessionController` へ分割。
  4. **`RecordingStore`（10 ファイル）と `RecordingSessionController`（9 ファイル）のスリム化**:
     - 5 つの Feature Store を `RecordingStore` の `lazy var` 子プロパティから独立させる。
     - `RecordingSessionController` の再構成プラン・認識プラン計算を値型プランナーへ抽出。
  5. **`DahliaMCPServer`（11 ファイル）の型付き JSON-RPC 化**: `[String: Any]` を `Codable` 型へ置換し、ツールハンドラを構造化。
  6. **`DahliaImageBrokerServer` の非ブロッキング化**: 生 `Thread` + `DispatchSemaphore` を有界同時実行の非同期ハンドラへ置換。
  7. **`PiBridgeMethod` ↔ `PiExtension/*.ts` 共有スキーマ契約テスト**の追加と、非フレームワーク境界の **`@unchecked Sendable` 削減**（`Mutex`/`actor` 化）。
- **完了条件**:
  - `apps/macos/scripts/test-responsiveness.sh` と `(cd apps/macos/pi-extension-tests && node --run test)` 全通過。

---

### Phase 5: `DahliaUI` 垂直 Feature 構造化・5 WebView 共通ホスト統合・DI／設定／通知収束

**実装済み**: UI の641ファイルを Features / DesignSystem / Composition へ移設し、横断的な Views・ViewModels・Models・Services・Utilities 配置を除去した。Typography、共通コントロールと WebSurface primitive は DesignSystem に集約した。依存検査と source 参照を新配置へ合わせ、UI モデルの生 UserDefaults 保持を全配置で検査する。ナビゲーションの幅・固定Project・表示設定と設定画面の選択を型付きアクセスへ変更し、保存キーと JSON Data 形式を維持した。関連69 tests / 4 suites が通過。5系統の WebView は DahliaWebSurfaceHost へ統合し、非永続設定・受信元検証・watchdog・後始末・復帰タスクを共有する。文書の保存を伴う復帰と projection の再読込は別の契約を保ち、取消後の旧復帰が新しい処理を解除しない回帰テストを含む100 tests / 15 suites が通過した。AppPresentationServices を削除し、Runtime / Calendar / Recording / Navigation の型付き scope を主画面・メニュー・独立ウィンドウへ渡す。構成グラフは AppBootstrap が保持し、AppContainer の長い initializer とカレンダー設定一覧の文字列パッチを除去した。設定カタログは読み取り closure を正式に受け取り、関連60 tests / 8 suites と全体3,529 tests / 476 suites（85.863秒）、lint / architecture policy が通過した。型付き設定アクセスは Platform と Frozen Migration 外の生 UserDefaults API を0件にし、保存キー・形式・既定値を保持した。モデル一覧は runtime、provider の変更は注入したアカウントディレクトリのイベントへ移し、OS・プロセス間境界以外の NotificationCenter を撤去した。イベントは同期登録し、サインアウトの即時無効化と非同期ハンドラの順序を保つ。

- **目的**: `DahliaUI` を保守しやすい垂直 Feature 構造へ統一し、5 系統 WebView 基盤・Scoped DI・設定/通知配線を収束させる。
- **具体的な変更**:
  1. **`DahliaUI/DesignSystem/` 整理と `DahliaWebSurfaceHost` 統合**: Typography・共通コントロール・Modal・5 系統 WebView 共通ホスト（watchdog・クラッシュ復帰・型付き `WebSurfaceMessage`）を `DahliaUI/DesignSystem/` へ集約。`DahliaWebSupport` は SwiftUI 非依存のまま独立維持し `DahliaMCPServerLib` と共有。
  2. **`DahliaUI` の垂直 Feature スライス再編（移動コミット分離）**: `Views/` + `ViewModels/` + `Models/` + `Services/`（UI 残留分）+ `Features/` の混在を解消し、`Features/Recording/`, `Features/MeetingDetail/`, `Features/SidebarSearch/`, `Features/Chat/`, `Features/Agents/`, `Features/Calendar/`, `Features/Artifacts/`, `Features/Settings/`, `Features/Workspace/` へ統一（`MeetingLaunchCoordinator`, `MeetingDetectionService`, `SettingsCatalog`, `SettingsUIRouter`, `AppSettings` 等の UI 結合コンポーネントも該当 Feature に配置）。
  3. **`AppPresentationServices`（37 プロパティ）廃止と `AppContainer` スリム化**: Feature 別 Scope 注入へ移行し、`AppContainer.swift` の `swiftlint:disable function_body_length` と `"calendar.selection"` 文字列パッチを撤去。
  4. **`UserDefaults` API 生アクセスとプロセス内 `NotificationCenter` の収束**:
     - `DahliaFoundation/Platform/` と Frozen Migration 外での `UserDefaults` API 呼び出し・`withDefaults`/`read { defaults in ... }` を **0 件**化。
     - プロセス内ドメイン通知を型付き `AsyncStream` / 直接観察へ移行し、`NotificationCenter` を OS・跨プロセス境界のみに限定。
- **完了条件**:
  - `AppPresentationServices` 廃止、`AppContainer.swift` の `swiftlint:disable` = 0。
  - 許可境界外の `UserDefaults` API 生アクセス = **0 件**。
  - 5 系統 WebView がすべて `DahliaWebSurfaceHost` 経由でクラッシュ復帰・watchdog テストを通過。

---

### Phase 6: テスト層別移設・ガバナンス最終化・ベースライン比較・実機署名ゲート

**自動検証完了（2026-12-09）**: テストは移動専用コミットと import・fixture 調整コミットに分離した。実体ファイル476件（共有 Support・WindowHarnesses と symlink は除外）のうち DahliaTests は46件、9.7%で、20%以下の目標を満たす。層別テストの上位層 import と依存 manifest、統合テスト比率、型クラスタ総行数、新構造・設定・通知の規則を CI の architecture policy で固定した。ARCHITECTURE・scoped guide・spec・同梱 guide は現在の所有と削除契約へ同期した。設定キー・既定値・カタログの利用者向け契約は維持し、生成済み設定リファレンスの一致も全テストで検証する。

| 最終検証 | 結果 |
| --- | --- |
| Swift 全体（Xcode 指定、native、parallelization width 4） | 3,542 tests / 481 suites、104.979秒、全通過 |
| provider・認証・バックアップ・イベント | 241 tests / 25 suites、1.092秒、全通過 |
| 応答性（同じビルドの `--skip-build`） | 484 tests / 57 suites、8.883秒、全通過 |
| Foundation 単独フィルタ（`--skip-build --filter DahliaFoundationTests`） | 78 tests / 20 suites、2.195秒、全通過 |
| Pi extension（インストール済み Pi の `PI_DIST` 指定） | 177 tests、全通過、skip 0 |
| `CI=true ./scripts/lint.sh` | SwiftFormat・SwiftLint・architecture policy 通過（policy 自体の28 tests を含む） |
| `./scripts/run-dev.sh --build-only` | Debug app・helper のビルドと署名検証通過。アプリの手動操作は未実施 |
| `test-run-dev.py` / `test-release-scripts.sh` | fixture による全検証通過 |
| `test-packaged-mcp.py Dahlia.app` | 署名・初期化・Workspace 読取・移設済み skill 一覧／読取・fixture 非変更、全通過 |
| `node scripts/check-docs.mjs` | 154 Markdown files、通過 |
| 出荷済み migration / `Package.resolved` の基準コミットとの差分 | 0件 |

層別実行時間はコンパイルを含まない。全スイートと Foundation だけでは対象件数が違うため、2.195秒をリファクタ前後の速度向上率へ換算しない。全体の実行時間にも他のビルドとホスト負荷が影響し、以前の82.111秒（3,508 tests）との厳密な性能比較には使わない。

実機の起動再計測、MainActor 最大停止時間、録音中の設定無効化頻度、要約の JSC 初期化、Always-on と対話の競合は今回の除外範囲に残る。実機ゲートを通過したとは扱わない。採用しなかった条件付き最適化を除き、実装・自動検証の未完了項目はない。

- **目的**: `DahliaTests` への 96.3% モノリス集中を解消し、アーキテクチャ規約を CI で固定し、Phase 0 のベースラインに対して速度・ビルド・テスト改善を定量実証する。
- **具体的な変更**:
  1. **`DahliaTests`（445 ファイル）の層別移設（純粋な `git mv` 移動コミットを分離）**: 各ターゲット直属のテストターゲットへ単体テストを移設し、`DahliaTests` には E2E・起動/終了・リリースマイグレーション統合テストのみを残す（目標：20% 以下）。
  2. **`check-architecture.py` 最終化**:
     - 許可境界外での `UserDefaults` API 呼び出し・`withDefaults`/`read { defaults in ... }` の 0 件強制
     - 非 UI ターゲットの `import AppKit` 例外 0 件強制
     - `Bundle.appModule` / `"Dahlia_Dahlia.bundle"` の下位モジュール動的探索禁止
     - `DahliaMCPServerLib` による `SwiftUI` / `DahliaUI` import 禁止
     - 単一型クラスタの拡張ファイル総行数上限チェック（新規悪化防止）
  3. **ドキュメント・同梱スキル同期**:
     - `ARCHITECTURE.md`、`AGENTS.md`（ルートおよび各スコープ）、`docs/spec/` を新構造へ現在形で書き換える。
     - `apps/macos/Sources/DahliaFoundation/Skills/`（`dahlia-guide` 等）の記述にズレがないか確認・更新する。
     - `node scripts/check-docs.mjs` 通過を確認する。
  4. **ベースライン比較レポート作成**: Phase 0 と同一条件で起動時間・MainActor 最大ブロック時間・インクリメンタルビルド時間・層別テスト実行時間を再計測し、単一 PR の本文へ比較表を添付する。
  5. **署名済み実機検証ゲート（最終完了条件）**:
     - `./scripts/run-dev.sh` による署名済み Debug ビルドで以下を手動実機確認する：
       - コールドスタートから最初のワークスペース表示までの体感速度
       - マイク + システム音声のリアルタイム／バッチ録音開始・デバイス切替・正常停止・再文字起こし
       - 会議削除・移動・リネーム時の UI 応答性とデータ整合性
       - 要約生成・Markdown エクスポート・Notes (Yjs) 編集と終了時保存
       - Databricks / Google OAuth サインイン・サインアウト・Keychain 永続化・Calendar 読取
       - AI チャット・Always-on エージェント・Canvas・Slides・`dahlia-mcp` 接続
- **完了条件**:
  - `DahliaTests` 比率が 96.3% → 20% 以下。
  - 全自動テスト（Swift + PiExtension + Architecture Policy + Responsiveness + Release Scripts + Packaged MCP + Docs Check）と `CI=true ./scripts/lint.sh`、ベースライン比較表、および実機ゲート全通過。

---

### Phase 6 のビルド比較

設計基準 `9a0fb7513` と実装 `6746f0b91` を別の一時ソースツリーへ展開し、同じ Xcode・依存 checkout / binary artifact を使い、`swift build --build-system native --disable-automatic-resolution` を計測した。テスト・署名・ネットワーク取得は時間に含めない。clean は依存の取得済み cache を持つがコンパイル成果物のない状態であり、OS の file cache まで消した cold build ではない。

| 処理 | 設計基準 | 実装後 |
| --- | ---: | ---: |
| 全 product の clean build（各1回） | 99.820秒 | 88.765秒 |
| 内容変更なしの全 product build（各1回） | 5.496秒 | 6.103秒 |
| DahliaCapture の1ファイル差分（3回の中央値） | 1.927秒 | 1.984秒 |
| DahliaDomain の1ファイル差分（3回の中央値） | 2.299秒 | 1.877秒 |
| DahliaUI の1ファイル差分（3回の中央値） | 9.590秒 | 9.602秒 |

差分 build は両ツリーの `AutomaticScreenshotCaptureService+Processing.swift`、`MeetingReadStore.swift`、`WebSurfaceWatchdog.swift` に同じコメント1行を加え、`--target <target>` で実行する。元へ戻して再ビルドした後、基準／実装を交互に3回ずつ計測した。保存先フォルダの移設以外は同じファイルを対象にした。表示値はコマンド全体の wall time で、コンパイラの表示する Build complete 時間だけではない。

clean / 内容変更なしは各1回の参考値で、ホスト上の全処理を排他にはしていない。特に基準の clean build には別の検証のホスト負荷が重なっているため、88.765秒との差を速度向上率として主張しない。差分の中央値もこのMacの局所的な観測であり、アプリの起動・録音・UI 停止時間の証明には使わない。

---

## 7. 実装者向けハンドオフガイド

### 7.1 実装時の禁止事項（アンチパターン）

1. **ターゲット増設・過剰抽象化の禁止**: 既存 14 ターゲットを維持する。新ターゲット追加・全テーブル二重マッパー・UI 依存を無理やり剥がすためのプロトコル量産を行わないこと。
2. **計測なしの推測最適化の禁止**: 起動後ろ倒し・`moveRows` スキップ・`PreferencesStore` キー単位化・`DocumentPersistence` 共有・`ChatSessionEngine` 分離は、必ず Phase 0 の実測結果と安全条件（T3・ユーザー編集優先・終了キャンセル）を満たす場合のみ適用すること。
3. **Lint 回避のための水平分割禁止**: `file_length` / `type_body_length` を満たすためだけに同一クラス・actor を `+Part2.swift` 等へ分割しないこと。
4. **互換ファサードの延命禁止**: `MeetingRepository` や `*+AppDataStore` のような移行用ラッパーを作り直さないこと。
5. **Frozen Migration の書き換え＆新規マイグレーション追加禁止**: `apps/macos/Sources/DahliaStorage/Migrations/Frozen/` 配下の v3〜v74 の識別子・順序・SQL は一切変更しないこと。また Issue #955 完了前に現行 `*Record` の形状を変えないこと。本計画ではダウングレード安全のため新規マイグレーションを追加しない。
6. **起動時の無条件な孤立ファイル自動削除禁止**: 録音中・`dahlia-mcp` 参照中のファイルを誤削除する危険があるため、削除は既存 staging 方式（Phase 0）に従うこと。
7. **暫定バックアップへの過剰投資禁止**: 既存バックアップ機能は暫定実装であり改変可能なため、重い改修をスコープに持ち込まないこと。
8. **既存 `package` の無差別な一括書き換え禁止**: 単一 PR の差分肥大化を避けるため、今回新規作成・移設するファイルと境界 API に限定して `internal` 優先を徹底すること。
9. **`swiftlint:disable` / `allowlist` / 外部依存の無断拡大禁止**: 構造違反は設計で直し、外部依存の追加・更新は必ずユーザー承認を得ること。
10. **本番 DB・稼働中アプリへの干渉禁止**: テストで `~/Library/Application Support/Dahlia/dahlia.sqlite` に触れず、プロセス停止に `killall` / `pkill` を使わないこと（`run-dev.sh` の PID のみ使用）。

### 7.2 着手前または該当 Phase 前に確認すべき判断事項

| # | 判断論点 | 本プランの推奨案 | 代替案 | 確認タイミング |
| :-: | --- | --- | --- | --- |
| Q1 | 廃止機能（Server Sync / Customer Intelligence / Vector Search）の物理 DB テーブル・カラムの扱い | **保持したままランタイムから完全隔離**（非破壊・新規マイグレーションなし） | 将来バージョンで明示的な退避＋テーブル再構築マイグレーションを実施 | Phase 2 前 |
| Q2 | Issue #955（Frozen Migration からの現行 Record 依存切り離し）との実施順序 | **内部専用 30 Record の形状不変移設と 51 ラッパー撤廃は先行可。現行 Record の形状・フィールド変更を伴う作業は必ず #955 完了を前提条件とする** | #955 を Phase 2 全体の着手条件にする | Phase 2 前 |
| Q3 | `ScreenshotFileStore/index.sqlite` の WAL 化 | Phase 0 で `busyMode = .timeout(5)` と削除順序反転を確定適用し、**WAL 化は `dahlia-mcp` の `readOnly` 接続・既存 DB 切替の検証結果で採否判定** | `busyMode` のみとし WAL 化は行わない | Phase 0 内 |

### 7.3 単一 PR のコミット運用・検証チェックリスト

#### 単一 PR レビュー性のためのコミット分離ルール
- **移動コミット（Move-only）**: `git mv` によるファイル移動（および最小限の `import` 行追加のみ）は独立コミットにし、コミットメッセージに `[move-only]` を付記する。
- **挙動・設計変更コミット**: ロジック修正・リファクタリング・テスト追加は移動コミットと混ぜず、Phase ごとに独立コミットにする。
- **PR 本文**: Phase 0〜6 の変更サマリーと、Phase 0 vs Phase 6 の実測パフォーマンス比較表を記載する。

#### 各 Phase 完了時・最終 PR 提出前の必須検証コマンド
**exit code 0 だけでなくテスト集計行（実際に意図したテスト数が実行されたこと）**を確認すること：

```bash
swift build
swift test --experimental-maximum-parallelization-width 4
CI=true ./scripts/lint.sh
apps/macos/scripts/test-responsiveness.sh
(cd apps/macos/pi-extension-tests && node --run test)
python3 apps/macos/scripts/test-packaged-mcp.py Dahlia.app # バンドル・MCP に影響する Phase
python3 apps/macos/scripts/test-run-dev.py            # バンドル・ビルドスクリプトに影響する Phase
./apps/macos/scripts/test-release-scripts.sh          # バンドル・署名に影響する Phase
node scripts/check-docs.mjs                           # ドキュメントを更新した Phase
```

> **注意（環境固有）**: Command Line Tools 構成によって `swift test` がテストを実行せず exit 0 で終わる事象があり得るため、出力末尾の `Executed N tests` / Swift Testing 集計行を必ず目視確認すること。

---

## 8. レビューの検証範囲・限界と残余リスク

### 検証した範囲
- `Package.swift`、`ARCHITECTURE.md`、`PRODUCT.md`、各スコープの `AGENTS.md`、`apps/macos/.swiftlint.yml`、`apps/macos/scripts/check-architecture.py`・`lint.sh`・`architecture-allowlist.json`・`build-app.sh`・`run-dev.sh`・`test-packaged-mcp.py`・`test-run-dev.py`。
- 全ターゲット（`apps/macos/Sources` 1,619 `.swift` ファイル、`apps/macos/Tests` 490 `.swift` ファイル）のファイル構成・行数・import グラフ・`@unchecked Sendable`・`swiftlint:disable`・`UserDefaults`（非コメント行の内訳）・`NotificationCenter`・`observationRevision` 参照・重複ファイル名・内部専用 Record 参照・`DocumentPersistence` 生成箇所・`SidebarViewModel` 同期呼び出し・アクセス修飾子の全数集計。
- 主要構造ファイルの実コード精読：`AppContainer.swift`, `AppBootstrap.swift`, `AppLifecycleCoordinator.swift`, `ShutdownCoordinator.swift`, `PreparedAppDatabase.swift`, `AppPresentation.swift`, `AppPresentationServices.swift`, `AppStartupModel.swift`, `AppSettings.swift`, `AppDatabaseManager.swift`, `AppDataStore.swift`, `DatabaseEngine.swift`, `DatabaseProjection.swift`, `BackupService.swift`, `BackupService+Restore.swift`, `BackupRestoreStartupProcessor.swift`, `WorkspaceBackupTransfer.swift`, `ScreenshotFileStore.swift`, `ScreenshotStorageMaintenance.swift`, `SingleAccountMigration.swift`, `SingleAccountDataMigration.swift`, `MeetingRepository.swift`, `MeetingRepository+RecordingWorkflow.swift`, `BatchAudioCleanupService.swift`, `ProjectOperationsStore.swift`, `SidebarViewModel+MeetingManagement.swift`, `MeetingRecord.swift`（3 ターゲット）, `DocumentCoreWorker.swift`, `DocumentPersistence.swift`, `PreferencesStore.swift`, `PreferencesAccess.swift`, `SettingsCatalog.swift`, `SettingsCatalogDomain.swift`, `KeychainService.swift`, `ChatSessionEngine.swift`, `ChatSessionModel.swift`, `RecordingStore.swift`, `MeetingLaunchCoordinator.swift`, `MeetingPersistenceService.swift`, `TranscriptionEventRouter.swift`, `PiRuntimeManager.swift`, `PiBridgeRegistry.swift`, `DahliaImageBrokerServer.swift`, `DahliaMCPServer.swift`, `DahliaWebSurface.swift`, `Bundle+AppModule.swift`, `ReleasedSchema.swift`（該当箇所）。

### 未確認・検証対象外（限界）
- `DahliaUI/Views/` 配下 390 ファイル個別の SwiftUI レンダリング性能・View 階層深さの全行精読（構造・依存・集計のみ実施）。
- `packages/ui`（TypeScript/React/Yjs）および `PiExtension/*.ts` の内部実装の全行レビュー（Swift との契約境界のみ確認）。
- 署名済みアプリでの各機能の手動確認と、録音・要約・Always-on を組み合わせた実機負荷計測。自動検証と空プロファイルの起動実測の範囲は Phase 0・6 の記録を参照する。

### 残余リスク
- **単一 PR での大規模移設に伴う `main` 乖離・レビュー負荷リスク**: Phase 0〜6 を単一 PR にまとめるため、差分規模と `main` との競合リスクが大きくなる。必ず `[move-only]` 移動コミットと挙動変更コミットを分離し、Phase 境界で全自動テスト・lint を通した状態を維持すること（節目で `main` を取り込み、PR 本文に Phase 別サマリーと実測比較表を添付する）。
- **起動後ろ倒し時の未準備操作・終了競合**: Phase 1 で実測に基づき一部起動処理を画面表示後へ移す場合、起動直後の即時操作（録音・チャット・設定）の未準備ガードと、起動途中の終了要求時のキャンセル＋完了待機を統合テストで必ず確認すること。
- **配布・署名・公証パイプラインへの影響**: 既存 14 ターゲットと配布 2 バンドル名を維持する設計としたが、`ResourceLocator` 導入（Phase 1）と Store 移設（Phase 3）では必ず `test-packaged-mcp.py`・`test-run-dev.py`・`test-release-scripts.sh` と署名済みアプリ起動を検証すること。
