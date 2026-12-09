# デスクトップアプリ（macOS）アーキテクチャ ゼロベースレビューと再構築計画

- **対象**: GA リリース済みの Swift 製 macOS デスクトップアプリ（`apps/macos` 配下の `Dahlia`、`DahliaMeetingAccess`、`DahliaFoundation`、`DahliaMCP`、および `PiExtension` と `packages/ui` の接続境界）。Server / Private Web / Electron alpha / Desktop v2 は対象外（共有契約の境界のみ言及）。
- **状態**: Phase 0〜6 の主要な構造変更を実装・自動検証済み（2026-12-09）。UI移管、app/UI/RecordingWorkflow/MCPのGRDB・Storage直接依存撤去、型付き設定・通知、AI actorとFeature Store分割、各層のテストターゲット・依存検査を実装した。全Swift・応答性・lint、署名済みDebug/Release開発ビルド、移設MCPスモークが通過。**lintの最終目標は限定例外を明記して適用済み。署名済み本体の実機ゲートと共有セッションactorの競合負荷検証は未完了であり、全Phase完了とは扱わない**。現在の構造・検証結果・残る完了条件は5章を参照。
- **作成日**: 2026-12-08（基準コミット: `0895c566a` / Dahlia 2.0.5 リリース準備時点）
- **前提**:
  1. **ゼロベース評価**: 既存実装の維持や改修コストの少なさは判断基準にしない。責務の明確化、中長期の保守性、変更容易性、テスト容易性を最大化する目標構造を定める。
  2. **ユーザーデータ保護（必須・非妥協）**: リリース済みアプリであるため、既存ユーザーの SQLite データ、録音音声、スクリーンショット、Yjs Document、バックアップ、Agent/Pi ディレクトリ、Keychain、UserDefaults 設定を一切破壊・欠損させない。なお、**過去に Server Workspace を使っていた利用者は存在しない**（2026-12-08 ユーザー確認）。
  3. **Product Tenets 遵守**: [`PRODUCT.md`](../../PRODUCT.md) の優先順位（T3 録音死守 > T5 スタンドアローン > T2 非 CRM > T4 MCP 委譲 > T1 AI 整理）と [`ARCHITECTURE.md`](../../ARCHITECTURE.md) の Reliability Scope を逸脱しない。むしろ文書規約だった原則を**コンパイラと型システムで構造的に強制する**。
  4. **既存承認済み計画との関係**: [`2026-11-20-macos-responsiveness-rearchitecture.md`](2026-11-20-macos-responsiveness-rearchitecture.md) では P0（計測基盤）・P1（`DatabasePool` 化）・P3（サイドバー/サムネイル/ライブ字幕の応答性改善）・P4（文字起こし WebContentSurface 化）・P5（`task-detached-allowlist`）が完了済みで、残る作業はライブ字幕・ライブ文字起こしの実機計測のみである。同計画で当時見送った P2（`CaptionViewModel` 分割：応答性改善の計測根拠不足）と `createEmptyMeeting`/`materializeDraftMeeting` の非同期化（`DatabasePool` 後は書き込み 1 件待ちとなり 14 箇所の作り直しに見合わない）については、責務分離・中長期保守性・UI 層からの同期 `GRDB` 排除という別軸の観点から本計画で採択した（2026-12-08 ユーザー承認済み、7 章 Q7）。P0・P1・P3・P4・P5 の成果と応答性予算はすべて維持する。

---

## 1. エグゼクティブサマリー

レビュー基準時点の `apps/macos/Sources` は **1,135 ファイル・176,527 行**（テスト別途 439 ファイル・110,356 行）だった。中核の録音・文字起こしパイプライン自体は過去の改善により高い信頼性契約を満たしていたが、急速な機能追加（Always-on エージェント、マルチエージェント、Canvas、Slides、バックアップ刷新、単一アカウント移行、Server 同期廃止）が**単一の巨大なターゲットと少数の神クラス（God Object）の上へ積み増され、ソフトウェア全体の保守性を下げていた**。以下の診断はこの基準時点を指し、現在の実装照合は5章を参照する。

### 現状の定量スナップショット（2026-12-08 計測）

| 指標 | 実測値 | 意味する問題 |
| --- | --- | --- |
| `Dahlia` 単一ターゲット規模 | 約 1,030 ファイル / 14.4 万行 | UI・DB・録音・AI・設定が同一モジュールに混在し、コンパイラによる境界強制がゼロ |
| 最大単一クラス (`CaptionViewModel`) | 5,543 行 / 42 `@Published` / 26 View 参照 | UI 全体の再評価源・責務過密・`ObservableObject` 残存 |
| 最大単一 Actor (`PiChatService`) | 5,109 行（11 ファイル） | 対話・Always-on・Bot・学習・Curator・設定を 1 actor に直列集約 |
| 独自 `.shared` シングルトン参照 | 30+ 種 / 164 ファイル / 542 箇所 | 暗黙の二段階初期化チェーン・グローバル状態によるテスト並列干渉 |
| `GRDB` 直接 import / `dbQueue` 参照 | 239 ファイル / 112 ファイル・1,581 箇所 | `Views/` 11 ファイル・`ViewModels/` 18 ファイルを含む広範なレイヤー貫通 |
| `UserDefaults` / `NotificationCenter` | 55 ファイル・176 箇所 / 36 ファイル・70 箇所 | 設定ストアの 4 重分裂と型なしイベント配線 |
| 観察モデルの混在 | `@Observable` 52 vs `ObservableObject` 17 | Combine と Swift Observation の二重管理 |
| SwiftLint 緩和閾値 / 局所抑制 | `file_length: 2000`, `type_body_length: 3000` / 43 箇所の `disable` | 構造肥大化を止める自動ガードレールが機能不全 |

### 再構築の結論

本計画は以下 6 つの構造転換を段階的に実行する：

1. **SwiftPM マルチターゲット DAG への分解**: `Dahlia` 単一ターゲットを `DahliaFoundation` → `DahliaStorage` / `DahliaCapture` → `DahliaDomain` → `DahliaProviderAccounts` → `DahliaRecordingWorkflow` / `DahliaAI` / `DahliaCalendar` / `DahliaMCPServerLib` → `DahliaUI` → 実行バイナリの DAG に分割し、**録音層の完全独立（T3/T5）**と**UI 層からの DB 直叩き禁止**、および**配布 `.app` の 2 バンドル署名体制維持**をコンパイラとスクリプトで強制する。
2. **`Dahlia` と `dahlia-mcp` のドメイン一本化**: 二重実装されている Project 操作・全文検索・Summary 書き出し・パス検証を `DahliaDomain` に統合し、ドリフトとファイル競合を根絶する。
3. **二段階シングルトン廃止と Composition Root 確立**: 30 超の `.shared` を廃止し、`AppContainer` + `AppLifecycleCoordinator` + `ShutdownCoordinator` で起動・依存注入・終了順序を明示化する。
4. **巨大クラスタの責務解体**: `CaptionViewModel`（5,543 行）を6つのFeature Storeへ、`PiChatService`（5,109 行）をプロセス・共有セッション・取り込み方針・学習の4所有者へ分ける。ユーザー/Agentのターンは共通の `ChatSessionEngine` が所有し、完全な優先度・障害分離は保証しない。共有セッションの競合負荷検証を完了条件に残す。`MeetingRepository`（2,935 行）の永続化は集約別Storeへ移し、互換facadeとファイル削除を伴う横断操作は保持する。
5. **設定・認証・WebView・IPC の共通基盤化**: 4 分裂した設定を 3 層（Preferences / Durable Domain Settings / Credentials）に再編、5 つの WebView を共通 `DahliaWebSurface` に統合、PiExtension IPC をドメイン別型付きレジストリへ置換する。
6. **廃止機能残骸のランタイム撤去とデータ履歴保全の両立**: Server 同期・Dahlia Account・Customer Intelligence・Vector 検索のランタイム残骸を除去しつつ、リリース済みマイグレーション（v3〜v74）と既存ユーザーデータ資産は 100% 保護する。

---

## 2. 現状アーキテクチャの診断（9 つの構造的課題）

### 課題 1: 単一ターゲットによるレイヤー境界の崩壊

- **現状と根拠**:
  - [`Package.swift`](../../Package.swift) は約 1,030 ファイルすべてを単一の executable target `Dahlia` に収めている。
  - フォルダ別 import 集計では、`Views/` 11 ファイル（`WorkspaceHomeView`, `DocumentEditorView`, `MeetingBreadcrumbList` 等）、`ViewModels/` 18 ファイル、`Models/` 17 ファイル、`Services/` 60 ファイル、`Audio/` 2 ファイルが直接 `import GRDB` している。
  - **最下層→最上層の逆依存**: `Database/AppDatabaseManager.swift` が `BackgroundJobWorker(screenshotAnalyzer: ScreenshotAnalysisService())` を生成・所有しており、DB 基盤層が AI/Pi 画像解析に依存している。
  - **Audio/Speech 層の逆依存**: `Audio/BatchAudioStorage.swift` が `AppDatabaseManager.databaseURL` を直接参照し、`Audio/MicrophoneRecognitionTestSession.swift` と `Speech/BatchSpeechRecognizing.swift` が `@MainActor AppSettings.shared` を参照している。さらに Audio/Speech 層が使うプロトコルが `Services/RecordingSessionRuntimeProtocols.swift` に置かれている。
  - **Services/Models 層の UI 結合**: `Services/` 18 ファイル（`SettingsCatalog.swift`, `RecordingCoordinator.swift`, `LiveCanvasCoordinator.swift`, `SettingsToolService.swift` 等）と `Models/` 7 ファイルが `SwiftUI`/`AppKit` または `MainWindowNavigation.shared` / `MainWindowOpener.shared` に依存している。
  - **ディレクトリ役割の形骸化**: `Services/` に 206 ファイルがフラット配置され、`Utilities/` に `ScreenshotImageLoader` や `MainWindowNavigation`、`Models/` に `TranscriptStore`、`Services/` に `LiveSubtitleOverlayService`（AppKit パネル）が混在している。
- **中長期リスク**: 文書ルール（`AGENTS.md`）だけでは依存逆転を防げず、新機能追加のたびに結合度が増大し、変更影響範囲の予測と単体テストが困難になる。

### 課題 2: 2 大 God Object と優先度混在 Actor

- **現状と根拠**:
  - **`CaptionViewModel.swift`（5,543 行・単一ファイル）**: `ObservableObject` で 42 個の `@Published`、約 171 メソッド、約 42 箇所の `Task` を持ち、録音制御・アナライザ準備・バッチ文字起こし確認/復旧・会議読み込み・要約生成（約 880 行）・スクリーンショット・ノート自動保存・クリップボード・パイプライン構築を 1 クラスに同居させている。`ContentView` や `MeetingListSidebarView` など約 26 の View が `@ObservedObject` で丸ごと購読するため、ノート 1 打鍵や進捗更新で広範囲の View 再評価が起きる。`@MainActor` メソッド内での同期 `dbQueue.read`（例: `makeBatchTranscriptionConfirmationDetails`）も残存している。
  - **`PiChatService`（5,109 行・11 ファイル・単一 `actor`）**: 対話チャット、Always-on 取り込み（`+AlwaysOn`）、Dahlia Bot（`+DahliaBot`）、オーケストレーション（`+Orchestration`）、自己学習（`+Learning`）、スキル Curator（`+Curator`）、Optimizer（`+Optimizer`）、カレンダー（`+Calendar`）、設定ツール（`+Settings`）、購読（`+Subscriptions`）がすべて 1 つの actor と約 30 個の共有 mutable `var` に押し込まれている。[`apps/macos/Sources/Dahlia/AGENTS.md`](../../apps/macos/Sources/Dahlia/AGENTS.md) の「優先度の異なる処理を一つの actor に無差別に集約しない」に反する。
  - **`RecordingCoordinator` / `CaptionViewModel` / `RecordingSessionController` / `BatchTranscriptionCoordinator` の 4 層重複**: 録音状態とライフサイクル判定が 4 層に分散している。
  - **`MeetingRepository`（2,935 行・8 ファイル・`@MainActor`）**: `nonisolated let dbQueue: any DatabaseWriter` を公開しているため、呼び出し側が Repository をバイパスして直接 SQL を書く抜け道になっている。
- **中長期リスク**: 1 箇所の変更が意図しないドメインへ波及する（特に `PiChatService` での actor reentrancy による状態競合、および `CaptionViewModel` の MainActor 負荷）。

### 課題 3: 二段階初期化シングルトン地獄と非対称ライフサイクル

- **現状と根拠**:
  - 30 種以上の独自 `.shared` シングルトン（`AppSettings`, `PiChatService`, `WorkspaceAISettingsModel`, `MainWindowOpener`, `ScreenshotContentProvider`, `DatabricksOAuthService`, `PiRuntimeService`, `LiveCanvasCoordinator`, `Housekeeping`, `CalendarSourceCoordinator` 等）が 164 ファイル・542 箇所から直接参照されている。
  - `DahliaApp.initializeApp()`（374–456 行）が、未初期化シングルトン群へ約 20 ステップの手続き的順序で `configure(dbQueue:)` / `activate()` / `NotificationCenter.post` を呼び込む暗黙の初期化グラフになっている。
  - `DahliaApp` 自体が会議検出からの解決・ドラフト作成・録音開始ロジック（`handleDetectedMeeting`, `startTranscriptionForMeeting`, `meetingContext`）を持ち、`@MainActor` 上で `MeetingRepository(dbQueue:)` の同期読み取りを行っている。
  - 終了処理（`AppDelegate.applicationShouldTerminate`）が起動処理と非対称で、`Housekeeping` には `stop()` すら存在せず、`PiChatService` の実行中タスクや `LiveCanvasCoordinator` 等の停止順序も一元管理されていない。
  - グローバル状態共有のため、テスト並列実行時にスイート間干渉が起きる（[`apps/macos/Tests/DahliaTests/AGENTS.md`](../../apps/macos/Tests/DahliaTests/AGENTS.md) 参照）。
- **中長期リスク**: 初期化順序のわずかな変更で起動時クラッシュや無音失敗が発生し、終了時のデータ取りこぼしリスクが高まる。テストのフレーク原因にもなる。

### 課題 4: `Dahlia` アプリと `DahliaMeetingAccess`（`dahlia-mcp`）のドメイン二重実装

- **現状と根拠**:
  - 同一の `dahlia.sqlite` と Workspace ディレクトリを操作するロジックが、`Dahlia` ターゲットと `DahliaMeetingAccess` ターゲットに二重実装されている：
    1. **Project 操作・Summary 移動**: `Dahlia/Services/ProjectWorkspaceService.swift`（973 行）vs `DahliaMeetingAccess/ProjectWorkspaceStore.swift`（1,105 行）。同名のプライベートヘルパー群を持ちつつ、名前検証（トリム有無）やエラー型がすでに乖離している。
    2. **全文検索（FTS5）**: `MeetingRepository+SidebarSearch`（625 行）/ `+ScreenshotSearch` / `+ChatSearch` vs `MeetingAccessStore.queryMeetings` / `queryScreenshots`。
    3. **Summary 書き出しとパス安全性検証**: `WorkspaceSummaryExportService.swift` vs `MeetingSummaryWriteStore.swift`。レンダラーも `StoredSummaryDocumentMarkdownRenderer` / `DahliaFoundation/ObsidianMarkdownSummaryRenderer` / `Dahlia/Services/SummaryRendering/ObsidianMarkdownSummaryRenderer`（同名アダプタ）が併存。
    4. **文字起こし読み出し・Canvas・検索辞書・FileStore パス解決**も両側に重複。
  - さらにアプリ側は WAL `DatabasePool`、`dahlia-mcp` 側は別プロセスの `DatabaseQueue` で同一 DB に書き込むため、ロック・ファイル移動・変更通知のポリシーが 2 箇所に分かれている。
- **中長期リスク**: アプリ UI から行った操作と MCP から行った操作で仕様ドリフトや整合性破壊（ファイル名衝突、シンボリックリンク検証漏れ、検索順位不一致）が継続的に発生する。

### 課題 5: 永続化境界の分散・生 SQL の氾濫・Frozen マイグレーションの Record 結合

- **現状と根拠**:
  - `Database/` 外の約 70 ファイルが直接 `dbQueue.read/write` や生 SQL を実行している。`agent_skill_states`, `jobs_background` は対応する Record 型すらなく、複数サービスに生 SQL が散在している。
  - `recording_archives` の `connectionId IS NULL` 判定など、ローカル/サーバー分岐の SQL が `CaptionViewModel`, `BatchTranscriptionCoordinator`, `RecordingAudioStore` の 3 箇所に重複している。
  - `DatabaseReader` と `DatabaseWriter` の型分離が未完で、読み取り専用コンシューマにも `any DatabaseWriter` が渡されている。
  - `BackgroundJobWorker` が `file_text_bodies`（他ドメインの正本テーブル）を直接書き換えている。
  - **出荷済みマイグレーションの現行 `Record` 型依存**: `AppDatabaseManager.swift` や `MeetingConversationMetricsMigration`, `MeetingSyncMigration`, `SummaryExportsMigration`, `TranscriptActivityMigration`, `TranscriptVersionMigration` 等（および実行時移行ヘルパー `ProjectAppearanceMigration`）が、今後も変更され得る現行の `*Record` 型やその静的 SQL ヘルパーを参照している。現行 Record を改名・改修した際に出荷済みマイグレーションの挙動が意図せず変化するリスクがある。
  - `DocumentPersistence.shared(dbQueue:)` は `dbQueue` を強参照で保持しつつ弱参照マップにキャッシュするグローバルレジストリであり、所有権とライフサイクルが隠蔽されている（なお `dbQueue` への強参照によりアドレス再利用衝突自体は起きないが、DI 境界としては `AppContainer` が明示的に所有すべきである）。
- **中長期リスク**: スキーマ変更時の影響箇所が網羅できず、リリース済み DB でのランタイム SQL エラーや出荷済みマイグレーションの意図しない変質を招く。

### 課題 6: 設定・認証・UI 状態の多層分裂と同期 I/O 混入

- **現状と根拠**:
  - 設定が **4 系統**に分裂している：①`AppSettings`（UserDefaults / 55+ `@AppStorage` / `ObservableObject` で手動 `objectWillChange.send()` 併用）、②`WorkspaceAISettingsModel`（UserDefaults + DB のハイブリッド / `@Observable` シングルトン）、③`agents.settingsJSON`（SQLite）、④Keychain（`KeychainService`）。さらに Views 内に直接 `@AppStorage`（11 ファイル）、アプリ全体で `UserDefaults.standard` 直接参照（55 ファイル・176 箇所）。
  - **計算プロパティでの同期 DB/Keychain 読み取り**: `ProviderAccountDirectory.databricksConnections()` や `ProviderAccount.piProviderID` が、グローバル `AccountsDatabase` Mutex 経由でアクセスごとに同期 I/O を実行する。
  - **二重・三重の保存先**: Project 表示設定（`MainWindowNavigation` の UserDefaults と DB の両方）、有効カレンダーソース（`enabledCalendarSources.local` / `enabledCalendarProviderConnections` / `enabledCalendarSources` の 3 箇所）。
  - **観察・通知の混在**: `@Observable`（52）と `ObservableObject`（17）、Combine（20 ファイル）、型なし `NotificationCenter`（36 ファイル・70 箇所、`notification.object as?` キャスト、UUID 動的通知名）が混在。
  - `MainWindowNavigation.settingsModal: AnyView?` が型消去ビューを状態に保持している。
  - `CalendarProviderCollection.googleStore` に `precondition(connection.service == .googleCalendar)` があり、拡張時にクラッシュする。
- **中長期リスク**: 設定変更の反映漏れ・UI の陳腐化・MainActor ブロック・予測不能な状態リセットが頻発する。

### 課題 7: バックグラウンド実行・要約・Pi IPC の構造的脆さ

- **現状と根拠**:
  - **要約オーケストレーションの所有権不在**: `SummaryService` は `@MainActor` の静的 enum に過ぎず、ジョブキュー・状態管理・バッチ連携が `CaptionViewModel`（880 行）に埋め込まれている。
  - **`Housekeeping` の直列ブロッキング**: ドキュメントでは「長い chore は別タスクへ逃がす」とあるが、`Housekeeping.start` ループは各 chore を直列 `await` しており、`drainAlwaysOn` 内のカレンダー同期や bot 終了待ちが他の毎分 chore を遅延させる。停止メソッドもない。
  - **グローバル録音ロック**: `AgentBackgroundActivity.isRecording` が独立した `OSAllocatedUnfairLock<Bool>` であり、check-then-act の隙間に録音状態が変わり得る。
  - **ドメイン間の不要結合**: `AgentSchedule.parse` が `HermesLearning.failure(...)` を投げて学習モジュールに依存している。
  - **エラー黙殺と接続リトライ**: `PiChatService` の複数箇所で `try? history()` / `try? inboxService()` が失敗を握りつぶしている。また `PiRuntimeService.connect`（213 行目）の generation 変化時の再帰リトライに上限がない（設定世代変更時のみ発生する低頻度経路のため優先度は低いが、有界ループ化が望ましい）。
  - **スキーマレスな PiExtension IPC**: `dahlia.ts` ↔ `PiRPCConnection` ↔ `PiRuntimeService.connect` が `ctx.ui.input("dahlia:<method>", JSON.stringify(payload))` という UI 入力 RPC を間借りした 30 超の文字列 switch で接続されている。
- **中長期リスク**: バックグラウンド障害の無音化、AI 拡張追加時のプロトコル破綻、録音とエージェント処理の競合バグ。

### 課題 8: 廃止機能・移行残骸のコードベース汚染

- **現状と根拠**:
  - **Dahlia Server 同期（2026-11-23 廃止承認済み）**: スキーマに未参照の 11 個の `sync_*` テーブル（`sync_operations`, `sync_transactions`, `sync_dependencies`, `sync_dependency_keys`, `sync_confirmed_relations`, `sync_initial_builds`, `sync_initial_entities`, `sync_relation_history`, `sync_scheduler_state`, `sync_transcript_patch_items`, `sync_reconciliations`）および `workspace_import_destinations` / `local_vault_imports*`、`workspaces` の未読 4 カラム（`accountConnectionId`, `databricksConnectionId`, `syncPullErrorJSON`, `personalUserId`。ただし `accountConnectionId` は現行 `MeetingAccessStore.swift:1078` の `SELECT` で依然参照されている）、`SyncJSON`、`SyncValidationLimits.generated.swift`、`MeetingContentProvider`（空ラッパー化）、`RecordingProcessing.usesServerSummary`、`RecordingArchiveRecord.connectionId` 分岐、`SettingsCatalog` の旧説明文が残存。
  - **未使用の一時テーブル（Workspace 移管フェンス）**: `AppDatabaseManager.configuration()` で接続ごとに作成している一時テーブル `workspace_transfer_fences` は、コード上で作成のみ行われどこからも参照されていない（由来は同期ではなく Workspace 移管フェンス。`ARCHITECTURE.md:329` にも記述が残っている）。
  - **旧名称の残留**: 実テーブルは `provider_accounts` なのに Swift 型は `DahliaAccountConnectionRecord`（既定 `kind = "dahlia"`、未使用の `dahliaServers` 残存）。Summary ファイル監視クラス名が `WorkspaceSyncService` のまま。
  - **Customer Intelligence / Vector Search（EmbeddingGemma）**: 機能廃止後も `EmbeddingGemmaDescriptor`、毎起動実行の `RetiredEmbeddingModelCleanup`、無効化済み `search_documents_vec` が残存（ただし v3–v74 マイグレーション自体はデータ保護のため変更不可）。
  - **単一アカウント移行後の旧構造**: `AppAccount.key == "local"` 固定にもかかわらず、`accountID` や接尾辞キー・毎起動時の移行処理が各所に散在。
  - **認証残骸**: Keychain キー `googleOAuthClientSecretOverride` は削除のみ行われ読み取りゼロ。
- **中長期リスク**: 新規参入者・AI 実装者が廃止済み概念（Server 同期、Dahlia Account、複数アカウント）を現行仕様と誤認し、誤った設計・分岐を増殖させる。

### 課題 9: WebView 5 系統の重複とガバナンスの乖離

- **現状と根拠**:
  - `TranscriptWebSurface`, `ChatWebSurface`, `CanvasWebSurface`, `SlidesWebSurface`, `DocumentEditorView` の 5 つの `WKWebView` がそれぞれ独自にメッセージハンドラ・ローカルバンドル読み込み・テーマ同期・エラー回復を実装している。`TranscriptWebSurface` は非公開 KVC `setValue(false, forKey: "drawsBackground")` を使用。
  - `ReleaseSchemaMigrationTests` のコメント（`v2.0.3`）、`releasedMigrator` のコメント（`v0.24.2`）、実リリースタグ（`v2.0.4` で v74 出荷済み）が不一致。
  - `ARCHITECTURE.md` が Desktop と Server の記述を混在させており、Desktop 単独の現在構造を把握しづらい。

---

## 3. 必須要件：リリース済みユーザーデータの保護契約

再構築のいかなる段階においても、以下の **10 の永続データ資産** に対する不変条件を破ってはならない。実装者は各 Phase の PR でこれらを自動テストで証明する。

### 3.1 保護対象データ資産と不変条件

| # | データ資産 | 実体パス / 保存先 | 不変条件（絶対に守ること） |
| --- | --- | --- | --- |
| D1 | **SQLite 主 DB** | `~/Library/Application Support/Dahlia/dahlia.sqlite`（WAL `-wal`/`-shm`, mode `0600`）+ `.recovered-recordings` | `eraseDatabaseOnSchemaChange = false` を絶対維持。**リリース済みマイグレーション v3〜v74 の識別子・順序・DDL 本文を一切変更しない**（`ReleaseSchemaMigrationTests.shippedMigrationIdentifiers` と `hasExpectedSchema` の `sqlite_master` 照合を保持）。`DevelopmentSchemaHistory` マージ経路と `OrphanedRecordingRecovery` を維持。新規変更は必ず `v75_<purpose>` 以降のフォワードマイグレーションとする |
| D2 | **画像ファイルストア** | `Application Support/Dahlia/FileStore/index.sqlite` および `FileStore/local/files/<fileId>/original` | **ディレクトリ構造と絶対パス規則を変更しない**（エクスポート済み Obsidian Summary Markdown が `file://` 絶対 URL で直接参照しているため）。`file_migration_content` からの旧 BLOB 自動移行経路を維持 |
| D3 | **録音音声ファイル** | `Application Support/Dahlia/BatchAudio/`（`.caf`, `.partial.caf`, 既存 `.m4a`） | `recording_sessions` / `recording_audio_segments` / `recording_archives` との対応、起動時 reconciliation、保持期間パージ、および既存 Local M4A からの再文字起こし互換を維持 |
| D4 | **バックアップと復元** | `Application Support/Dahlia/Backups/Dahlia-*.tar.gz`（Format v5）、`BackupTransfers/`、`Restore/pending-restore.json` | 既存の Format v5 バックアップアーカイブが新アーキテクチャ上でも完全に復元できること。元 DB がリカバリ待ちの間は新規 DB を作らない安全契約を維持 |
| D5 | **Yjs Documents** | SQLite `documents`, `document_updates`, `document_recoveries`, `document_private_copies`, `document_local_archives`, `document_legacy_imports` | バイナリ Yjs チェックポイント・更新ログの互換性と、旧 `meeting_notes` からの変換経路を維持。アプリ終了時の `finishLocalSaves()` バリアを最優先で維持 |
| D6 | **会議・文字起こし・要約・成果物** | SQLite `workspaces`, `projects`, `meetings`, `transcript_segments*`, `summaries*`, `file_text_bodies`, `meeting_canvases`, `artifacts*`, `calendar_events` | 旧 `realtime` セッション、要約バージョン履歴、OCR/Caption 正本（`file_text_bodies`）の読み書き互換を維持。Project 正本は `projects.id` + `parentProjectId` + `name` とし、FSEvents が Project 構造を変更しない不変条件を維持 |
| D7 | **チャット・エージェント・プロバイダー DB** | SQLite `chat_threads`, `chat_items`, `chat_runs`, `agents`, `agent_*`, `provider_accounts` | 既存会話履歴・タスク・タイマー・メモリー・スキル状態・プロバイダー台帳を保持。`provider_accounts` の `kind='dahlia'` 行は削除要件が承認されるまで破壊しない |
| D8 | **ユーザー選択の Workspace フォルダ** | `WorkspaceRecord.path` 配下の Project サブディレクトリと Summary Markdown | 既存ファイル・ディレクトリ配置とリンク構造を破壊しない |
| D9 | **Pi / Agent ホーム** | `~/.dahlia/pi`（`auth.json`, `models.json`, sessions, skills）および `~/.dahlia/agents/<folder>`（`SOUL.md` 等） | 既存の認証情報・セッション・スキル・エージェントホーム配置を維持。パスを変更する場合は冪等な移行＋最低 1 リリースの旧パス保持を必須とする |
| D10 | **Keychain & UserDefaults** | Keychain `service: com.dahlia.app`（`databricksOAuth.*`, `googleProviderAccountSession.*`, `PiLaunchSettings` シークレット等、Data Protection + Legacy fallback）および `UserDefaults.standard` の全既存キー | Keychain のキー名体系とフォールバック挙動を維持。新 `PreferencesStore` 移行時は、既存 UserDefaults キー（`singleAccountMigration.*`, `enabledCalendarSources.local`, `meetingSettings.local`, `accountInferenceSettings.local`, `omnigentConnection.local`, `AppSettings` 全キー等）を透過的に引き継ぎ、アップデート時にユーザー設定を初期化しない |

### 3.2 データ保護の自動検証ゲート（Phase 0 で先行整備）

実装者は Phase 1 のコード変更に着手する前に、以下をテストスイートとして整備し、以後すべての Phase の CI 必須ゲートとする：

1. **多世代 Golden User Data Fixture（v47 / v54 / v67 / v74）**:
   - 利用者は版を飛ばしてアップグレードするため、v74 だけでなく **v47（同期スキーマ前）、v54（開発履歴統合版）、v67（`provider_accounts` 移行前後）、v74（v2.0.4/v2.0.5 相当）** の複数世代を対象にする。
   - **各世代にはその時点で実在したデータ資産のみを含める**:
     - v47: v47 スキーマ DB（Workspace / Project / realtime・batch Meeting / Transcript / Summary / 旧スクショ）＋音声ファイル
     - v54: v54 スキーマ DB（Documents 統合後、FileStore 移行後）＋FileStore 実ファイル＋BatchAudio
     - v67: v67 スキーマ DB（`provider_accounts`・Chat・Agent 学習追加後）＋FileStore＋BatchAudio
     - v74: 現行全テーブル（Multi-Agent + Timers + Inbox + Memory + Canvas + Slides 含む）＋FileStore＋BatchAudio CAF/M4A＋**Format v5 バックアップ `.tar.gz`**＋`UserDefaults` plist＋ダミー `~/.dahlia`
   - **現実的で再現可能な生成方法**: 過去の全リリースタグを古いツールチェインで再ビルドすることは必須にしない。v47 / v54 / v67 の DB は `AppDatabaseManager.migrator.migrate(db, upTo: "<世代識別子>")` で該当世代スキーマを構築し、その時代の代表的な匿名データを投入して生成した固定バイナリを `Fixtures/` にコミットする（v74 は現行リリースビルドで生成した実 Format v5 バックアップ等を含める）。特定リリースの不具合混入検証が別途必要な場合のみ、該当タグから個別に採取する。
2. **多世代アップグレード回帰テスト**:
   - 各世代の Golden Fixture を新アーキテクチャで直接起動 → マイグレーション成功 → 全エンティティ読み取り一致 → 新規録音追記 → 検索ヒット → MCP 読み取り/書き込み → バックアップ作成＆（v74 世代で）旧 Format v5 バックアップ復元、を一気通貫で検証。
3. **非破壊禁止ルール**:
   - 実ユーザーの `~/Library/Application Support/Dahlia/` にはテスト・開発コードから一切触れない（`AppDatabaseManager(path: ":memory:")` または一時ディレクトリのみ）。

---

## 4. ゼロベース目標アーキテクチャ

### 4.1 設計原則（Tenets を構造で強制する）

1. **依存方向のコンパイラ強制**: SwiftPM ターゲットの依存グラフ（DAG）でレイヤー違反をコンパイルエラーにする。
2. **録音クリティカルパスの物理隔離（T3 / T5）**: `DahliaCapture` ターゲットは `GRDB`, `SwiftUI`, `AppKit`, `DahliaAI`, `DahliaCalendar` に一切依存しない。
3. **アプリと MCP の単一ドメインコア（T1 / T4）**: `Dahlia` と `dahlia-mcp` はどちらも `DahliaDomain` を呼び出す薄いクライアントとし、ドメインロジックの二重実装を禁止する。
4. **Make Illegal States Unrepresentable（機能シングルトン廃止）**: 機能の依存はコンストラクタ注入し、二段階初期化（`configure()` 待ち）を根絶する。プロセス単位の欠落許容な診断adapterのみ、5章の限定例外とする。
5. **読み取りと書き込みの型分離**: UI 表示・検索・観測は `any DatabaseReader` ベースの `ReadStore` のみを使い、書き込みキューと物理的に分離する。
6. **実行方針と状態所有者の分離**: 録音・取り込み・学習は別オーナーに分離する。ユーザーとAgentが共有するスレッドのターン・承認・中断には単一のセッション所有者を置く。actorを優先度キューと見なさず、取り込みや学習の完了を対話の受付条件にしない。競合時の応答性は別途検証する。
7. **観測モデルの統一**: UI 状態は `@MainActor @Observable` に一本化し、`ObservableObject` / `@Published` とアプリ内イベントの型なし通知を廃する。OS・プロセス間・認証プロトコルとの通知変換は境界adapterに限定する（5章の判断基準）。

---

### 4.2 SwiftPM ターゲット分割（6 層 Target DAG）

`Package.swift` を以下の **6 層（Level 0〜5）DAG** に再編する（矢印は依存方向、`→` の左が右に依存）。

```text
[Level 5: Executables & Presentation]
  Dahlia (app) ──→ DahliaUI ──→ DahliaAI, DahliaCalendar, DahliaRecordingWorkflow,
      │                         DahliaCapture, DahliaProviderAccounts, DahliaDomain, DahliaFoundation, DahliaWebSupport
      │              (※GRDB / DahliaStorage 直接依存禁止)
      └──→ Sparkle, Sentry, TelemetryDeck (アダプタ隔離)

  dahlia-mcp (cli) ──→ DahliaMCPServerLib ──→ DahliaDomain, DahliaFoundation, DahliaWebSupport
      └──→ TelemetryDeck (アダプタ隔離)     (※Capture / ProviderAccounts 非依存)

  dahlia-search-ranking-benchmark (開発用・読取専用cli) ──→ DahliaDomain, DahliaStorage, GRDB

[Level 4: Feature & Workflow Engines (画面状態・描画を所有しない。OS adapterは下記の限定例外)]
  DahliaRecordingWorkflow ──→ DahliaCapture, DahliaDomain, DahliaFoundation
  DahliaAI                ──→ DahliaDomain, DahliaProviderAccounts, DahliaFoundation
  DahliaCalendar          ──→ DahliaDomain, DahliaProviderAccounts, DahliaFoundation, EventKit, AppKit (OS adapterのみ)
  DahliaMCPServerLib      ──→ DahliaDomain, DahliaFoundation, DahliaWebSupport, WebKit (画像描画のみ)
  DahliaWebSupport        ──→ Foundation, WebKit (UI / MCP 共通のファイルscheme adapter)

[Level 3: Provider Auth & Remote Adapters]
  DahliaProviderAccounts  ──→ DahliaDomain, DahliaFoundation, Network, CryptoKit, AppKit (ブラウザー認証adapterのみ)
                              (Databricks OAuth, Google Sign-In, 認証付き Drive/Volume ストレージ)

[Level 2: Shared Domain Core (App & MCP 共通正本 — Audio/Speech/Network 依存ゼロ)]
  DahliaDomain            ──→ DahliaStorage, DahliaFoundation, JavaScriptCore

[Level 1: Persistence & Capture Primitives (互いに独立)]
  DahliaStorage           ──→ DahliaFoundation, GRDB, GRDBSQLite, DahliaLindera
  DahliaCapture           ──→ DahliaFoundation, DahliaAEC3, WhisperKit,
                              AVFoundation, CoreAudio, ScreenCaptureKit, Speech
                              (※GRDB / SwiftUI / AI / Calendar / AppSettings 依存ゼロ)

[Level 0: Pure Foundation (外部依存は libwebp のみ)]
  DahliaFoundation        ──→ libwebp (+ 共通ローカライズ / Skills / 基盤 Resources)
```

#### 各ターゲットの責務と厳守ルール

| ターゲット | 主な責務 | 許可される主要依存 | 禁止される依存 |
| --- | --- | --- | --- |
| **`DahliaFoundation`** | `UUIDv7`, `TypeID`, `PublicIDWire`, `JSONValue`, `DahliaApplicationSupport`（パス解決）, `AppLogger`, **`L10n`（共通ローカライズ）**, **`RecordingActivity`（録音状態値型・購読プロトコル）**, **`PostRecordingSummaryTrigger`（録音後処理からの要約委譲プロトコル）**, **`ErrorReporting` / `UsageTelemetryRecording` プロトコル**, `SummaryDocument` / `MeetingCanvas` / `Slides` 純粋モデル＆Markdown Renderer, `ImageEncoder` (libwebp), `CalendarAttendeeNormalizer`, `ScheduleParser`, 同梱 Skills/JSON Resources | `Foundation`, `libwebp` | `GRDB`, `SwiftUI`, `AppKit`, `AVFoundation`, `Speech`, `Sentry`, `TelemetryDeck` |
| **`DahliaStorage`** | `DatabaseEngine`（WAL `DatabasePool` 構築・接続管理のみ、Worker 非所有）, `Migrations/Frozen/`（v3–v74 不変隔離）, `Migrations/Forward/`（v75+）, 全テーブル Record 型（集約の問い合わせ・変更SQLはDomain Storeが所有）, `DatabaseReader`/`DatabaseWriter` 境界, `FileStore`（`ScreenshotFileStore`）, `WorkspaceMutationLock`, `CrossProcessChangeNotifier` | `DahliaFoundation`, `GRDB`, `DahliaLindera` | `SwiftUI`, `AppKit`, `DahliaAI`, `DahliaCapture`, `Speech`, `EventKit` |
| **`DahliaCapture`** | 物理キャプチャ（Mic / SystemAudio + AEC3）, `AudioSourcePipeline`, `AudioFrameRouter`, `SegmentedAudioSourceWriter`, `LiveAudioFrameWorker`, `SpeechTranscriberService`, `BatchSpeechTranscriberService`, `WhisperKitBatchLanguageDetector`, `RecordingSessionController`, `TranscriptionEventPipeline`, `AutomaticScreenshotCaptureService`（フレーム取得・差分検知・WebP 変換まで） | `DahliaFoundation`, `DahliaAEC3`, `WhisperKit`, Apple Audio/Speech/SCKit | `GRDB`, `DahliaStorage`, `SwiftUI`, `DahliaAI`, `DahliaCalendar`, `UserDefaults` |
| **`DahliaDomain`** | アプリと MCP の共通ドメインサービス（二重実装を一本化）：`WorkspaceStore`, `WorkspaceReadStore`, `ProjectDomainService`, `ProjectWorkspaceService`（削除・退避・復元workflow）, `MeetingReadStore` / `MeetingWriteStore`, `MeetingRepository`（互換facade・横断削除）, `TranscriptWriteStore` / `TranscriptPageLoader` / `FullTranscriptLoader`, `SummaryExecutionStore` / `SummaryHistoryStore` & `SummaryExportService`, `SearchQueryService` & `SearchIndexStore`, `TextContentAccess`, `ScreenshotReadStore` / `ScreenshotWriteStore`, `DocumentPersistence`（Yjs / JSC）, `RecordingAudioMetadataStore`（SQLite メタデータ）, `MeetingCanvasStore`, `SlidesArtifactStore`, `BackupService` & `BackupRestoreProcessor`, `PreferencesStore`, `CredentialStore`（Keychain）, `ProviderAccountRegistry`, `ChatThreadStore`, `AgentDirectoryStore` / `AgentInboxService` | `DahliaStorage`, `DahliaFoundation`, `JavaScriptCore` | `SwiftUI`, `AppKit`（UI 型）, `WebKit`, `DahliaCapture`, `Network`, `Sparkle`, `Sentry`, `TelemetryDeck` |
| **`DahliaProviderAccounts`** | プロバイダー横断の認証と認証付き外部アダプタ：`DatabricksOAuthService`, `GoogleSignInAdapter`, `OAuthLoopbackRedirectServer`, `DatabricksProxyGoogleSignInProvider`, `GoogleDriveStorage`, `DatabricksVolumeStorage`, `DatabricksUnityCatalogClient`。モデル・MCP・カレンダー・バックアップ・トレーシングの全利用元から共有する | `DahliaDomain`, `DahliaFoundation`, `Network`, `CryptoKit`, `AppKit`（判断7の3ファイルのみ） | `SwiftUI`, `DahliaAI`, `DahliaCalendar`, `GRDB`（直接利用禁止） |
| **`DahliaRecordingWorkflow`** | `DahliaCapture` と `DahliaDomain` を繋ぐ録音・録音後ワークフロー：`CapturePersistenceAdapter`（`RecordingSegmentRepository` / persistence closure / `ScreenshotPersistenceSink` 実装）, `TranscriptPersistenceWriter`, `RecordingAudioStore`（CAF 整合性検証・起動時 reconciliation・保持パージ）, `BatchTranscriptionCoordinator`（ready CAF 読出し→言語判定→Apple Speech→原子的反映）, **`PostRecordingPipeline`（`recording_sessions.processingJSON` に基づく最終文字起こし→要約→任意書き出しの状態遷移と起動時復旧の単一オーナー）** | `DahliaCapture`, `DahliaDomain`, `DahliaFoundation` | `SwiftUI`, `DahliaAI`（要約実行は `DahliaFoundation.PostRecordingSummaryTrigger` 注入のみ）, `DahliaCalendar` |
| **`DahliaAI`** | `PiRuntimeManager`（プロセス・RPC・Sandbox・Installer・型付き Bridge）, `ChatSessionEngine`（ユーザー/Agentのターン・承認・待ち行列・通知）, `AgentOrchestrator`（Source polling・cursor commit・取り込みtimeout/cancellation・通知cooldown。Inbox/Timers/Tasksの永続化はDomainへ委譲）, `AgentLearningEngine`（Hermes Learning, Memory, Skills, Curator, Optimizer）, `SummaryWorkflowEngine`（MainActor 非依存の要約実行＆ジョブ管理、`PostRecordingSummaryTrigger` 適合）, `BackgroundJobWorker`（検索索引・画像解析ワーカー）, `Housekeeping`, `SettingsCatalogDomain`, `OmnigentClient` | `DahliaDomain`, `DahliaProviderAccounts`, `DahliaFoundation` | `SwiftUI`, `AppKit`, `DahliaCapture`（実体参照禁止；録音状態は `DahliaFoundation.RecordingActivity` 経由で購読） |
| **`DahliaCalendar`** | `CalendarSourceCoordinator`, `MacCalendarStore`（EventKit）, `GoogleCalendarClient`, `CalendarAutoRecordingPlanner`, `MeetingDetectionService` | `DahliaDomain`, `DahliaProviderAccounts`, `DahliaFoundation`, `EventKit`, `AppKit`（判断7の2ファイルのみ） | `SwiftUI`, `DahliaAI`, `GRDB`（直接利用禁止） |
| **`DahliaWebSupport`** | UI と MCP が共有するローカルファイル用 WebKit scheme adapter。ドメイン操作・永続化・リソースバンドルを所有しない | `Foundation`, `WebKit` | `DahliaUI`, `DahliaDomain`, `GRDB` |
| **`DahliaMCPServerLib`** | stdio JSON-RPC ループ、MCP ツール定義・引数検証、`PublicMCPIDs` 変換、MCP Events ライブ文字起こし配信、Canvas/Slides 画像レンダリング。**ドメイン処理は 100% `DahliaDomain` に委譲** | `DahliaDomain`, `DahliaFoundation`, `DahliaWebSupport`, `WebKit`（画像描画のみ） | `DahliaUI`, `DahliaAI`, `DahliaCapture`, `DahliaProviderAccounts` |
| **`DahliaUI`** | `@MainActor @Observable` Feature Stores、共通 `DahliaWebSurface`、Design System、Feature 別 SwiftUI Views（`Meetings/`, `Recording/`, `Chat/`, `Agents/`, `Projects/`, `Artifacts/`, `Settings/`）、AppKit パネル（`LiveSubtitleOverlay`, `MeetingNotificationPopup`）、`MainWindowNavigation`、`SettingsUIRouter` | `DahliaDomain`, `DahliaProviderAccounts`, `DahliaRecordingWorkflow`, `DahliaAI`, `DahliaCalendar`, `DahliaCapture`, `DahliaWebSupport`, `SwiftUI`, `AppKit`, `WebKit` | **`GRDB`（完全禁止）**, `DahliaStorage`（直接アクセス禁止）, `Sentry`, `TelemetryDeck` |
| **`Dahlia` (app)** | Composition Root（`DahliaApp`, `AppContainer`, `AppLifecycleCoordinator`, `ShutdownCoordinator`）、`DahliaImageBrokerServer`、`TelemetryAdapter`、`ErrorReportingAdapter`、Sparkle 更新アダプタ | `DahliaUI` と構成・注入する各 library（Storage / GRDB を除く）、`Sparkle`, `Sentry`, `TelemetryDeck` | ビジネスロジックの実装（配線のみ） |
| **`DahliaSearchRankingBenchmark`** | アプリへ同梱しない開発専用の検索順位測定。明示された検証用DBを読取専用で開き、索引世代・フィールド別順位を比較して集計値を出力 | `DahliaDomain`, `DahliaStorage`, `GRDB` | `DahliaUI`, `AppKit`, `SwiftUI`, テレメトリSDK |

> **注記（テストターゲット）**: 単一の巨大 `DahliaTests` に加え、各ライブラリターゲットに対応するテストターゲット（`DahliaFoundationTests`, `DahliaStorageTests`, `DahliaCaptureTests`, `DahliaDomainTests`, `DahliaProviderAccountsTests`, `DahliaRecordingWorkflowTests`, `DahliaAITests`, `DahliaCalendarTests`, `DahliaMCPServerTests`, `DahliaUITests`）へ段階的に分離することで、変更レイヤーのみの高速フィードバックと並列実行の完全独立を実現する。

#### 4.2.1 リソースバンドル・ローカライズ（`L10n`）・コード署名の設計

[`apps/macos/scripts/build-app.sh`](../../apps/macos/scripts/build-app.sh) と [`apps/macos/scripts/run-dev.sh`](../../apps/macos/scripts/run-dev.sh) は、`Dahlia_Dahlia.bundle` と `Dahlia_DahliaFoundation.bundle` を `.app/Contents/Resources/` へコピー・署名する。macOS が対応言語を認識するための `en.lproj` と `ja.lproj` も同ディレクトリ直下へコピーする。[`apps/macos/scripts/lint.sh`](../../apps/macos/scripts/lint.sh) は `Bundle+AppModule.swift` と `Bundle+DahliaFoundation.swift` 以外での `Bundle.module` を禁止する。`Bundle.dahliaFoundation` はアプリ本体（`Contents/MacOS`）と MCP helper（`Contents/Helpers`）の双方から共有バンドルを解決する。`L10n` は Foundation バンドルの `preferredLocalizations` と `.lproj` を用いて System / 日本語 / English を解決する。

ターゲット分割による起動クラッシュや言語切替不良を防ぐため、リソース所有ターゲットを最小限（現行と同じ **2 バンドル体制**）に固定する：

| リソース資産 | 所有ターゲット（移行後） | バンドル名・アクセサ | 理由 |
| --- | --- | --- | --- |
| `ja.lproj` / `en.lproj` (`Localizable.strings`), `L10n`, `CanvasIcons.json`, `PublicIDContract.json`, `SlidesIcons.json`, `TranscriptPolicy.json`, `slides-check.global.js`, `Skills/` | **`DahliaFoundation`**（旧 `DahliaRuntimeSupport` を移行） | `Dahlia_DahliaFoundation.bundle` / `Bundle.dahliaFoundation` | `Audio`/`Speech`/`Storage`/`Domain`/`AI`/`UI` の全層から単一バンドルで `L10n` と共通リソースへ到達でき、バンドル増殖を防げる |
| `Resources/Documents/`（WebView 用 HTML/JS/CSS/フォント、Yjs `document-core.global.js`）、`PiExtension/`、`AgentSkills/`、その他アプリ専用リソース | **`Dahlia` (app)** に集約維持（UI の `Bundle.appModule` adapter が app 所有バンドルを解決し、下層の `DocumentCoreWorker` / `PiRuntimeManager` へは URL を注入） | `Dahlia_Dahlia.bundle` / `Bundle.appModule` | 配布 `.app` のバンドル数を現行と同じ **2 個のまま維持**でき、`DahliaUI` や `DahliaAI` が独自バンドルを持たないため署名・コピー漏れリスクを最小化できる |

- **必須ルール（`L10n`・バンドル移管時の具体要件）**:
  1. **`L10n` の言語上書き解決を維持**: `L10n.swift:615-634` の `preferredLocalizations` および `path(forResource:ofType: "lproj")` の解決元を `Bundle.dahliaFoundation` へ切り替え、System / 日本語 / English の切替が正しく機能することを自動テストする。
  2. **OS 認識用 `.lproj` コピーを維持**: `build-app.sh:64` と `run-dev.sh:276` の `cp -R "Resources/en.lproj" "Resources/ja.lproj" "${CONTENTS}/Resources/"` は macOS のアプリ言語判定に必須なため削除せず維持する。
  3. **同梱 `dahlia-mcp`（`Contents/Helpers`）からのバンドル解決を維持**: `Bundle+DahliaFoundation.swift` は `Bundle.main.executableURL/../../Resources/Dahlia_DahliaFoundation.bundle`（`Bundle+RuntimeSupport.swift` と同等の相対解決）を保持し、バンドル名変更時は `dahlia-mcp` を `.app/Contents/Helpers/dahlia-mcp` から起動してリソース（Skills・JSON 等）解決が通ることを検証する。
  4. **ビルド・署名・lint の同時更新**: バンドル名変更または新規リソースバンドル追加の PR では、同一 PR 内で `build-app.sh`、`run-dev.sh`、`lint.sh` の `Bundle.module` 許可リスト、`apps/macos/scripts/test-release-scripts.sh`、`Bundle+*.swift` を同時更新し、**署名済み `./scripts/run-dev.sh` および `./scripts/build-app.sh` の `.app` 起動スモーク（アプリ本体 + `Contents/Helpers/dahlia-mcp` 双方）**を完了条件に含める。

同梱 helper の自動スモークは `python3 apps/macos/scripts/test-packaged-mcp.py Dahlia.app` で実行する。署名検証後、一時ディレクトリに helper と2バンドルを移し、合成DBで初期化・Workspace読取・Skills列挙/読込を確認する。移設先だけのskillを使い、ビルドツリーへのfallbackで誤って成功しないようにする。実ユーザーDB・Keychainやアプリ本体は起動しないため、本体の実機ゲートは別途必要である。

#### 4.2.2 テレメトリとエラー報告の境界

現行では `Speech/SpeechTranscriberService.swift`、`Database/AppDatabaseManager.swift`、`Database/BackgroundJobWorker.swift` が `ErrorReportingService` を直接参照しており、[`apps/macos/scripts/lint.sh`](../../apps/macos/scripts/lint.sh)（25–35 行）が TelemetryDeck アダプタのファイルパス（`Dahlia/Services/TelemetryDeckClient.swift` と `DahliaMCP/TelemetryDeckClient.swift`）を固定検証している。

- **`DahliaFoundation` に SDK 非依存の純粋プロトコルを定義**:
  - `ErrorReporting`（構造化カテゴリ・allowlist 済みメタデータのみ受理、Sentry 型を一切含まない）
  - `UsageTelemetryRecording`（型付き `UsageTelemetryEvent` のみ受理、TelemetryDeck 型を一切含まない）
- 下位ターゲット（`DahliaStorage`, `DahliaCapture`, `DahliaDomain`, `DahliaAI`, `DahliaCalendar`）はコンストラクタ注入されたプロトコル経由でのみ記録する（テスト時は no-op / spy を注入）。
- Sentry / TelemetryDeck の実装アダプタは実行バイナリ層（`Dahlia` / `dahlia-mcp`）に隔離する。アダプタのパスを移動する PR では、`lint.sh` のパス定義と [`docs/telemetry.md`](../telemetry.md) を同時更新する。

---

### 4.3 Composition Root とライフサイクル管理（シングルトン廃止）

`DahliaApp.initializeApp()` の 20 段手続き初期化と機能の `.shared` シングルトンを廃し、明示的な状態機械で起動・稼働・終了を制御する。5章で列挙したプロセス単位の診断adapter 5件だけを限定例外とする。

```text
[Launching]
  1. AdvisoryFileLock 取得（多重起動防止）
  2. ロギング・クラッシュ報告・ハング監視の初期化（副作用最小・非ブロッキング）
  3. BackupRestoreStartupProcessor（pending restore 適用・失敗時ガード）
  4. DatabaseEngine 起動（OrphanedRecordingRecovery → Migrations → WAL DatabasePool）
  5. 一回限り移行（SingleAccountMigration 等）と整合性チェック
       ↓ すべて MainActor 外で完了。失敗時は AppContainer を作らず起動エラー画面へ
[Building AppContainer]
  6. 全依存をトポロジカル順序で生成（コンストラクタ注入・完全初期化済みインスタンスのみ）
       Storage → Domain Stores → ProviderAccounts → Capture & RecordingWorkflow → AI Engines → Calendar → UI Feature Stores
  7. ImageBrokerServer / BackgroundJobWorker / Housekeeping / Calendar 同期を起動し、
     `PostRecordingPipeline.recoverOnLaunch()` を画面の有無と独立に起動（`recording_sessions.processingJSON` に残る未完了の最終文字起こし→要約→書き出しを再開）
       ↓
[Running]
  - 全 View は @Environment 経由で必要な Feature Store のみ受け取る
  - ワークスペース切替は AppPresentation.openWorkspace が単一箇所で調整
       ↓ 終了要求 (applicationShouldTerminate)
[Graceful Shutdown (ShutdownCoordinator — 起動の厳密な逆順)]
  1. 新規操作の受付停止（録音開始・AI ターン開始・ワークスペース切替をブロック）
  2. DocumentPersistence のローカル未保存差分フラッシュ（失敗時は終了中止＆ユーザー通知）
  3. 録音中の場合は Capture → Recognition → EventPipeline → Persistence を文書化順序で drain
  4. PostRecordingPipeline.prepareForTermination()（進行中の後処理状態を DB へ確定保存）
  5. Housekeeping.stop() / AgentOrchestrator.stop() / LiveCanvasCoordinator.stop()
  6. PiRuntimeManager.shutdown()（全 Pi 子プロセス終了）
  7. BackgroundJobWorker.stop() / DahliaImageBrokerServer.stop()
  8. DatabaseEngine.close() → AdvisoryFileLock 解放
```

- **原則**: 新規の `static let shared` 追加を禁止する（OS 提供の `FileManager.default`, `NSApplication.shared` 等を除く）。例外として `ErrorReporting` / `AppLogger` のような純粋な lossy observability のみ許容するが、それもアダプタ背後に閉じ込める。
- **`DahliaApp` の責務**: Scene 定義と `AppLifecycleCoordinator` への橋渡しのみ。会議検出からの解決や録音開始処理は `MeetingLaunchCoordinator`（`DahliaUI`）へ移す。

---

### 4.4 データ永続化と `Dahlia` / `dahlia-mcp` 統合設計

1. **Frozen マイグレーション（v3〜v74）の保護方針**:
   - 出荷済みマイグレーションの名称・順序・DDL 本文は原則変更しない。
   - 約 18 種の現行 `*Record` 型をマイグレーション全体から一括切り離す自己完結化は、完全に等価な作業であり本計画の必須工程には含めず、**独立した別 issue（[#955](https://github.com/dahlia-org/dahlia/issues/955)）**へ切り出した。
   - 本計画の途中でマイグレーションが参照している特定 Record の中身・テーブル名・静的ヘルパーを変更する必要が生じた場合のみ、その Record を参照するマイグレーション側へ固定コピーを置く（`ChatHistoryMigration.swift:5` の前例）か、テーブル名・述語の不変性をテストで固定して保護する。なお `DahliaAccountConnectionRecord` はマイグレーションから一切参照されていないため、単独で改名できる。
2. **Read / Write の厳格な分離**:
   - `DatabaseEngine` は内部に `DatabasePool`（WAL）を持ち、読み取り専用ファサード `DatabaseReadAccess`（`any DatabaseReader` のみ）と書き込みファサード `DatabaseWriteAccess`（`any DatabaseWriter`）を分けて提供する。
   - サイドバー一覧・検索・詳細表示・`ValueObservation` は `DatabaseReadAccess` のみを受け取り、GRDB の `AsyncSequence`（`observation.values(in:)`）を構造化並行（所有 `Task`）で購読する。これにより手書き世代カウンタや `Task.detached` ラッパーの大半が不要になる。
3. **集約単位の Store と生 SQL の隠蔽**:
   - 2,935 行の `MeetingRepository` を集約別 Store へ分割：`WorkspaceStore`, `ProjectStore`, `MeetingReadStore`, `MeetingWriteStore`, `TranscriptWriteStore`, `SummaryExecutionStore` / `SummaryHistoryStore`, `SearchQueryService`, `SearchIndexStore`, `ArtifactPresentationStore` / `SlidesArtifactStore`。
   - Record・DDL・DB接続の所有はStorage、集約の問い合わせ・変更SQLはDomainのStoreに閉じ込める。app / UI / AI / Capture / RecordingWorkflow / MCPへDB接続やSQLを出さない。`MeetingRepository` は既存呼び出し用のfacadeと、音声ファイル削除を伴う横断操作を保持する。WorkspaceのCRUD・設定更新は `WorkspaceStore` が所有する。
   - `DocumentPersistence` のグローバル弱参照レジストリ（`DocumentPersistence.shared(dbQueue:)`）を廃止し、`AppContainer` が `DatabaseEngine` ごとに明示的に 1 インスタンスを所有する形へ改める（所有権とテスト分離の明確化）。
4. **アプリと MCP の二重実装統合**:
   - 名前・移動・更新は `DahliaDomain.ProjectDomainService` に統一する。`ProjectWorkspaceStore` はLocal MCPの入出力adapter、`ProjectWorkspaceService` はDomainの削除・退避・復元workflow兼既存呼び出し用facadeとする。UIにファイル削除やrollbackを置かない。プロジェクト名検証（前後空白の扱い含む）、出力ディレクトリ衝突チェック、Summary ファイル移動、クロスプロセスロック（`WorkspaceMutationLock`）、変更通知（`CrossProcessChangeNotifier`）を 1 実装に統一する。
   - `MeetingRepository+SidebarSearch/ScreenshotSearch/ChatSearch` と `MeetingAccessStore` 検索を `DahliaDomain.SearchQueryService` に統合。
   - `SummaryExportService` が保存先の境界・シンボリックリンク・衝突検査とatomic writeを共通所有する。`WorkspaceSummaryExportService` はSummary・文字起こし・添付をまとめた書き出しworkflow、`MeetingSummaryWriteStore` はLocal MCPの変更adapterとして、この共通実装を利用する。
   - `DahliaMCPServer` は JSON-RPC 翻訳と Public ID 変換だけを行う薄い層になる。

---

### 4.5 録音クリティカルパスの隔離（`DahliaCapture` & `DahliaRecordingWorkflow`）

既存の録音・文字起こしパイプライン（`AudioSourcePipeline` → `AudioFrameRouter` → `SegmentedAudioSourceWriter` / `LiveAudioFrameWorker` → `TranscriptionEventPipeline`）は優秀な資産であり、その実行モデルと安全契約は維持したまま**依存境界だけを完全にクリーン化する**：

- `DahliaCapture` の設定・永続化境界は次の値型とcapabilityで渡す：
  1. `RecordingSessionController.PreparationRequest`（値型 `Sendable` struct：録音開始時に確定した不変スナップショット。`AppSettings` を直接読まない）
  2. `RecordingSegmentRepository`（`SegmentedAudioSourceWriter` 用のセグメント登録・確定・失敗記録）
  3. `TranscriptionEventPipeline.PersistenceSink` / `PersistenceFlushSink` / `PersistenceResetSink`（Sendableなasync throwing closure。確定文・翻訳の保存・drain・再初期化）
  4. `ScreenshotPersistenceSink`（`AutomaticScreenshotCaptureService` 用の画像保存）
- これらのcapabilityの SQLite / FileStore 実装（`TranscriptPersistenceWriter` 等）、CAF 整合性検証・起動時 reconciliation（`RecordingAudioStore`）、Speech/WhisperKit を用いる `BatchTranscriptionCoordinator`、および **`PostRecordingPipeline`** は Level 4 の **`DahliaRecordingWorkflow`** に配置する。これにより `DahliaDomain`（および `dahlia-mcp`）は `DahliaCapture` や `WhisperKit` に一切依存しない。
- **録音後処理の状態遷移と再起動時復旧の単一オーナー（`PostRecordingPipeline` actor）**:
  - 現行では `CaptionViewModel`・`BatchTranscriptionConfirmationService`・`BatchTranscriptionPersistence` に分散している「録音停止後パイプライン（`recording_sessions.processingJSON` の状態機械：確認待ち／自動実行 → 最終文字起こし → 要約生成 → 任意書き出し）」の実行と再起動時復旧を、非 UI の **`PostRecordingPipeline`**（`DahliaRecordingWorkflow` 所属）が一元所有する。
  - 要約実行ステップだけは `DahliaFoundation.PostRecordingSummaryTrigger` プロトコル越しに `AppContainer` から `DahliaAI.SummaryWorkflowEngine` を注入する（`DahliaRecordingWorkflow` が `DahliaAI` へコンパイル依存しない T5 構造を維持）。
  - `AppLifecycleCoordinator` は起動完了時に画面の有無にかかわらず `postRecordingPipeline.recoverOnLaunch()` を実行し、`processingJSON IS NOT NULL AND endedAt IS NOT NULL AND batchDiscardedAt IS NULL` の未完了セッションを保存済み段階から再開する。UI の `BatchTranscriptionStore` / `SummaryWorkflowStore` はその状態スナップショットを購読し、確認画面でのユーザー承認・保留操作のみをコマンドとして送る。
- **録音ライフサイクル状態の共有**: 状態型 `RecordingActivity` と購読プロトコル `RecordingActivityObserving` は **`DahliaFoundation`** に定義する。`DahliaCapture`（`RecordingSessionController`）が `AsyncStream<RecordingActivity>` として配信し、`DahliaAI`（`AgentOrchestrator` / `AgentLearningEngine`）は `DahliaCapture` に依存せず `DahliaFoundation` 経由で購読することで、グローバルロック `AgentBackgroundActivity.isRecording` を廃止する。
- `RecordingSessionController` は開始・停止・異常終了drainと音源runtimeの単一所有者を維持する。`PreparationRequest` / `PreparedSource` / `SourceRuntime` に設定と音源状態を分け、Startup / Runtime / Reconfiguration / SourceReconfigurationで遷移を整理する。レベル表示への配送は `RecordingAudioLevelDeliveryGate` が有界化・無効化する。独立actorの `SessionLifecycle` / `SourceGraph` は設けず、停止・drainの所有権を分散させない。
- **`ARCHITECTURE.md` の未完了項目 R5（Persistence backlog の上限と failure mode）の責務分担**:
  - **ingress backlog の上限・backpressure / failure 契約**: `DahliaCapture`（`TranscriptionEventPipeline`）が所有する。
  - **永続化 retry backlog の上限・single-flight SQLite 書き込み制御・バックオフ／回復方針**: `DahliaRecordingWorkflow`（`TranscriptPersistenceWriter`、persistence closureの実装側）が所有する。
  - 両層の計測結果をもとに境界契約を確定し、persistence stall が immutable audio ingestion を待たせない不変条件を維持する。

---

### 4.6 AI / Pi / Agent の状態所有と実行方針の分離・型付き IPC（`DahliaAI`）

単一 actor `PiChatService` をプロセス・セッション・取り込み・学習の4所有者へ分ける。Agentの実行要求もセッション所有者を通るため、完全なexecutor分離や障害分離を保証した構造とは扱わない：

```text
                ┌──────────────────────────┐
                │     PiRuntimeManager     │ (actor: プロセス/RPC/Sandbox/認証トークン)
                │  + Typed Bridge Registry │ (ドメイン別にハンドラ登録)
                └──────┬──────┬──────┬─────┘
                       │      │      │
       ┌───────────────┘      │      └───────────────┐
       ▼                      ▼                      ▼
┌─────────────────┐  ┌──────────────────┐  ┌─────────────────────┐
│ChatSessionEngine│  │AgentOrchestrator │  │ AgentLearningEngine │
│ (session owner) │  │ (intake policy)  │  │ (learning policy)   │
│・対話/Agentターン│  │・Always-on Intake│  │・Hermes ふり返り     │
│・ストリーミング  │  │・Cursor commit   │  │・Skill Curator      │
│・承認/待ち行列   │  │・Timeout/Cancel  │  │・Optimizer          │
│・スレッド/通知   │  │・通知cooldown    │  │・Memory / Skills    │
└─────────────────┘  └──────────────────┘  └─────────────────────┘
```

1. **`PiRuntimeManager`**（actor）:
   - `pi --mode rpc` プロセスの起動・監視・クリーン終了、`PiRPCConnection` 管理、モデル一覧キャッシュ、`DahliaProviderAccounts` からのプロバイダー認証トークン供給のみを担う。
   - `connect` の generation 変化リトライ（優先度低）は、リファクタリング時に再帰から有界ループ（例: 最大 3 回）へ整理する。
   - **Typed Bridge Registry**: `PiBridgeMethod` が既存wire名とdomainを固定し、`PiBridgeRegistry` が未知メソッドを拒否する。認証・session handlerはRuntimeが所有し、会話・Agent・calendar・settings・learningの入口はプロセス/ターンの同一性を検証するSession handlerへ登録する。Sessionが権限を検証した後にCalendar/Settings/AgentLearningのcapabilityへ渡す。tool名のpayload dispatchとwire methodのdispatchを区別し、文字列だけを別actorへ転送して認可を分散させない。
2. **`ChatSessionEngine`**（actor / ユーザーとAgentの共有セッション管理）:
   - ユーザー/Agent双方のターン・承認・ステアリング・中断・履歴再接続を単一所有する。Agentとの共通スレッドに別々のセッション状態を作らない。Calendar/Settings/Learning拡張は実行中ターンの認可adapterを担当し、処理本体は各capabilityへ委譲する。
   - `ChatThreadStore`（`DahliaDomain`）への読み書き失敗を `try?` で握りつぶさず、明示的にエラー伝播または構造化ログ＋UI 状態へ反映する。
3. **`AgentOrchestrator`**（actor）:
   - Always-onのSource polling・cursor commit・取り込みのtimeout/cancellationと通知cooldownを所有する。Inbox/Timers/Tasksの永続状態はDomain、実行中ターン/待ち行列/スレッドへの通知はChatSessionEngineが所有する。取り込みは `AgentChatRuntime` を通じて同じセッション所有者へ実行を依頼する。
   - `DahliaFoundation.RecordingActivity` ストリームを購読し、録音中は新規通知ターン・取り込みを抑止し、実行中の取り込み・通知ターンを安全に停止する。
   - `AgentSchedule` は `DahliaFoundation` の純粋な値・パーサへ移動し、`HermesLearning` への依存を切る。
4. **`AgentLearningEngine`**（actor）:
   - Hermes ふり返り、Skill Curator、Optimizer、Memory/Skill 管理を担う。録音中・対話実行中は譲歩する低優先度レーン。
5. **`SummaryWorkflowEngine`**（actor / `@MainActor` 非依存）:
   - 現行 `CaptionViewModel` の約 880 行の要約ジョブ管理と `SummaryService` を統合し、MainActor 外で「文字起こし・ノート・スクリーンショット読込 → スクリーンショット選別（480px）→ モデル生成＆フォールバック → 正規化＆保存＆任意エクスポート」を完遂する。UI は `SummaryWorkflowStore` 経由で進捗スナップショットのみ購読する。
6. **`BackgroundJobWorker`**（actor）& **`Housekeeping`**（actor）:
   - `BackgroundJobWorker` は `AppDatabaseManager` から分離し、`AppContainer` が起動・停止を所有。`file_text_bodies` の更新は `DahliaDomain.ScreenshotWriteStore` のトランザクションメソッド経由にする。
   - `Housekeeping` は各 chore を**独立したキャンセル可能タスク**として起動（重複実行防止フラグ付き）し、遅い chore が他の毎分 chore をブロックしないようにする。`stop()` で全タスクを確実にキャンセル・待機する。

---

### 4.7 設定・認証の 3 層統合モデル

4 分裂した設定と散在する `UserDefaults.standard` / `@AppStorage` を以下の 3 層に整理する：

| 層 | 単一オーナー | 保存先 | 特徴・移行方針 |
| --- | --- | --- | --- |
| **1. App Preferences** | `PreferencesStore`（`DahliaDomain`, `@Observable`） | `UserDefaults`（テスト時は注入可能） | 型付きキー定義（`PreferenceKey<Value>`）。Views の直接 `@AppStorage` を `@Preference` に置換し、設定の読取・変更通知を注入したストアへ集約。既存キー（`enabledCalendarSources.local` 等の 3 重キー含む）は起動時に透過マイグレーションし、旧設定値を完全継承 |
| **2. Durable Domain Settings** | 各 Domain Store（`WorkspaceStore`, `AgentDirectoryStore`, `ProviderAccountRegistry`） | SQLite (`workspaces`, `agents.settingsJSON`, `provider_accounts`) | CAS やトランザクション整合が必要な設定。`WorkspaceAISettingsModel` の UserDefaults＋DB ハイブリッドを解消し、端末ローカル AI 設定は `PreferencesStore`、Workspace 出力言語は `WorkspaceStore` に責務を明確分離 |
| **3. Credentials & Secrets** | `CredentialStore`（注入する `Storage` capabilityと `Storage.keychain` adapter、OAuth 実装は `DahliaProviderAccounts`） | Keychain (`com.dahlia.app`) | 非同期ロード＋インメモリキャッシュ（変更イベント駆動で更新）。**computed property 内での同期 DB/Keychain I/O（`ProviderAccountDirectory.databricksConnections()` 等）を完全に廃止** |

- **`SettingsCatalog` の UI 分離**:
  - `DahliaAI/SettingsCatalogDomain` が設定 ID・スコープ・AI 変更可否ルール（`sideEffect`/`irreversible`/`recording`/`dataFlow`/`permission`）・読み書きアクセサ・`dahlia-guide/references/settings.md` 生成を純粋に所有（`SwiftUI`/`AppKit` 非依存）。
  - `DahliaUI/SettingsUIRouter` が `settingID -> SettingsRoute` のマッピングと画面遷移のみを担う。

---

### 4.8 UI 層（`CaptionViewModel` 解体・`@Observable` 統一・共通 `DahliaWebSurface`）

1. **`CaptionViewModel`（5,543 行）の完全解体**:
   [`2026-11-20-macos-responsiveness-rearchitecture.md`](2026-11-20-macos-responsiveness-rearchitecture.md) の未完了「柱 2（P2：終了条件 `CaptionViewModel` を購読する View が 0）」を引き継ぎ、以下の 6 つの独立した `@MainActor @Observable` Feature Store へ分割する。各 View は自分が描画する Store のみ参照する：
   - **`RecordingStore`**: 録音開始/停止・音源選択・レベルメーター購読・アナライザ準備・録音失敗表示（`RecordingSessionController` と直接連携し、二重の `RecordingCoordinator` 層を吸収・一本化）
   - **`MeetingDetailStore`**: 選択中会議のメタデータ・読み込み状態・タブ状態・エラー表示
   - **`SummaryWorkflowStore`**: 要約生成ジョブ一覧・進捗・確認ダイアログ・バージョン選択（`SummaryWorkflowEngine` を購読）
   - **`BatchTranscriptionStore`**: バッチ文字起こしキュー状態・確認シート・再文字起こし・復旧アラート（`BatchTranscriptionCoordinator` を購読）
   - **`ScreenshotCaptureStore`**: 自動スクリーンショット制御・ウィンドウ選択・会議内スクリーンショット一覧
   - **`MeetingNotesStore`**: ノート状態・自動保存ステータス（`DocumentPersistence` と連携）
2. **`@Observable` への完全統一**:
   - 残存 17 クラスの `ObservableObject`（`AppSettings` → `PreferencesStore`, `TranscriptStore`, `MeetingCanvasModel`, `SlidesListModel`, `SlidesArtifactModel`, `MacCalendarStore`, `GoogleCalendarStore`, `CalendarProviderCollection`, `MeetingDetectionService`, `LiveSubtitleOverlayService`, `CheckForUpdatesViewModel` 等）をすべて `@Observable` に移行し、UI状態のCombine依存を解消する。ライブ字幕はMainActorの同期購読とし、preview/finalized順序を維持する。CombineはSwiftUIの型付き通知publisher adapter (`AppNotifications`) とSparkle KVO adapter (`CheckForUpdatesViewModel`) に限定する。
3. **共通 `DahliaWebSurface` 基盤**:
   - 5 つの WebView（Transcript, Chat, Document, Canvas, Slides）の共通機能——非永続 `WKWebsiteDataStore`、バンドル済みローカルアセット読み込み、カスタムスキーム登録、型付き `Codable` JS メッセージブリッジ、`presented(seq)` 1 件ずつフロー制御とタイムアウト、WebContent プロセスクラッシュ自動復旧、テーマトークン配信、外部 URL ナビゲーション制御——を 1 つの `DahliaWebSurface` コンポーネントに統合する。
   - `TranscriptWebSurface` の非公開 KVC `drawsBackground` は `underPageBackgroundColor = .clear` 等の公開 API へ置換検証し、不可なら最小アダプタに隔離・理由コメントを明記する。
4. **ナビゲーションとイベント配線の型安全化**:
   - `MainWindowNavigation.settingsModal: AnyView?` を列挙型 `SettingsModalDestination?` へ置換し、View の生成はルート View に戻す。
   - Project 表示設定の UserDefaults 二重保存を廃止し、DB 正本に統一する。
   - `ContentView` 内の型なし `NotificationCenter`（`openAgent`, `openThread`, `sendChat`）を `MainWindowNavigation` の型付きコマンドメソッドへ置換する。
5. **Views フォルダの Feature 再編成**:
   - 371 ファイルが混在する `Views/` を Feature 別サブディレクトリ（`Shell/`, `Meetings/`, `Recording/`, `Summary/`, `Transcript/`, `Chat/`, `Agents/`, `Projects/`, `Artifacts/`, `Calendar/`, `Settings/`, `Shared/`）へ整理する。

---

### 4.9 廃止機能残骸・未使用定義の整理方針（ランタイム除去と履歴保全の切り分け）

リリース済みユーザーデータを守りつつコードベースの認知負荷を下げるため、「**ランタイム層から即時除去してよいもの**」と「**データ保護のため残すもの／別途承認が必要なもの**」を明確に分ける：

- **ランタイム層から除去・改名するもの（データ非破壊。過去に Server Workspace 利用者はいない前提で確定）**:
  - `MeetingContentProvider` 空ラッパー → `TextContentAccess` 直接利用へ統合
  - `WorkspaceSyncService` → `SummaryExportFileWatcher` に改名（実態に一致させる）
  - `DahliaAccountConnectionRecord` → `ProviderAccountRecord` に改名（テーブル名 `provider_accounts` に一致、`kind` 既定値 `"dahlia"` と未使用 `dahliaServers` を整理。出荷済みマイグレーションから参照されていないため単独で実施可能）
  - **旧 Server Workspace 互換ランタイム経路の撤去（Q2 確定）**: `RecordingProcessing.usesServerSummary`・`legacyProcessingRetryOnMac`・`serverSummaryFailed`・`RecordingArchiveRecord.connectionId` の Server M4A 取得/分岐・`MeetingAccessStore` の `workspaces.accountConnectionId` 参照を Desktop ランタイムから削除する（既存のローカル `processingJSON` / ローカル M4A アーカイブのデコード・再文字起こし互換は維持）
  - `SyncJSON.swift` は `StoredValueJSON.swift` へ改名。`SyncValidationLimits.generated.swift` はScreenshot解析で使用中のため維持
  - `SettingsCatalog` の旧説明文（"remote has a Dahlia Server process recordings" 等）を現行仕様へ更新
  - 削除しかされていない Keychain キー `googleOAuthClientSecretOverride` の定数整理（必要なら一回限り削除のみ移行ヘルパーへ隔離）
  - **未使用の Workspace 移管フェンス**: `workspace_transfer_fences` 一時テーブル（現在作成のみで参照ゼロ。同期残骸ではなく Workspace 移管用。削除する場合は `DatabaseEngine.configuration()` からの除去と同時に [`ARCHITECTURE.md`](../../ARCHITECTURE.md) 329 行目の該当記述も更新する）
- **履歴保全・非破壊維持のためスキーマを残すもの**:
  - `Migrations/Frozen/` に隔離する v3〜v74 のマイグレーションコード全体と、v37 が参照する `EmbeddingGemmaDescriptor`（`Migrations/Frozen/` 内に閉じた private 定数として移動可、ただし DDL と計算値は 1 ビットも変えない）
  - 未参照の 11 個の `sync_*` テーブル・`workspaces` の旧 4 カラム・`search_documents_vec` は、本計画では物理 DROP せずスキーマのみ非破壊維持し、ランタイム参照だけを撤去する（7 章 Q1 確定）
- **次期リリース（2.1.x 以降）の Phase 6 で削除するもの**:
  - `SingleAccountMigration` の旧ディレクトリ・旧設定キー（`2026-11-23` 計画の「1 リリース後」、7 章 Q3 確定）

---

## 5. 段階的移行ロードマップ（Phase 0 〜 Phase 6）

改修コストは無視して理想構造を目指す一方、**リリース済みアプリを常にビルド可能・テスト可能・リリース可能に保つため、ストラングラーフィグ方式で 7 段階（Phase 0〜6）に分けて実施する**。各 Phase は複数の小さな PR に分割してマージできる。

### 現在の実装照合（2026-12-09）

| 確認項目 | 現在の状態 | 根拠 |
| --- | --- | --- |
| UI のターゲット分離 | Views / ViewModels / Feature Stores / WebView を `DahliaUI`へ移管。app は構成・起動・終了・Scene入口・外部SDK adapterを所有 | [`Package.swift`](../../Package.swift)、[`AppContainer`](../../apps/macos/Sources/Dahlia/Services/AppContainer.swift)、[`AppPresentation`](../../apps/macos/Sources/DahliaUI/Composition/AppPresentation.swift) |
| app / UI / RecordingWorkflow / MCP の永続化境界 | GRDB / Storage の直接 import とターゲット依存は0件。問い合わせと変更は Domain の型付き Store へ委譲 | [`check-architecture.py`](../../apps/macos/scripts/check-architecture.py) がターゲット全体の import・SwiftPM依存・ViewModelsを検査 |
| 設定3層化 | 型付き Preferences / 永続 Domain 設定 / Credentials に分離。`AppSettings` は97行の表示・実行状態 adapter。Views の `@AppStorage` は0件 | [`AppPreferences`](../../apps/macos/Sources/DahliaDomain/Settings/AppPreferences.swift)、[`Preference`](../../apps/macos/Sources/DahliaUI/DesignSystem/Preference.swift)、[`CredentialStore`](../../apps/macos/Sources/DahliaFoundation/Platform/CredentialStore.swift) |
| 型付き通知 | Piモデル・runtime context・provider一覧/選択・アカウント設定を型付きメッセージへ移管。OS・認証・プロセス間通知は既存adapterに限定 | 同期配送とアカウントID保持を含む [`ProviderAccountMessageTests`](../../apps/macos/Tests/DahliaDomainTests/ProviderAccountMessageTests.swift) |
| 層ごとのテスト | Foundation / Storage / Capture / Domain / ProviderAccounts / RecordingWorkflow / AI / Calendar / MCP / UI と app統合テストを用意 | `Package.swift` の11テストターゲット。既存の統合テストは `DahliaTests` に保持 |
| lint 最終目標 | **限定例外付きで適用済み**。file 600 / type 400 / function 80 / complexity 12。複雑度はswitchのcase数を除く条件分岐を対象とする。凍結migration・構成/起動・互換parser/dispatchは下記の限定例外 | [`apps/macos/.swiftlint.yml`](../../apps/macos/.swiftlint.yml)。新規singleton・旧Observation・直接AppStorage・境界外の標準UserDefaults・Task.detached・禁止依存の追加はCIで拒否 |
| 署名済みアプリの実機ゲート | **未完了**。全画面操作、実録音・Speech、Pi対話、OAuth、実保存先からの復元を完了条件として残す | 合成fixtureのアップグレード・復元と署名検証は、これらの操作確認の代わりにはしない |

#### 残差レビューへの設計判断

1. **設定境界は計画に合わせて修正する**。Pi setup・ファイルアクセス・起動環境、MCP登録、トレーシング、バックアップ保存先、初期ツアー、Workspace AI設定のViewModelは型付きの `PreferencesAccess` APIを使う。`UserDefaults` 引数を受ける既存入口は同じsuiteへ接続する注入adapterとして維持する。Domain / AI / ProviderAccountsの設定オーナーは既存serializerと移行・削除済みproviderの拒否規則を所有する。単なる `UserDefaults` 参照ファイル数は移管完了の尺度にしない。UI ViewModelによる生のストレージ保持はarchitecture policyで拒否する。低層の旧serializer呼出しまで全廃した状態とは区別する。
2. **通知の禁止範囲を用途で明確化する**。アプリ内のPi・provider一覧/選択・アカウント設定変更は型付きメッセージを使う。許容する型なし境界は、AppKit / NSWorkspace / EventKit / UserDefaultsからのOS通知、appとLocal MCP間の `DistributedNotificationCenter`（Workspace / Canvas / Slidesの再読込通知）、および認証providerプロトコルのインスタンス別通知名と同期失効adapterに限定する。認証解除時の状態失効・キャッシュ削除enqueueが非同期通知待ちへ遅延しないことを維持する。`NotificationCenter` の文字列出現数には型付き実装自体も含まれるため、ゼロ件を完了条件にはしない。
3. **診断用singletonの5件を限定許容する**。`ApplicationLogFile`（ログ出力先）、`MainActorHangMonitor`（応答停止計測）、`OTelCollector`（明示的に選択した送信先への診断）、`UsageTelemetryService`（許可済み匿名集計）、`MicrophoneCaptureDiagnostics`（音声診断）のみ。いずれも会議・録音・設定・認証の正本や機能サービスを所有しない。診断の欠落・無効化で録音・永続化の成功が変わらず、配信完了をクリティカルパスから待たないことが条件。ファイル単位のallowlistを維持し、別用途・別ファイルへの追加は拒否する。
4. **lint最終目標600 / 400 / 80 / 12を適用する**。状態の所有者を維持し、設定解決・入力検証・永続化・projection・実行処理を分ける。網羅的なenumやMCPのdispatchを保つため、複雑度は `ignores_case_statements: true` でcase数を除く条件分岐を測る。関数長の例外は、構成順序を一覧する `AppContainer.init`、起動snapshot・process admissionをまとめる `ChatSessionEngine.open`、旧Markdownの認識優先順を維持する `LegacyMarkdownSummaryParser.parse`、Local MCPのtool名と引数検証を一覧する `executeScopedTool`、および凍結migrationに限定する。旧Markdown parserの複雑度例外は同じ1関数、Canvas記法の例外はcomponent・table・bars・frameの4検証関数だけに限定する。出荷済みmigration本文とその既存注釈はD1に従い保持し、追加する関数長抑制は宣言直前の1行に限定する。`superfluous_disable_command` の無効化は凍結本文の既存注釈を保つために維持する。
5. **`DahliaWebSupport` を目標DAGに採用する**。UIとMCPが同じローカルファイルschemeを扱うため、WebKit非依存のFoundationやDomainにWebKitを混入させず、45行のadapterを共有する独立targetが適切。独自リソース・永続化・業務ロジックは持たない。
6. **UIは現時点では単一targetを維持する**。Feature Storeの状態所有と下層依存は既に分離しており、ファイル数だけでは新targetの責務は決まらない。独立した依存・公開API・ライフサイクルを持つfeatureが成立した場合、または計測した増分ビルド時間が開発を妨げる場合にtarget分割を再評価する。Feature間の依存循環を隠す共通targetや、層を迂回する依存は認めない。

7. **AppKitはOS adapterに限定する形へ計画を改訂する**。この層の独立性は、画面・描画・表示状態の所有とSwiftUIへの依存を禁止するもので、macOSのネイティブAPIを抽象型で隠すこと自体は目標にしない。ProviderAccountsの `GoogleSignInAdapter.swift`、`DatabricksProxyGoogleSignInProvider.swift`、`DatabricksOAuthService.swift` はブラウザーを開く操作と認証前後のウィンドウ提示・アプリ復帰を担当する。Calendarの `GoogleCalendarStore.swift` は呼出元の提示ウィンドウを認証へ渡し、`EventKitMacCalendarEventStore.swift` はEventKitのNSColorをRGBの文字列へ変換する。ウィンドウの作成・画面構成・描画はUI側が所有し、色は `colorHex` の値だけを外へ返す。Foundation / Storage / Domain / Capture / RecordingWorkflow / AIのAppKit禁止は維持する。ProviderAccounts / Calendarも原則禁止とし、上記5ファイルだけをarchitecture policyで許可する。認証トークン交換・更新・保存とキャッシュ・予定更新にはAppKitを持ち込まない。未使用import 8件は削除する。
8. **検索ベンチマークのDAGを実態に合わせて改訂する**。索引の世代を検証しながらフィールド別重みの候補を直接比較する計測は、利用者向けの問い合わせAPIと異なる開発用の責務である。このためだけにDomainへ生SQLやDB接続の公開APIを追加しない。既存の `Configuration.readonly = true` を保持し、StorageのtokenizerとGRDBを直接使う。アプリ・Local MCPの依存制約は緩和しない。`Tools/SearchRankingBenchmark` もarchitecture policyのソース・SwiftPM依存検査に含める。

9. **Agentと対話のセッション所有権は共通とする（§4.1、§4.6を改訂）**。ユーザーがAgentの同じスレッドへ入力・承認・中断できるため、ターン権限を別actorに複製しない。取り込みtimeoutとcursor commit、学習処理は独立所有する。一方、同期の履歴問い合わせなどは共有actorへ戻るため「1 actor = 1優先度」「完全な障害分離」は撤回する。共有actor競合下の遅延は未検証として残し、実Pi対話ゲートと区別して測定する。
10. **Bridgeの登録単位を認可境界に合わせる（§4.6を改訂）**。Runtimeのtyped domain registryとSessionのprocess/turn認可を維持する。Calendar/Settings/Threadのpayload内tool名dispatchが残ることを許容する。型付きregistryがあることを根拠に、エンジンごとの完全分離を完了扱いしない。
11. **名称差分は実装の所有者へ統一する**。Housekeeping / BackgroundJobWorker / MainWindowNavigation / CredentialStore.Storage.keychain / SearchIndexStore / ArtifactPresentationStore・SlidesArtifactStoreを正称とする。Workspace切替はAppPresentation.openWorkspaceが録音中の切替拒否・選択解除・設定・navigation・chat context更新を調整する。チャットはapp account所有なのでWorkspace切替で終了しない。PreparationRequestとthrowing persistence closureは既存の不変snapshot・flush契約を表すため、名目上のprotocol追加はしない。
12. **重複アルゴリズムを統合し、用途の異なるworkflowは保持する（§4.4を改訂）**。ProjectWorkspaceServiceの退避・復元workflowをDomainへ移管する。Workspace CRUD・設定更新をWorkspaceStoreへ抽出する。MeetingRepositoryは呼び出し互換facadeと音声ファイル削除を伴う横断操作を保持する。SummaryExportServiceは安全な保存先/atomic write、WorkspaceSummaryExportServiceは複数成果物の書き出しを担当し、単一型への統合で責務を混ぜない。
13. **ローカル処理の誤ったServer文言は修正する**。録音後処理・バッチ文字起こしの失敗を `recordingProcessingFailed` へ改名し、保存済み録音・文字起こしの保持を日英で案内する。
14. **UI状態からCombineを撤去する**。LiveCaptionStoreは同期登録・同期配送・購読解放時解除の明示的なoverlay購読を使う。RecordingStoreのOS activationは既存のMainActorNotificationObservationへ統一する。CombineはAppNotificationsとSparkle KVOの2境界だけに限定する。
15. **履歴障害を成功として扱わない**。権限判定は読取失敗時に拒否またはaskへ縮退し、起動時の子スレッド判定はthrowする。中止はDBの読取を前提にせず実行中セッションを止める。キャンセルした文字起こしのqueued runは保存失敗時もcancel guardを保持し、cleanup rollback失敗と任意projectionのread失敗は診断へ送る。Pi再接続のファイル読取障害は新規セッションへfallbackさせない。パーサの任意入力、stale接続チェック、best-effort RPC、任意のモデル最適化の `try?` は永続化成功を意味しないものとして残す。
16. **録音controllerは単一actor内の責務分離を採る（§4.5を改訂）**。音源切替と停止drainは同じ所有者で順序付けし、独立actorへの分散による停止時競合を増やさない。Startup/Runtime/再構成の分割、Preparation/SourceRuntimeの値、AudioLevelDeliveryGateを正式構造とする。今回capture/recognition/CAFのコードと停止順序は変更しない。実録音・Speechの完了ゲートは残す。

判断4の長さ・複雑度以外の抑制は次に限定する。指定のない追加・拡大は個別レビューを要する。

| ルール | 対象 | 許容理由 |
| --- | --- | --- |
| `line_length` | `L10n+Settings2.batchAudioRetentionPeriodDescription` の英語リテラル1行 | 既存のローカライズキーを維持し、文字列分割によるキーの変更を避ける |
| `force_try` | `SlidesNotation.markup` の正規表現定数1件 | 利用者入力を正規表現として実行せず、固定したmarkup文法をコンパイルする。構文誤りは開発時の欠陥として扱う |
| `enum_case_associated_values_count` | `UsageTelemetryEvent.recording` の1case | 許可済みの型付き録音イベントを一体で渡し、内容や自由文を追加しない |
| `function_parameter_count` | `SettingsCatalog.main` の1関数 | 宣言的な設定カタログの識別・表示・型付きread/writeを一か所で登録する |
| `function_parameter_count` | `WorkspaceSummaryExportService.exportSummaryBundle` のexporter注入overload 1関数 | 同じ保存payloadにテスト用exporterを注入し、実処理と検証経路を共有する |

`SlidesFileSchemeHandler` の `force_unwrapping` 抑制は、現行lintで有効にしていないルールへの不要な注釈なので削除する。抑制の総件数は開始・終了指示や凍結本文の注釈を含むため、責務境界や例外の増加を単独では示さない。対象とルールごとに上記判断と照合する。

各Phase内の過去のテスト件数は変更時点の記録である。各検証対象の結果はこの節に集約し、実装・自動検証・実機ゲートを区別する。

#### 構造移管完了時の自動検証（設定境界の追加修正前）

Swiftの検証はプロセス限定の `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` と `--build-system native` を使用する。通常のビルドエンジンでは2つの静的XCFrameworkの `include/module.modulemap` 出力が衝突するため、既存CIと同じnativeビルドエンジンを使う。

| コマンド | 結果 |
| --- | --- |
| `swift test --build-system native --experimental-maximum-parallelization-width 4` | **3,501テスト / 466 suites 成功**。4世代の固定DB、復元、設定・通知、録音レーン、AI・UIを含む |
| `apps/macos/scripts/test-responsiveness.sh --build-system native --experimental-maximum-parallelization-width 4` | **477テスト / 54 suites 成功** |
| `python3 apps/macos/scripts/test-chat-windows.py` | 実際のSwiftUI WindowGroupで、同じ会話の再表示・履歴切替・新規会話の **3シナリオ成功**。内側のサービスと設定はfake |
| `CI=true ./scripts/lint.sh` | SwiftFormat / SwiftLint、telemetry・resource・concurrency・architecture policy 成功。architecture policyの **11テスト成功** |
| `apps/macos/scripts/test-release-scripts.sh` | 成功 |
| `node scripts/check-docs.mjs` | **152 Markdownファイル成功** |
| `node --run test`（`apps/macos/pi-extension-tests`） | **175成功 / 1 skip / 0失敗**。skipはupstream prompt builderの任意テスト |
| `pnpm --filter @dahlia-ai/ui check` | 生成資産照合・ESLint・TypeScript・ **227テスト / 21ファイル成功** |
| `pnpm --filter @dahlia-ai/server openapi:check` と `pnpm --filter @dahlia-ai/server exec vitest run tests/transcript.test.ts tests/typeid.test.ts` | 共有契約の移管先・生成物照合と **27テスト / 2ファイル成功**。Server runtimeの変更は含まない |
| `./scripts/run-dev.sh --build-only` | Debug開発プロファイルのビルド・コピー・コード署名・署名検証成功。本体は起動しない |
| `./scripts/build-app.sh` | Release構成・開発プロファイルのビルド・コード署名・署名検証成功。本体とproductionプロファイルは起動しない |
| `python3 apps/macos/scripts/test-packaged-mcp.py Dahlia.app` | **Debug/Release両方**の同梱helperを移設し、署名・初期化・Workspace読取・Skills列挙/読込・DB非変更を確認 |

文字サイズの初期表示・変更後の再描画・別設定グラフとの分離は `PreferencePresentationTests` で検証する。appのSceneと独立したAppKit panelでは、外観modifierにも同じ `PreferencesStore` を注入する。実ユーザーDB・録音・Keychainを使う手動操作は上表の成功範囲に含めない。

#### 設定境界・通知・lint厳格化後の検証

| コマンド | 結果 |
| --- | --- |
| 追加依存境界の `swift build --build-system native` と認証・カレンダー・検索benchmarkの `swift test --filter` | ビルド成功、認証・予定取得・検索順位処理の **192テスト / 13 suites成功**。CLI固有の `SearchRankingBenchmarkCommandTests` も **1テスト / 1 suite成功** |
| 設定関連の `swift test --filter` | **145テスト / 12 suites 成功**。保存済みキー、外部変更、MCP providerの削除状態、ツアー復帰、Pi・トレーシング・バックアップ設定を検証 |
| `swift test --build-system native --experimental-maximum-parallelization-width 4` | **3,503テスト / 467 suites 成功** |
| `apps/macos/scripts/test-responsiveness.sh --build-system native --experimental-maximum-parallelization-width 4` | **477テスト / 54 suites 成功** |
| `swift build --build-system native` と `./scripts/run-dev.sh --build-only` | 当該検証時点のDebugビルド・コード署名・署名検証成功 |
| `./scripts/build-app.sh` | Release構成・開発プロファイルのビルド・コード署名・署名検証成功。本体は起動していない。アクセス修飾子等のコンパイラ警告は残存 |
| `python3 apps/macos/scripts/test-packaged-mcp.py Dahlia.app` | 更新後Debug / Release両開発ビルドの署名・初期化・移設リソース読込・合成DB非変更を確認 |
| `CI=true ./scripts/lint.sh` | **600 / 400 / 80 / 12で成功**。SwiftFormatと各policy、ViewModelの生UserDefaults保持を拒否する検査を含む **14 architecture policyテスト成功** |
| `apps/macos/scripts/test-release-scripts.sh` | 成功 |
| `node scripts/check-docs.mjs` と `git diff --check` | **152 Markdownファイル成功**、空白エラーなし |

署名済みDebug開発アプリは `./scripts/run-dev.sh` で起動し、開いたDBが作業ツリー内の `.dahlia/dahlia.sqlite` であることを起動PIDのファイル一覧で確認した。メイン・設定・外観設定の変更と復帰、新規作成した検証用ミーティングのNotes編集・タブ移動後の再表示、文字起こし・Canvas・アーティファクトの空状態、チャット入力画面を確認した。Notesは配布バンドル内の `document-editor.html` から描画されることも確認した。検証用ミーティング `Architecture verification 2026-12-09` は開発プロファイルに残し、既存ミーティングの本文は変更していない。起動時に捕捉したPIDだけを終了した。この確認は全画面・全WebViewの実データ操作と障害回復を網羅しない。

#### 残差8項目への修正後の検証

| 対象 | 結果 |
| --- | --- |
| 履歴障害・権限判定・Bot停止・Pi再接続・Workspace削除/書き出し・字幕の関連テスト | **225テスト / 13 suites成功** |
| `./scripts/run-dev.sh --build-only` | 最新コードのDebug開発ビルドと本体・同梱MCPの署名検証成功。アプリは起動していない |
| 全Swiftテスト（native、最大並列幅4） | **3,508テスト / 468 suites成功** |
| `test-responsiveness.sh`（native、最大並列幅4） | **478テスト / 54 suites成功** |
| `CI=true ./scripts/lint.sh` | SwiftFormat / SwiftLintと **15 architecture policyテスト成功**。Combineは2つのadapter以外で禁止 |
| `node scripts/check-docs.mjs` / `git diff --check` | **152 Markdownファイル成功**、空白エラーなし |

今回の修正ではSchema・migration・capture/recognition/CAF・停止drainの実装は変更していない。対象はmacOSのDomain・AI・字幕表示・ローカル処理のエラー文言で、Server / Private Web / Electronの機能は変更していない。Local MCPは既存の共通Domainサービスを使い、toolの追加・wire変更は行っていない。

#### 完了判定に残るゲート

- **AI共有セッションの競合負荷**: Source取り込み・Agent通知・大きなInbox/履歴の処理と同時に、対話ターンの開始・承認・中断の応答時間を計測する。独立Piプロセスやactorのreentrancyだけを根拠に、同期DB問い合わせを含む共有actorの応答性を保証しない。
- **署名済み本体**: 上記の部分確認に加え、録音パネル・エージェント・Canvas/Slidesの内容表示、既存データの編集保存、各独立ウィンドウと全5系統WebViewの障害回復を確認する。自動テストのfakeでは実アプリの画面構成とOSの権限状態までは証明できない。
- **実録音とSpeech**: 開発用データでマイク/システム音声、逐次/バッチ文字起こし、途中設定変更、停止drain、再起動後の録音後処理を確認する。合成フレーム・fake認識のテストを、実デバイスの品質確認の代わりにはしない。
- **実プロバイダーと復元**: 署名済み開発アプリでKeychain、Databricks/Googleのサインイン・更新・サインアウト、Pi対話と要約、隔離した保存先でのバックアップ復元を確認する。新規サインインや実プロバイダーとの対話・要約、復元操作は本検証では実施していない。

### 5.1 提出単位とレビュー順序

2026-12-09のユーザー指示 `$ship:ship` に基づき、基準コミット `0895c566a` からの現差分全体を一つのPRとして提出する。ターゲット移管とその呼び出し・Package/resource/署名設定は結合しているため、未検証の中間状態をPhase別コミットとして再現したとは主張しない。5章のテスト結果は、その時点の作業ツリー全体に対する結果である。

1. tracked変更とuntracked内容を棚卸しし、今回の実装・テスト・匿名fixture・文書・ビルド設定だけを対象にする。利用者のDB・録音・資格情報、開発用の `.dahlia`、`.build`、生成した `.app`、一時ログ、`.review/` の作業台帳はコミットしない。
2. 全差分を対象に簡素化・独立レビューと修正・必要な検証を行い、収束後にSigned-off-by付きのコミットとして保全し、同じ内容でPRを作成する。レビューが収束しない場合は、未収束の理由と分割案を報告し、PR作成へ進まない。
3. 下表をレビューの読む順序とする。旧ファイルから新ターゲットへの移動をrenameとして確認し、移動と振る舞い変更を合わせて追跡する。各行を独立したPRとして検証済みとは扱わない。
4. Phase末尾の細分化候補は、レビューで分割が必要と判断された場合の再構成案とする。分割する場合は各中間状態で§6.3を再実行し、現差分全体の成功結果を転記しない。

| 順序 | レビュー単位 | 含める差分・確認の焦点 |
| --- | --- | --- |
| 1 | 保護契約・ガードレール（Phase 0） | Golden fixtures、出荷済みschema保護、テスト基盤。後続ターゲット用policyは対象の移管と同時に有効化 |
| 2 | 永続化・共通Domain・Local MCP（Phase 1） | Foundation/Storage/Domainの抽出、Project/Search/Summaryの共通化、MCP adapterと資源配置 |
| 3 | Capture・RecordingWorkflow（Phase 2） | 設定snapshot・保存capability・録音後復旧。開始/停止drain・保存順序・backpressure契約 |
| 4 | 設定・Credentials・Provider/Calendar・構成（Phase 3） | 設定キーと資格情報の互換性、依存注入、起動/終了順序。UI側呼び出しの必要な変更も含む |
| 5 | AIの所有境界・型付きBridge（Phase 4） | 共有Session、Orchestrator/Learning、権限・履歴障害・中止、実行中プロセスの同一性 |
| 6 | UI・WebView・Feature Store（Phase 5） | UIからのDB依存撤去、表示状態の所有、字幕/チャット/編集の順序と応答性 |
| 7 | 廃止機能・文書・最終policy（Phase 6） | ランタイム残骸だけを削除しデータ履歴を保持。残るlint例外・実機/競合負荷ゲートの照合 |

このPRの作成・CI通過・コードレビュー承認は、実機ゲートや共有actorの競合負荷ゲートの合格を意味しない。

### Phase 0: 安全網・不変契約テスト・アーキテクチャガードレール

- **目的**: 以降の大規模再構築でユーザーデータ破壊や応答性退行が起きない自動防波堤を作る。
- **主な作業**:
  1. **多世代 Golden User Data Fixture（v47 / v54 / v67 / v74）とアップグレード E2E テスト**を追加（3.2 節のとおり、各世代にその時点で実在した資産のみを含め、`migrate(db, upTo:)`＋匿名データ投入で生成した固定バイナリをコミット。v74 には Format v5 バックアップ・UserDefaults plist・ダミー `~/.dahlia` を含める）。
  2. `ReleaseSchemaMigrationTests` の陳腐化コメントを正確化（v2.0.5 / v74 出荷済み基準）し、マイグレーション不変チェックを固定。
  3. `apps/macos/scripts/lint.sh` に以下の一時的ラチェット検査を追加：
     - `Views/` での新規 `import GRDB` 禁止（既存 11 ファイルの allowlist）
     - 新規 `static let shared` 禁止（既存 allowlist）
     - 新規 `ObservableObject` / `@Published` 禁止
- **完了条件**: 多世代 Golden Fixture テスト、既存 `swift test --experimental-maximum-parallelization-width 4`、`apps/macos/scripts/test-responsiveness.sh`、`CI=true ./scripts/lint.sh` がすべてグリーン。
- **再構成時の分割候補（§5.1参照）**: 1〜2 PR。

Phase 0 は実装・自動検証済み。実装は [`ArchitectureGoldenUpgradeTests.swift`](../../apps/macos/Tests/DahliaTests/ArchitectureGoldenUpgradeTests.swift)、固定資産と再生成手順・検証範囲は [Fixtures/Architecture](../../apps/macos/Tests/DahliaTests/Fixtures/Architecture/README.md) を参照する。ラチェットは [`check-architecture.py`](../../apps/macos/scripts/check-architecture.py) と既存箇所別の [`architecture-allowlist.json`](../../apps/macos/scripts/architecture-allowlist.json) で管理し、既存 CI の lint から実行する。既存ファイルでも許可数を超える追加は失敗する。

- **データ保護ゲート**: v47 / v54 / v67 / v74 の固定 DB と現行コードで生成した schema を比較し、出荷済み migration の DDL・trigger・view 変化を検出する。アップグレード後は正本の行値（BLOB・未送信 Yjs 更新・回復情報含む）を固定期待値と比較し、録音データの追記、検索、App の Summary 書き出しと MCP からの編集・Project 作成、バックアップ作成・再起動時復元、既存 Format v5 の復元まで実行する。外部ファイルは SHA-256、FileStore index はアクセス時刻を除く論理値で保持を検証する。
- **復元時の保持**: 同じ Meeting / Recording session を上書き復元する場合の、ローカル M4A アーカイブ管理情報も既存音声の保持対象に含めた。正本 DB・音声のパス、出荷済み migration、バックアップの形式・収録対象は変更しない。
- **検証結果**: `swift build`、Swift 全体 **3,381 テスト / 428 suites**、応答性 **426 テスト / 42 suites**、lint（新検査の 2 テスト含む）、Pi 拡張 **173 成功 / 1 skip**、release scripts、文書検査を通過。Swift の検証はプロセス限定の `DEVELOPER_DIR` と CI の `--build-system native -Xcc -O2 -Xswiftc -gnone --disable-index-store` を指定し、全体・応答性の並列数を 4 とした。fixture 生成も別の一時ディレクトリで再実行し、4 世代の資産名が一致することを確認した。
- **境界**: 実ユーザーの DB・音声・設定・Keychain は使用しない。実録音、Speech の再認識、署名済み `.app` とプロバイダー認証の実機確認は各後続 Phase のゲートとして残る。Phase 1〜6の共有層・起動構成・録音後処理・AI・UI・旧機能整理を実装し、上記の自動検証を完了した。各節に現在の未完了項目と実測済みの検証を記載する。

### Phase 1: 永続化コア純化と `Dahlia` / `dahlia-mcp` 二重実装の一本化

- **実装状況**: 構造変更は実装済み。署名済みアプリの実機ゲートは未完了。Foundation のリソース・ローカライズ・文字起こしと録音タイムラインの値型、Storage の 56 種の Record・出荷済みマイグレーション・FTS・FileStore・read/write capability、Domain / MCP adapter のターゲット分離を実装した。検索ワーカーはアプリが所有する。App / MCP の Project 作成・更新・会議移動は `ProjectDomainService` のファイル移動・競合ロック・ロールバックを共用する。検索 SQL と一覧・詳細 projection は `SearchQueryService`、Meeting の読み取りと書き込みは `MeetingReadStore` / `MeetingWriteStore`、要約ファイルの保存先解決と書き込みは `SummaryExportService` へ抽出した。DocumentPersistence は利用側によるインスタンス所有へ変更済み。Local MCP の旧 Server Workspace 判定・Server 検索・Server カーソル変換を撤去した。
- **保存経路**: `createEmptyMeeting` / `materializeDraftMeeting` を非同期化し、下書き作成と最初のノートを同一トランザクションで保存する。`MeetingEditQueue` が画面遷移後の要求、失敗時の最新スナップショット、終了時の再試行・待機を所有する。`MeetingRepository` の DB 接続を非公開化し、Project 操作・Workspace 移動・プロバイダー設定のアダプタを分割した。要約反映、生成時点の期待値検証、処理状態の更新とタグ反映は Domain へ移し、未知の `processingJSON` フィールドも保持する。
- **旧 Server 経路**: `RecordingProcessing.usesServerSummary` と `RecordingArchiveRecord.connectionId` のランタイム分岐、旧 Server アーカイブの採用処理、`sync_*` テーブルによる本文完全性・件数判定・明示更新を撤去した。本文の欠損は実際の body 行で検出し、バックアップ・復元でも拒否する。出荷済みスキーマと既存行は維持する。ローカル M4A と `processingJSON` のデコード互換は維持する。
- **未完了**: 署名済みアプリのスモーク。Foundation の要約トリガープロトコルは追加済みで、App / MCP の meeting 全文候補抽出を同じ `SearchQueryService.meetingCandidates` に統合した。結果 projection、API 固有の filter、cursor、並び順は既存契約を維持する。診断プロトコルと `RecordingActivityObserving` は Foundation に抽出済み。ターゲット作成や部分的な Store 抽出だけで Phase 1 完了とは扱わない。
- **検証済み範囲**: 最新差分の全 Swift **3,408 テスト / 432 suites** が通過した。関連する録音後処理・バッチ処理は **176 テスト / 25 suites**、検索共通化を含む関連テストは **168 テスト / 15 suites** が通過した。`swift build`・lint・release scripts・文書検査と、応答性 **439 テスト / 45 suites** が通過した。Pi 拡張は最終変更時点で **173 成功 / 1 skip**。署名済み helper の移設先での Workspace / Skills 読み込みは合成 DB で成功した。実ユーザーの DB・音声・設定・Keychain は使用しない。アプリ UI、実録音、OAuth、最終差分の署名済みアプリのスモークは未検証。

- **目的**: `DahliaFoundation` / `DahliaStorage` / `DahliaDomain` / `DahliaMCPServerLib` を確立し、DB 層の逆依存解消と MCP との二重実装根絶を行う。
- **主な作業**:
  1. **`DahliaFoundation` 整備（バンドル・`L10n`・プロトコル含む）**: `DahliaRuntimeSupport` を `DahliaFoundation` へ整理し、`L10n`（`ja.lproj`/`en.lproj`、`preferredLocalizations` 言語上書き解決を含む）、`RecordingActivity`、`PostRecordingSummaryTrigger`、`ErrorReporting`/`UsageTelemetryRecording` プロトコル、`AgentSchedule` を移管。**同一 PR で `build-app.sh`（64 行目の OS 用 `.lproj` コピー維持含む）、`run-dev.sh`（276 行目含む）、`lint.sh`（`Bundle.module` 許可リスト）、`test-release-scripts.sh`、`Bundle.dahliaFoundation`（`Contents/Helpers/dahlia-mcp` からの相対解決維持）を更新する**。
  2. `AppDatabaseManager` から `searchIndexer: BackgroundJobWorker` の生成・所有を外す（`DahliaApp` 側で生成する形に先行分離）。
  3. `DahliaStorage` ターゲットを新設し、マイグレーションを `Migrations/Frozen/`（v3–v74、本文不変）と `Migrations/Forward/`（v75+）に整理。全テーブルの Record 型を揃え、`DatabaseReadAccess` / `DatabaseWriteAccess` を導入（Frozen マイグレーション全体の自己完結化は独立 issue [#955](https://github.com/dahlia-org/dahlia/issues/955) へ切り出し済み。本計画内でマイグレーション参照済みの Record を変更する場合のみ局所固定コピーまたはテスト固定で保護する）。
  4. `DahliaDomain` ターゲットを新設し、二重実装を 1 つに統合（音声認識を伴う `BatchTranscriptionCoordinator` や CAF 検証は Phase 2 の `DahliaRecordingWorkflow` に残し、`DahliaDomain` は SQLite メタデータ管理まで）：
     - Projectの名前・更新・移動アルゴリズム → `ProjectDomainService`。Domainの削除workflow / MCPの入出力adapterは別責務として保持
     - FTS5 検索（Sidebar/Screenshot/Chat/MCP）→ `SearchQueryService`
     - `WorkspaceSummaryExportService` / `MeetingSummaryWriteStore` の保存先検証・書き込み → 共通 `SummaryExportService`
     - `MeetingRepository` を集約別 Store 群へ分割し、`dbQueue` 露出を廃止（`createEmptyMeeting`/`materializeDraftMeeting` は応答性目的の単独作業とはせず、`MeetingWriteStore` の非同期書き込み API への統一に自然に吸収する；7 章 Q7 承認済み）。
     - `DocumentPersistence` のグローバル弱参照レジストリを廃止し、明示インスタンス管理へ。
  5. `DahliaMeetingAccess` からドメイン層を `DahliaDomain` へ移し、残りを `DahliaMCPServerLib` として薄い MCP アダプタ化。あわせて `MeetingAccessStore` の `workspaces.accountConnectionId` 参照を撤去する。
- **データ保護・リリースチェック**: 多世代 Golden Fixture テストでアプリ・`dahlia-mcp` 双方からの Project 操作・Summary 書き出し・検索・バックアップ復元が完全一致すること。`ReleaseSchemaMigrationTests` が 1 件の変更もなく通ること。**署名済み `./scripts/run-dev.sh` / `./scripts/build-app.sh` で `.app` 本体と `Contents/Helpers/dahlia-mcp` の双方が起動し、`L10n`（日/英/System 切替）・OS 認識用 `.lproj`・Skills が解決できること**。
- **完了条件**: `Dahlia` と `dahlia-mcp` に重複した Project / Search / Summary Export 実装がゼロ。`DahliaStorage` が AI サービスを一切参照しない。`DahliaDomain` が `DahliaCapture` / `Network` に依存しない。
- **再構成時の分割候補（§5.1参照）**: 5〜7 PR（①`DahliaFoundation` + `L10n`/バンドル/署名更新 → ②`BackgroundJobWorker` 分離 + `DahliaStorage` 抽出 → ③Project 一本化 → ④Search 一本化 → ⑤SummaryExport 一本化 → ⑥`MeetingRepository` 分割 → ⑦`DahliaMCPServerLib` 薄化）。

### Phase 2: 録音クリティカルパスの完全隔離（`DahliaCapture` & `DahliaRecordingWorkflow`）

- **実装状況**: 構造変更は実装済み。実録音・Speech の実機ゲートは未完了。音声 capture・逐次認識・イベント pipeline・スクリーンショット取得を `DahliaCapture` へ、CAF 管理・アーカイブ・バッチ文字起こし・確定文 writer を `DahliaRecordingWorkflow` へ移管した。Capture の保存先・DB・設定・診断は注入し、逆依存は lint で拒否する。`DahliaCaptureTests` は DB / UI なしで実行する。
- **録音状態**: `RecordingActivitySource` / `RecordingActivityObserving` を Foundation に配置した。Capture は準備から停止完了まで lease を保持し、アプリの前後処理と合成する。AI は注入した現在値とストリームを利用する。`AgentBackgroundActivity` のグローバルロックを撤去し、プロバイダー認証待ちの後も Pi 起動直前に録音状態を再検証する。
- **録音後処理**: `PostRecordingPipeline` が復旧対象の読み取り・分類、重複防止、未完了の文字起こし enqueue、全 session の SQLite 完了マーカーによる要約受付、ジョブ ID の検証を伴う段階更新・再試行・キャンセル・失敗通知の既読化を所有する。要約は Foundation の `PostRecordingSummaryTrigger` へ依頼する。復旧時の要約コンテキスト読み取りは Domain の非同期 API を使う。自動確認は保存済みの言語選択・候補言語を `BatchTranscriptionPreferencesAccess` で復元し、処理 ID の検証を伴う確認トランザクションから enqueue へ進む。手動確認も同じ言語設定の復元処理を使う。録音停止後の自動処理と起動時復旧を同じ再開処理へ統合し、自動処理から確認画面への依存を撤去した。通常の手動確認からも Pipeline に後続処理を登録し、確認前の独立した状態上書きを撤去した。確認画面が提示時点の処理 ID を保持し、確認 commit 内でも古い処理 ID を拒否する。enqueue 前のキャンセルと二重確認も検証する。要約の全文入力読み取り・期待値検証・生成結果保存・Workspace 書き出しは MainActor 外の `SummaryWorkflowEngine` へ抽出し、UI には型付きの進捗だけを返す。UI を作らずに確認・復旧判定・複数 session の完了待ち・重複完了・キャンセル保護・保存済み要約の適用と書き出しを検証する。
- **backlog**: 合成 SQLite stall で 4,096 event / 1,048,576 text bytes の ingress と解除後の全件保存を計測した。ingress / retry にそれぞれ 4,096 event / 8 MiB の予算を設け、巨大 event は単独で保持する。満杯時は producer を await し、受付待機を含めて停止時に drain する。件数・バイト数の上限、保存失敗からの回復、停止と受付の競合を自動テストで検証する。
- **自動検証**: UI 非依存の要約実行までを含む全 Swift **3,416 テスト / 433 suites** が通過した。直前段階では `swift build`、対象 **176 テスト / 25 suites**、応答性 **439 テスト / 45 suites** と lint が通過した。最終差分の build / 応答性 / lint は再検証する。release scripts・文書検査は通過済み。Pi 拡張は最終変更時点で **173 成功 / 1 skip**。
- **要約受付と実行**: `SummaryRequestQueue` が旧入力方式の完了待ち・失敗状態・統合判定・会議ごとの受付状態を所有する。表示ジョブへの参照を保持せず、進捗の表示状態を実行条件にしない。`SummaryWorkflowCoordinator` は手動・録音後・復旧で共有し、受け付けた実行を画面と独立して保持する。同じ会議を直列化し、別の会議を並行実行する。録音後と復旧は常に `PostRecordingSummaryExecutor` を通し、表示側は有界イベントを購読する。重複受付・待機中取消・失敗後の後続実行・購読なしの完了・終了時の復旧状態保持を検証する。生成後の明示キャンセルは保存済みの処理 ID を検証し、終了では未完了段階を次回起動用に保持する。
- **検証**: 最終差分の全体 **3,490テスト / 458 suites**、応答性 **476テスト / 53 suites**、lint・release scripts・文書検査・Pi拡張が通過。署名済みアプリの実録音・Speech・OAuthの実機検証は未実施。

- **目的**: 録音・文字起こしパイプラインと録音後処理の復旧機構を独立ターゲットへ抽出し、T3・T5 をコンパイラレベルで保証する。
- **主な作業**:
  1. `DahliaCapture` ターゲットを新設し、`Audio/`, `Speech/`, `RecordingSessionController*`, `TranscriptionEventPipeline`, `SegmentedAudioSourceWriter`, `AutomaticScreenshotCaptureService`（フレーム取得〜WebP 化）を移管。
  2. `RecordingSessionRuntimeProtocols` を `DahliaCapture` 内へ移し、外部依存（DB・設定・保存先・エラー報告）を `PreparationRequest` + Repository / Persistence closure / Screenshot Sink + `DahliaFoundation.ErrorReporting` に置換。
  3. `BatchAudioStorage` の `AppDatabaseManager.databaseURL` 参照と `Audio`/`Speech` の `AppSettings.shared` 参照を注入へ変更。
  4. `DahliaRecordingWorkflow` ターゲットを新設し、`CapturePersistenceAdapter`、`TranscriptPersistenceWriter`、`RecordingAudioStore`、`BatchTranscriptionCoordinator`、および非 UI の **`PostRecordingPipeline`**（`recording_sessions.processingJSON` の状態遷移・再起動時復旧を単一所有、要約ステップは `DahliaFoundation.PostRecordingSummaryTrigger` 注入）を移管・構築。
  5. `AgentBackgroundActivity.isRecording` グローバルロックを `DahliaFoundation.RecordingActivity` の `AsyncStream` 配信へ置換。
  6. `ARCHITECTURE.md` の未完了 **R5（Persistence backlog policy）** について、`DahliaCapture`（`TranscriptionEventPipeline` の ingress backlog）と `DahliaRecordingWorkflow`（`TranscriptPersistenceWriter` の retry backlog）の双方で計測・上限・failure mode を確定・実装。
- **データ保護チェック**: 録音開始・途中設定変更・正常停止 drain・異常停止・MainActor 同期ブロック下での音声＆確定文保全・クラッシュ後の `.partial.caf` reconciliation・既存 Local M4A 再文字起こし・**アプリ再起動後に UI 未表示状態でも `PostRecordingPipeline.recoverOnLaunch()` が未完了の最終文字起こし→要約→書き出しを再開すること**をテストで証明する。
- **完了条件**: `Package.swift` 上で `DahliaCapture` の依存が `DahliaFoundation`, `DahliaAEC3`, `WhisperKit` のみであること。`DahliaRecordingWorkflow` が `DahliaAI` に依存しないこと。`DahliaCaptureTests` が DB なし・UI なしで単独実行できること。
- **再構成時の分割候補（§5.1参照）**: 4〜5 PR（①依存プロトコル抽出 → ②`DahliaCapture` ターゲット化 → ③`DahliaRecordingWorkflow` + `PostRecordingPipeline` 抽出 → ④`RecordingActivity` ストリーム化 → ⑤R5 完了）。

### Phase 3: 設定・認証・プロバイダー・カレンダー分離と Composition Root 確立

- **実装状況**: 構造変更は実装済み。認証の実機ゲートは未完了。Domain に `@Observable PreferencesStore` を追加し、`AppSettings` の 54 個の `@AppStorage` を共通アクセスへ置換した。既存キー・値型・登録デフォルトを維持し、設定の移行・言語・検索・カレンダー選択は注入した suite を使う。`AppSettings` と設定 View も Observation / Bindable に移行し、Combine の設定変更通知を撤去した。画面に残る全 `@AppStorage` を `Preference` binding へ移し、`PreferencesStore` の読み書き・変更通知へ接続した。明示した suite と environment 注入を優先し、String raw-value enum の保存形式も維持する。新規 `@AppStorage` を CI で禁止する。`PreferenceKey<Value>` によりサービスと画面のキー・値型を固定し、標準 UserDefaults の解決は設定境界へ集約した。凍結済みマイグレーション本文は履歴互換の例外とする。
- **プロバイダー境界**: `DahliaProviderAccounts` を新設し、Databricks OAuth / Google Sign-In / loopback server、Drive / Volume の通信、Unity Catalog metadata、共通 HTTP / OAuth 値処理を移管した。OAuth 完了ページはアプリから注入し、リソースバンドルを追加しない。プロバイダー設定の値型と JSON 更新 Store は Domain に置き、接続ごとの認証・設定取得はアプリ adapter が注入する。通信ターゲットは GRDB / Storage / SwiftUI / AI / Calendar に依存しない。ブラウザ起動・NSWindow 境界の AppKit 利用は判断7の3認証adapterに限定する。Google は public client として扱い、任意 client_secret の送信互換を維持する（実 OAuth での省略は未検証、[仕様](../spec/desktop/accounts.md#google-ネイティブ-oauth-の境界)）。
- **起動・終了処理**: `AppContainer` がルートサービスグラフを組み立てて保持し、`AppLifecycleCoordinator` に DB 準備後の起動と DB・画像配信・検索ワーカーの所有を移した。`ShutdownCoordinator` が Document 保存 → 起動処理との同期 → 録音・保存の drain → サービス停止 → Pi 停止を所有する。保存・drain 失敗時はサービスを止めずに終了を中止する。会議通知からの起動は既存の録音起動処理と `MeetingLaunchCoordinator` に統合した。通知経由の会議解決・開始コンテキストは Domain の非同期 API を使い、待機後の Workspace 変更と取り消しを検証する。
- **認証ストア**: Domain に非同期・キャッシュ付き `CredentialStore` を追加し、Pi 環境変数の Keychain I/O を所有する。Data Protection / Legacy fallback の実装は既存 adapter を保ち、アクセス拒否と項目なしを区別する。削除失敗では設定行と秘密属性を保持し、画面に失敗を返す。Google / Databricks の認証は既存 worker / actor の排他・世代検証を保って ProviderAccounts へ移管する。
- **Calendar / 設定カタログ**: `DahliaCalendar` へ Apple / Google のストアと接続コレクションを移管し、Google Calendar の HTTP・プロキシ認証は ProviderAccounts に置いた。アプリは factory と診断 adapter を注入する。`SettingsCatalogDomain` と設定遷移の値型を Domain へ移し、画面を開く処理は `SettingsUIRouter` に分離した。プロバイダー一覧の同期 getter は、起動時と保存成功後に公開するメモリスナップショットを使う。
- **Calendar の設定・監視**: 選択カレンダー・有効接続・旧設定の継承を Domain の `CalendarPreferences` と注入した `PreferencesStore` へ集約した。未設定と空選択、JSON 文字列と配列の保存形式を維持する。カレンダーストア・接続コレクション・自動録音予約・上位の会議検出を Observation に移行し、接続コレクションの予定・状態の重複キャッシュを撤去した。通知は構築時に登録し、サインアウト時の同期的な状態無効化・キャッシュ削除の enqueue を維持した型付き MainActor 境界を使う。予定ファイルキャッシュは専用 actor に移し、`Task.detached` 2 箇所を除去した。終了時は会議検出・取得・表示の監視を停止し、保存済み選択を保持して停止前の取得結果を拒否する。起動・終了のカレンダー依存と設定は `AppContainer` から明示的に渡す。
- **singleton 整理**: カレンダー 4 サービス、設定ツール、保守タイマー、ウィンドウ操作、ナビゲーション、会議通知、ライブ Canvas、音声ハードウェア問い合わせとプロセス監視の `shared` を撤去した。`AppContainer` が同じインスタンスを画面・会議検出・AI ツールに渡し、AppDelegate の通知登録・リンク処理も接続する。会議検出の停止は監視解除と通知取り消しを待つ。保守タイマーは同名処理の重複を防ぎ、他の処理をブロックせず、終了時に取り消しと完了待ちを行う。レビュー受付は DB 読み取りの suspension 後も実行枠と録音状態を再検証する。録音と字幕表示から UserDefaults の直接購読を撤去し、注入した設定ストアのスナップショット差分を監視する。状態を持たない `ChatImageProcessor` の共有 actor を撤去し、MainActor 外で実行する関数へ置換した。画像一覧の操作時の修飾キーも注入可能にし、自動テストが実機のキー状態を参照しないようにした。
- **設定の所有者**: `AppSettings` / `SettingsCatalog` をインスタンス化し、AppContainer が同じ設定を画面・検索・録音・会議起動・AI 設定ツールへ渡す。カタログ、Agent 学習設定、起動復元の画像変換マーカーは注入した suite を使い、既存キー・値型・旧設定 fallback を維持する。Google アカウント一覧、Pi パッケージ管理、ヘッダーヘルプ timeline、Workspace AI 設定、トレーシング設定、Pi 設定反映 coordinator と準備状態ストアの singleton も撤去した。Pi の準備待ちは UI モデルに依存せず、最初の設定反映の enqueue 前に待機状態を確立する。トレーシング設定の取得は終了時に取り消し・完了待ちし、遅延した取得結果を反映しない。Google 認証解除マーカーは同じ設定ストアを使い、削除失敗後の再発見とアカウント間の分離を維持する。画像形式変換は重複起動を防ぎ、終了時にキャンセル・完了待ちを行う。
- **検証**: 設定・接続一覧・起動構成を含む全体 **3,467 テスト / 450 suites**、応答性 **461 テスト / 50 suites** が通過。`./scripts/run-dev.sh --build-only` による開発プロファイルのビルド・署名・署名検証も通過した。実録音・Speech・OAuth の実機操作は未検証。機能 singleton の撤去後も、ターゲット新設や定義件数だけで Phase 3 完了とは扱わない。
- **認証・Pi・画像の所有者**: `AppContainer` が Databricks OAuth、Pi Runtime / Chat、画像 Content Provider / Loader を生成し、録音・要約・検索・Calendar・Backup・Tracing・Omnigent と各画面へ同じインスタンスを渡す。画面を持たないサービスも同じグラフを使う。Pi Runtime は自分の Chat への弱い通知先だけを持ち、別グラフのサインアウトへ干渉しない。終了は要約・保守処理を止めてから Chat の監視と Pi プロセスを停止する。画像の共有キャッシュと認証の世代検証を保った。独自 `static let shared` は lossy 診断 adapter の 5 件だけとし、削除した定義の architecture allowlist も除去した。
- **表示言語**: `L10n` の直接 UserDefaults 読み取りを撤去し、設定オーナーから保存済み言語と変更を反映する。MCP helper は PreferencesStore 経由で同じ保存値を読み、試験用設定 suite がプロセス全体の言語を書き換えない。認証・Pi の関連 **1,183 テスト / 154 suites**、表示言語の関連 **29 テスト / 5 suites** が通過。
- **認証 DB と設定 suite の分離**: `AccountsDatabase` と `MeetingRepository.providerAccounts()` の全体共有を撤去し、AppContainer が所有する接続 capability を OAuth・Google 登録・設定カタログ・トレーシング・ストレージ保存先へ渡す。DB が未準備の保存は失敗し、別グラフの DB を使用しない。起動時の履歴復旧に失敗すれば、途中まで起動したサービスも停止する。認証 DB 分離までの全体 **3,462 テスト / 448 suites**、lint、release scripts、文書検査が通過し、Pi 拡張は **173 成功 / 1 skip**。
- **Pi の設定参照**: `PreferencesStore` の同じ suite を読む `PreferencesAccess` を Runtime / Chat へ渡す。起動コマンド、モデル選択、MCP、カスタム指示、審査、学習、Curator と履歴復旧はこの access を使い、Foundation のキャッシュと外部変更の反映を維持する。別 suite と後続変更の関連 **162 テスト / 16 suites** が通過した。その後、画面の設定 binding と `AppPreferences` も型付きキーへ移管した。
- **接続一覧の所有者**: `ProviderAccountDirectory` をルート所有の Sendable インスタンスへ変更し、プロセス共有の可変キャッシュと実装ターゲットの TaskLocal を撤去した。OAuth・Google 登録・Pi・Calendar・Backup・Tracing が同じ一覧を使う。モデル優先順位とトークン認可もこの一覧から解決する。設定ヘルパーの暗黙の標準 suite 参照を撤去し、出荷済みマイグレーション本文は凍結したまま維持する。関連 **349 テスト / 24 suites** が通過。
- **起動の準備境界**: `PreparedAppDatabase` が復元・DB マイグレーション・単一アカウント移行を完了してから `AppBootstrap` が機能グラフを構築する。各 Scene はサービス起動に成功したグラフだけを受け取り、準備失敗では構築も公開もしない。準備中の終了では新しいグラフを作らない。リンクと OS 通知は起動時キューから準備後に引き継ぐ。起動・移行・終了順序の関連 **58 テスト / 12 suites** が通過（通知引き継ぎを含む現在の全体検証は本章冒頭を参照）。
- **残る検証**: プロバイダーの実サインイン・更新・サインアウトと、Pi接続を含む署名済みアプリの実機操作。

- **目的**: 30 超の `.shared` シングルトンと 4 分裂した設定・同期 I/O を解消し、プロバイダー認証を独立ターゲット化、明示的な起動・終了ライフサイクルを確立する。
- **主な作業**:
  1. `PreferencesStore`（`@Observable`、既存 UserDefaults 全キー透過移行付き）と `CredentialStore`（非同期ロード＋キャッシュ化）を `DahliaDomain` に実装。`ProviderAccountDirectory.databricksConnections()` 等の computed property 同期 I/O を撲滅。
  2. **`DahliaProviderAccounts` ターゲットを新設**し、`DatabricksOAuthService`, `GoogleSignInAdapter`, `OAuthLoopbackRedirectServer`, `DatabricksProxyGoogleSignInProvider`, `GoogleDriveStorage`, `DatabricksVolumeStorage`, `DatabricksUnityCatalogClient` を移管（AI・Calendar・Backup・Tracing が共通利用）。
  3. `SettingsCatalogDomain`（UI 非依存）と `SettingsUIRouter` を分離。
  4. `DahliaCalendar` ターゲットを抽出し（`DahliaProviderAccounts` に依存）、3 重の有効カレンダーソース設定を `PreferencesStore` に一本化。`CalendarProviderCollection.googleStore` の `precondition` を安全な型分岐へ置換。
  5. `AppContainer`、`AppLifecycleCoordinator`、`ShutdownCoordinator` を実装し、`DahliaApp.initializeApp()` の二段階シングルトン初期化と `AppDelegate.applicationShouldTerminate` のハードコード終了処理を置換。
  6. `DahliaApp` の会議検出ハンドリング・録音起動ロジックを `MeetingLaunchCoordinator` へ移管。
- **データ保護チェック**: 多世代 Golden Fixture の UserDefaults plist と Keychain 項目（Data Protection + Legacy fallback）から起動し、すべての設定値・カレンダー有効状態・プロバイダー接続が 100% 引き継がれること。終了時テストで未保存 Document・録音中セッション・子プロセスが順に drain/停止すること。署名済み `./scripts/run-dev.sh` で Keychain / OAuth 動作を確認。
- **完了条件**: 独自 `.shared` シングルトンが lossy observability アダプタ以外ゼロ。`UserDefaults.standard` / `@AppStorage` の直接参照が設定境界（`PreferencesStore` / `PreferencesAccess`）以外ゼロ。ただし出荷済みマイグレーションの凍結済み本文は変更せず、履歴互換の例外として維持する。`DahliaAI`・`DahliaCalendar`・バックアップが `DahliaProviderAccounts` を共有し認証重複がゼロ。
- **再構成時の分割候補（§5.1参照）**: 5〜6 PR（①`PreferencesStore` + 透過移行 → ②`CredentialStore` 非同期化 → ③`DahliaProviderAccounts` 抽出 → ④`DahliaCalendar` 抽出 → ⑤`SettingsCatalog` UI 分離 → ⑥`AppContainer` + `ShutdownCoordinator`）。

### Phase 4: AI / Pi / Agent ランタイムの責務分割（`DahliaAI`）

- **実装状況**: `DahliaAI` が `PiRuntimeService`、`PiRuntimeManager`、`AgentOrchestrator`、`AgentLearningEngine`、`BackgroundJobWorker` を所有する。`ChatSessionEngine`もAIターゲットへ移し、状態・要求・接続・イベントのファイルに分割した。設定・Calendar・Omnigent・学習内容検証・診断・バンドル解決を注入し、DB接続を受け渡さない。Agentとチャットの共有値はDB非依存で、StorageだけがGRDB mappingを持つ。子プロセス接続は最大3回の有界再試行と終了確認、bridgeはドメイン別の型付きレジストリを使う。起動・同梱リソース・トレース認可・シークレット操作はアプリadapterから注入する。学習処理とAlways-onのpolling/cursor commitは別actorで実行し、Agentと対話のターン状態は共通のSession actorが所有する。要約実行と保守処理は画面の購読を待たない。
- **永続化**: チャット履歴・Items・実行状態、AgentのInbox・タイマー・所属・タスク引継ぎ・ワーカー権限、検索ジョブのリースと索引更新をDomainへ集約した。タスク登録と権限確定は同一トランザクション。チャット終了でも未配信メッセージ・会話状態・実行完了を一度に保存し、失敗時は入力と状態を復旧可能に保つ。中断・停止での保存失敗は診断へ報告する。
- **検証**: ランタイムとタスク引継ぎ **370 テスト / 64 suites**、終了トランザクションとAgent・対話・復旧の関連 **187 テスト / 8 suites** が通過。AI移管後の関連 **65テスト / 4 suites** が通過。Pi拡張は **175成功 / 1 skip**。直前の全体検証は **3,484 テスト / 456 suites**。
- **検証境界**: 最終差分の全体 **3,490テスト / 458 suites** とPi拡張が通過。署名済みアプリの起動とリソース同梱・署名を確認したが、Piへの実接続と対話・取り込み・学習の実機操作は未検証。
- **目的**: 5,109 行の単一 actor `PiChatService` を解体し、状態所有者と実行方針の分離・堅牢なエラー処理・型付き IPC を実現する。
- **主な作業**:
  1. `DahliaAI` ターゲットを新設（`PiExtension` / `AgentSkills` のリソース URL は `Dahlia` アプリから注入し、余計なバンドルを増やさない）。
  2. `PiRuntimeManager` を抽出：ドメイン別 `BridgeHandler` レジストリ導入、`PiExtension/dahlia.ts` 側のハンドラモジュール分割（`apps/macos/pi-extension-tests` を同時更新）、`connect` 再帰の有界ループ化。
  3. `PiChatService`（11 ファイル）を共有セッション状態の `ChatSessionEngine`、取り込み方針の `AgentOrchestrator`、学習処理の `AgentLearningEngine` へ分離する。OrchestratorはSessionへターン実行を委譲し、Session状態を複製しない。永続化・権限判定の失敗を成功や権限拡大として扱わない。
  4. `Housekeeping` を非ブロッキング実行＋`stop()` 対応へ刷新。
  5. `SummaryWorkflowEngine` を抽出し、要約生成を `@MainActor` と `CaptionViewModel` から完全分離。
  6. `BackgroundJobWorker` を `DahliaAI` 配下の独立ワーカーとして管理し、`file_text_bodies` 更新を `DahliaDomain` 経由に統一。
- **データ保護チェック**: 既存の `chat_threads` / `chat_items` / `chat_runs`、`agents` / `agent_*`、`~/.dahlia/pi` / `~/.dahlia/agents` の読み書きと再起動時リカバリ（`recoverInterruptedThreads`）が無劣化で動作すること。署名済み `.app` で `PiExtension` / `AgentSkills` の読み込みが成功すること。
- **完了条件**:
  - `PiChatService` を削除し、Session / Orchestrator / Learning / Runtimeの所有境界を満たすこと。
  - ユーザー入力・Agent実行・承認・中断が重なっても、共有スレッドのターン認可・履歴保存・停止対象が混線しないことを並行テストで確認する。録音開始時は取り込み・Agent通知だけを停止し、ユーザーのターンと委任Taskを巻き込まないこと。取り込み・Curatorの完了を対話の受付条件にしないこと。
  - **未達ゲート**として、取り込み・Agent通知・大きなInbox/履歴処理が競合する条件で、対話の開始・承認・中断の応答時間を計測する。fixture規模、並行処理数、測定環境、分位値・最大値を記録し、測定前にARCHITECTURE.mdの既存応答性予算と合否基準を対応付ける。基準のない操作は基準を先に定義し、測定後に結果へ合わせて緩和しない。このゲートが通るまでPhase 4を完了扱いしない。
  - Pi extensionテスト（`node --run test`）全通過。実Pi対話・OAuthは署名済みアプリの実機ゲートとして別途満たすこと。
- **再構成時の分割候補（§5.1参照）**: 5〜6 PR（①`SummaryWorkflowEngine` 抽出 → ②`Housekeeping` & `BackgroundJobWorker` 刷新 → ③`PiRuntimeManager` + Typed Bridge → ④`AgentLearningEngine` 分離 → ⑤`AgentOrchestrator` 分離 → ⑥`ChatSessionEngine` 化・`PiChatService` 削除）。

### Phase 5: UI 層の刷新と `CaptionViewModel` 完全解体（`DahliaUI`）

- **実装状況**: 全アプリの `ObservableObject` / `@Published` をObservationへ移行し、録音状態を共有 `RecordingActivitySource` へ同期的に反映する。`RecordingStore`、`MeetingDetailStore`、`SummaryWorkflowStore`、`BatchTranscriptionStore`、`ScreenshotCaptureStore`、`MeetingNotesStore` が各機能の状態と操作を所有する。録音Storeは状態・開始・停止・設定・pipeline・exportのファイルへ分割し、肥大化のlint抑制を撤去した。会議読込と要約projectionは世代でstaleな反映を拒否し、受理済み編集の保存は画面遷移を越えて継続する。ナビゲーションと設定モーダルは型付きコマンド・識別子を保持する。
- **UIのDB境界**: native Views、全 ViewModels、Feature Stores、Transcript / Chat を含む全 WebView と画面操作サービスを `DahliaUI` へ移した。UI / app / RecordingWorkflow / MCP の `import GRDB` と `DahliaStorage` 依存は0件。SQL・監視クエリは Domain Store が所有し、UI が扱う `AppDataStore` はSQL操作を公開しない接続capabilityである。表示専用モデルには `WorkspaceReadStore`、`ArtifactPresentationStore`、`MeetingCanvasPresentationStore`、`SummaryHistoryStore` を渡す。`AppPresentationServices` は構成ルートが保持する同じインスタンスを画面へ公開し、Pi Runtime をUI内で暗黙に構築しない。
- **WebView**: 全5系統が共通の非永続構成・外観・後始末を使う。Transcript / Chatは共通watchdog、Canvas / Slidesは1件ずつの描画受付と共通watchdogを使い、非表示時はフレームを待たない。Notesは各編集をネイティブへ即時に渡し、プロセス終了時は受理済み編集の保存成功後に通常文書・下書きの保存状態から再構築する。保存失敗時は未保存編集を保持し、古いcheckpointへの自動置換をしない。
- **検証**: Store分離時の全体 **3,484 テスト / 456 suites**、UI/Domain境界 **105 テスト / 13 suites**、全5系統のtyped bridge・WebView更新・Notes回復 **68テスト / 10 suites**、応答性 **476テスト / 53 suites**、共有UI **227テスト / 21ファイル** が通過。
- **境界と検証の残件**: Sparkle・Sentry・TelemetryDeck は app adapter に保持し、UI からは `AppUpdating` と型付き診断境界を使う。UI / MCP 共通のローカルファイル scheme handler は `DahliaWebSupport` に置く。リソースは従来の2バンドルを維持する。署名済みアプリでの全画面操作は未完了。移管後の自動検証は本章冒頭を参照する。
- **目的**: 5,543 行の `CaptionViewModel` を廃止し（`2026-11-20` 計画 P2 の完全達成）、全 UI 状態を細粒度 `@Observable` へ統一、WebView 共通化、UI 層からの `GRDB` 依存を物理遮断する。
- **主な作業**:
  1. `CaptionViewModel` から 6 つの Feature Store（`RecordingStore`, `MeetingDetailStore`, `SummaryWorkflowStore`, `BatchTranscriptionStore`, `ScreenshotCaptureStore`, `MeetingNotesStore`）を順次切り出し、最終的に `CaptionViewModel` と重複 `RecordingCoordinator` を削除。
  2. 残存する全 `ObservableObject`（`TranscriptStore`, `MeetingCanvasModel`, `SlidesListModel`, `SlidesArtifactModel` 等）を `@Observable` に移行し、Combineは型付きSwiftUI通知・Sparkle KVOのadapterに限定する。
  3. 5 つの `WKWebView` を共通 `DahliaWebSurface` 基盤上へ統合（`Resources/Documents/` の URL は `Dahlia` アプリから注入）。
  4. `MainWindowNavigation` の `AnyView` 保持と Project 表示設定の UserDefaults 二重保存を解消。`ContentView` の型なし `NotificationCenter` を型付きコマンドへ置換。
  5. `DahliaUI` ターゲットを新設し、**`Package.swift` で `DahliaUI` が `GRDB` / `DahliaStorage` に依存しないことを固定**。`Views/` を Feature 別フォルダに再編成。
- **データ保護チェック**: 全画面（メイン、会議詳細、録音パネル、チャット、エージェント、Canvas、Slides、設定、バックアップ復元）で既存データの表示・編集・保存が壊れないこと。署名済み `.app` で全 5 種 WebView が正常描画・クラッシュ回復すること。
- **完了条件**: `CaptionViewModel.swift` 削除（購読 View が 0）。`Views/` および `DahliaUI` 全体の `import GRDB` が 0 件、`ObservableObject` が 0 件。`apps/macos/scripts/test-responsiveness.sh` 全通過。
- **再構成時の分割候補（§5.1参照）**: 6〜8 PR（Feature Store 1 つにつき 1 PR ＋ `DahliaWebSurface` 共通化 ＋ `DahliaUI` ターゲット分離）。

### Phase 6: 廃止機能残骸の撤去とガバナンス再構築

- **実装状況**: `SummaryExportFileWatcher`、`ProviderAccountRecord`、`StoredValueJSON` へ改名し、旧Server分岐・未使用temp table・暗黙のprovider種別を撤去した。SQLiteの旧テーブルと列、出荷済みmigration、ローカルM4Aの互換性は保持する。単一アカウント移行後の旧Piディレクトリは丸ごとprivate archiveへ退避し、廃止設定はplist保存後に元のキーを除く。現在の設定・プロバイダー設定・Keychainは保持する。
- **並行処理と保守基準**: ソースの `Task.detached` とその例外エントリは0件。音声workerの受付・停止・drainは維持し、DB読み取りは非同期API、disk・同期OS query・解析は処理別の `@concurrent` APIに移した。録音音声Store・ChatSessionModel・バッチStore・ContentView・MCP・スクリーンショット・ヘルプ・L10nを責務別ファイルに分けた。ソースのlint上限はファイル600・型400・関数80・複雑度12へ引き下げ、辞書型L10nの長さ抑制を撤去した。複雑度はswitchのcase数を除く。関数長の限定例外と凍結migrationの扱いは本章の設計判断4に定める。既存テストfixture/suiteには従来上限を維持する。
- **検証**: 最新の自動検証は本章冒頭を参照する。アーカイブの競合ファイル・設定・権限、失敗後の再試行、現在の設定・Keychain保持はfakeと一時データで検証する。署名済みDebug/Release開発ビルドと移設MCPスモークを、本体の全画面・実録音・Speech・OAuth・Pi対話・実保存先からの復元とは区別する。実ユーザーのDB・音声は検証に使用しない。

- **目的**: 旧仕様の残骸を片付け、再発防止の自動ガードレールとドキュメントを新アーキテクチャへ同期する。
- **主な作業**:
  1. ランタイム層からの廃止残骸・未使用定義の削除・改名（4.9 節の一覧：`MeetingContentProvider`, `WorkspaceSyncService` 改名, `DahliaAccountConnectionRecord` 改名, `SyncJSON`, `SettingsCatalog` 旧文言、および過去に Server Workspace 利用者がいない前提で確定した旧 Server 互換経路 `RecordingProcessing.usesServerSummary` / `RecordingArchiveRecord.connectionId` の Server M4A 経路の削除［ローカル M4A / ローカル `processingJSON` デコード互換は維持］。`workspace_transfer_fences` を削除する場合は [`ARCHITECTURE.md`](../../ARCHITECTURE.md) 329 行目の記述も同時更新）。
  2. 未使用の `sync_*` 11 テーブル・`workspaces` の旧 4 カラム・`search_documents_vec` は **非破壊維持（物理 DROP しない）** とし、ランタイムからの参照・新規書き込みが 0 件であることを確認する（7 章 Q1 確定）。`SingleAccountMigration` の旧ディレクトリ・旧設定キーは次期リリース（2.1.x 以降）の Phase 6 で削除する（7 章 Q3 確定）。
  3. `.swiftlint.yml` の上限を健全値へ段階的に厳格化（目標: `file_length: 600`, `type_body_length: 400`, `function_body_length: 80`, `cyclomatic_complexity: 12`）。`L10n.swift`（3,836 行）のような機械的・辞書的ファイルは機能別ファイル分割（`L10n+*.swift`）または `.swiftlint.yml` の明示的除外を同時決定する。`task-detached-allowlist.txt` を 0 行へ収束、不要な `swiftlint:disable` を撤去。
  4. テレメトリ／エラー報告アダプタの移動がある場合は `lint.sh` と [`docs/telemetry.md`](../telemetry.md) を同期更新。
  5. [`ARCHITECTURE.md`](../../ARCHITECTURE.md)、[`apps/macos/Sources/Dahlia/AGENTS.md`](../../apps/macos/Sources/Dahlia/AGENTS.md)、[`apps/macos/Sources/Dahlia/Database/AGENTS.md`](../../apps/macos/Sources/Dahlia/Database/AGENTS.md)、同梱スキル（`dahlia-guide`）を新ターゲット構成へ更新し、完了済み計画文書（`2026-11-20` 等）を整理。
- **完了条件**: `CI=true ./scripts/lint.sh`（厳格化後）、`apps/macos/scripts/test-release-scripts.sh`、`node scripts/check-docs.mjs`、全 Swift テスト、Pi 拡張テスト、署名済み `./scripts/run-dev.sh` および `./scripts/build-app.sh` のスモーク（録音・文字起こし・要約・チャット・MCP・バックアップ復元）がすべて通過。
- **再構成時の分割候補（§5.1参照）**: 3〜4 PR。

---

## 6. 実装者向けハンドオフガイド

### 6.1 絶対禁止事項（レビューで即リジェクト）

1. **v3〜v74 の出荷済みマイグレーションの名称・順序・DDL 本文の変更**（参照している Record を変更せざるを得ない場合のみ、該当箇所への局所固定コピー＋DDL・行データ完全等価テストで保護する。全面的な自己完結化は独立 issue [#955](https://github.com/dahlia-org/dahlia/issues/955) で扱う）。
2. **新ターゲット境界を迂回する依存の追加**（例: `DahliaUI` → `GRDB`、`DahliaCapture` → `GRDB`/`SwiftUI`/`DahliaAI`、`DahliaStorage` → `DahliaAI`、`DahliaDomain`/`dahlia-mcp` → `DahliaCapture`/`DahliaProviderAccounts`）。
3. **バンドルコピー・署名・lint 許可リストを伴わない新規 `resources:` 追加や `Bundle.module` 直接呼び出し**（配布 `.app` で即 `fatalError` する）。
4. **新規の `static let shared` シングルトン、新規の `ObservableObject`/`@Published`、新規の `Task.detached`、新規の `@unchecked Sendable`**（Apple Delegate 境界の最小アダプタ除く）。
5. **computed property 内での同期 DB・ファイル・Keychain I/O**。
6. **`Dahlia` と `dahlia-mcp` でのドメインロジックの再重複**（必ず `DahliaDomain` に置き双方から呼ぶ）。
7. **`FileStore/local/files/<fileId>/original` や `~/.dahlia/` の無断パス変更**。
8. **エラーの `try?` による無言握りつぶし**（特に DB 書き込み・ファイル操作・終了時 drain）。

### 6.2 実装時の判断基準（迷ったとき）

- **「これはどのターゲットに置くか？」**:
  - 値型・純粋関数・モデル・レンダラー・`L10n`・`RecordingActivity`・テレメトリ/エラー報告プロトコル → `DahliaFoundation`
  - テーブル定義・SQL・FileStore・ロック → `DahliaStorage`
  - マイク/システム音声・Speech・録音フレーム処理 → `DahliaCapture`
  - アプリと MCP の両方から使い得るデータ操作・設定・バックアップ → `DahliaDomain`
  - Databricks / Google の OAuth・トークン供給・リモートストレージアダプタ → `DahliaProviderAccounts`
  - 録音永続化アダプタ・CAF 検証・バッチ文字起こし実行 → `DahliaRecordingWorkflow`
  - Pi・LLM・チャット・エージェント・バックグラウンド解析 → `DahliaAI`
  - カレンダー・会議検知 → `DahliaCalendar`
  - SwiftUI/AppKitによる画面構築・描画・WebView・`@MainActor` 画面状態 → `DahliaUI`（ネイティブ認証とEventKitのOS adapterだけは判断7の例外）
- **「同期か `async` か、actor か struct か？」**:
  - 純粋計算・短い状態更新は同期。
  - DB/Disk/Network/OS クエリは `async` で MainActor 外。
  - 状態を持たない DB 読み書きラッパーは `Sendable` な `struct`（GRDB `DatabasePool` がスレッド安全に調停するため、無意味な actor ラップは不要）。
  - 長寿命の可変ランタイム状態（録音セッション、Pi プロセス、ジョブキュー等）のみ `actor` とする。異なる実行方針は独立させ、共通のセッション状態には単一所有者を置く。
- **「既存のテストが壊れたら？」**:
  - 既存テストが内部実装（`.shared` や `CaptionViewModel` のプロパティ）に結合している場合は、新公開境界（Feature Store / Domain Service）の振る舞い検証へ書き換える。ただし **多世代 Golden Fixture テスト、`ReleaseSchemaMigrationTests`、`test-responsiveness.sh` の契約は弱めてはならない**。

### 6.3 各 PR の必須検証コマンド

§5.1で再構成した各中間コミット/PRのチェックアウト上で実行する。現作業ツリー全体の結果による代替は不可。文書だけの変更は文書検査と `git diff --check`、Swift/ビルド/資源の変更を含む単位は以下の全検証を行う。

```bash
(cd apps/macos && swift build --build-system native)
(cd apps/macos && swift test --build-system native --experimental-maximum-parallelization-width 4)
apps/macos/scripts/test-responsiveness.sh --build-system native --experimental-maximum-parallelization-width 4
CI=true ./scripts/lint.sh
(cd apps/macos/pi-extension-tests && node --run test)
node scripts/check-docs.mjs
```

- リソースバンドル・ビルドスクリプト・テレメトリパスを変更した PR では以下も必須：
  - `apps/macos/scripts/test-release-scripts.sh`
  - `./scripts/run-dev.sh` および `./scripts/build-app.sh` で生成した署名済み `.app` の起動・基本動作スモーク（`L10n`・WebView・PiExtension・Keychain）。
- 注意: この環境では `xcode-select` が Command Line Tools を指している場合、`swift test` が exit 0 のままテスト 0 件で終わることがある。必ず出力の集計行（`Test run with N tests`）を確認し、必要なら `env DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` をプロセスローカルで指定する（[`apps/macos/Tests/DahliaTests/AGENTS.md`](../../apps/macos/Tests/DahliaTests/AGENTS.md) 参照）。

---

## 7. 確定した判断事項（2026-12-08 ユーザー承認済み）

前提事実（2026-12-08 ユーザー確認）: **過去に Server Workspace を使っていた利用者は存在しない**。

| # | 論点 | 確定した方針（2026-12-08 承認） | 理由・補足 | 影響 Phase |
| --- | --- | --- | --- | --- |
| Q1 | **未参照の 11 個の `sync_*` テーブル・`workspaces` の旧 4 カラム・`search_documents_vec` の扱い** | **スキーマは非破壊維持（物理 DROP しない）。Phase 1 でランタイム参照（`dahlia-mcp` の `workspaces.accountConnectionId` 参照含む）のみ撤去する** | 旧 `dahlia-mcp` 残存プロセスへの影響リスクがなく、空テーブルを残しても性能・保守性への実害がほぼない。なお Server Workspace 利用者が存在しないため、将来物理 DROP を検討する場合も未送信 `sync_*` 行の消失懸念はない | Phase 1 / 6 |
| Q2 | **`RecordingProcessing.usesServerSummary` / `RecordingArchiveRecord.connectionId`（Server M4A 経路）の扱い** | **Desktop ランタイムから完全削除する**（ローカル M4A アーカイブおよびローカル `processingJSON` のデコード・再文字起こし互換のみ維持） | 過去に Server Workspace を使っていた利用者が存在しないため、1〜2 リリースの猶予期間を置く必要がない | Phase 1 / 6 |
| Q3 | **`SingleAccountMigration` の旧ディレクトリ・旧設定キー削除タイミング** | **次期リリース（2.1.x 以降）の Phase 6 で削除する** | `2026-11-23` 計画の「1 リリース後に削除」に合わせる | Phase 3 / 6 |
| Q4 | **FTS 検索索引（`search_documents_fts`）の別 SQLite ファイル分離** | **主 DB の WAL `DatabasePool` に残す** | `DahliaStorage` 隔離済みであれば、実測で WAL 肥大やチェックポイント遅延が問題化したときだけ後から容易に別ファイル化できる | Phase 1 |
| Q5 | **Google OAuth Client Secret の配布設計** | **Phase 3 でセキュリティ確認を行い、PKCE のみへの移行可否を判断（不可ならデスクトップネイティブアプリとしての前提を明文化）** | `DahliaProviderAccounts` 抽出と合わせて認証境界を整理する | Phase 3 |
| Q6 | **マイク診断・音声認識テスト UI（`Audio/MicrophoneRecognitionTest*`）のリリース同梱** | **ユーザーサポート用としてリリース同梱を維持する**（`DahliaUI` / `DahliaCapture` 境界は綺麗に分離） | 利用者環境依存の録音・マイク不具合切り分けに有用なため | Phase 2 / 5 |
| Q7 | **`2026-11-20` 計画で見送った 2 件の再実施**（①`CaptionViewModel` 分割、②`createEmptyMeeting`/`materializeDraftMeeting` 非同期化） | **本計画で実施する**（②は応答性目的の単独作業ではなく `MeetingWriteStore` の非同期 API に自然吸収） | 応答性単独ではなく、責務分離・`@Observable` 統一・`DahliaUI` からの `GRDB` 排除を達成するため | Phase 1 / 5 |
| — | **Frozen マイグレーション（v3〜v74）の全面自己完結化** | **本計画から外し、独立 issue [#955](https://github.com/dahlia-org/dahlia/issues/955) へ切り出し済み** | 書き換え前後で完全に等価なため本計画の前提工程にしない | 別 issue |

---

## 8. レビューの検証範囲・限界と残余リスク

本レビューは静的コード解析・設計読解・定量集計に基づくものであり、以下は未実施である。実装着手前および各 Phase で実測・確認を補完すること：

- **未確認・未実施の項目**:
  - 実録音を用いた署名済みアプリの操作確認、Instruments による CPU / MainActor ハング / WAL チェックポイントの実測プロファイリング（最終差分のビルド・自動テスト・開発アプリ起動は確認済み）。
  - `PiChatService+Learning/Optimizer/Orchestration/Subscriptions`、`PiRuntimeService` の中盤、`RecordingSessionController+Runtime/+Reconfiguration`、`RecordingAudioStore` 内部、および個別 Views（371 ファイル）の全行精読（構造・シグネチャ・パターン集計で把握）。
  - `dahlia.sqlite` の全テーブル最終カラム定義の実 DB ダンプ（マイグレータ実行が必要）。
  - `packages/ui` 側（React/TypeScript）の内部設計レビュー（本計画では Swift ↔ WebView 境界契約のみを対象とした）。
- **残余リスク**:
  - **大規模モジュール分割時のアクセス制御修正コスト**: `internal` 前提の型・メソッドをモジュール境界越えで `public` 化する際、不要な内部実装まで公開しないよう各 Phase で API 面を最小限に設計する必要がある。
  - **マルチプロセス書き込み競合（`Dahlia` vs `dahlia-mcp`）**: Phase 1 でドメインコードを統合しても、アプリと `dahlia-mcp` が別プロセスである事実は残る。`WorkspaceMutationLock` と WAL busy timeout の競合テストを強化する必要がある。
  - **ドキュメント・同梱スキルの追従漏れ**: 設定項目や MCP 挙動を変えないリファクタリングであっても、構造変更後に `dahlia-guide` や `AGENTS.md` が古いファイルパス・クラス名を指したままになると AI エージェントの品質が落ちるため、Phase ごとにドキュメント同期を Definition of Done に含めること。
