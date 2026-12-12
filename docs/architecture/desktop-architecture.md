# Desktop Architecture (macOS)

対象: GA リリース済みの Swift 製 macOS アプリ（`apps/macos/Sources` 配下の 13 ターゲット、`Tools/SearchRankingBenchmark`、および `PiExtension` / `packages/ui` との接続境界）。Server / Private Web / Electron alpha / Desktop v2 は対象外。
役割: デスクトップアプリの内部設計思想、モジュールトポロジー、責務・所有権境界、および CI で強制する構造契約の正本。録音・文字起こしのデータフローと負荷縮退の契約は [`ARCHITECTURE.md`](../../ARCHITECTURE.md) と [`音声・文字起こしデータフロー`](audio-transcription-data-flow.md) を参照する。

## 設計思想

デスクトップアプリは次の 6 原則で構造を維持する。

1. **シンプルさを最優先し、ターゲットを増やさない**: 既存 14 ターゲット（ソース 13 + `Tools/SearchRankingBenchmark`）と 2 つのリソースバンドル名を維持する。無用な中間ターゲット、全テーブルの二重マッパー、互換ファサード、UI 依存を無理に切るためのプロトコル量産を避け、削除で複雑さを減らす。
2. **コンパイラと CI で 4 本の防波堤を守る**:
   - `DahliaCapture` の完全独立（DB・UI・AI・Network 非依存、T3 / T5）
   - `DahliaUI` からの DB / GRDB / `DahliaStorage` / 外部 SDK 遮断
   - `DahliaMCPServerLib` / `DahliaMCP` からの UI / SwiftUI / AI / Capture / Calendar 遮断
   - 配布 2 バンドル契約（`Dahlia_Dahlia.bundle` と `Dahlia_DahliaFoundation.bundle`）
3. **リリース済みユーザーデータの保護を妥協しない**: `DahliaStorage/Migrations/Frozen/` の出荷済みマイグレーションは名前・順序・SQL 本文を完全凍結し、`eraseDatabaseOnSchemaChange = false` を保つ。親削除は清掃計画を永続化して原本を元パスに保持したまま DB commit し、commit 後だけボリューム・ファイル・親経路の同一性を確認して清掃する。
4. **最適化は実測根拠に基づいて採否を決める**: MainActor 同期 DB/ファイル I/O や削除順序不整合のような契約違反は即修正する。一方、起動処理の後ろ倒し、設定通知の細粒度化、JSC スレッド共有、共有 Actor 分割のように T3 退行・編集直列化・再入の副作用を伴う変更は、実測で遅延要因が確認された場合だけ導入する。
5. **単一の Composition Root と Scoped DI**: 起動・グラフ構築・サービス寿命は実行ターゲット `Dahlia`（`AppBootstrap` → `PreparedAppDatabase` → `AppContainer`）が単一所有し、画面には機能ごとの型付き Scope だけを渡す。Service Locator と機能サービスの `static let shared` は持たない。
6. **型付き境界と局所的な状態観察**: 状態管理は `@Observable` に統一する（`ObservableObject` / `@Published` 禁止）。設定は型付き `PreferencesStore` / `PreferencesAccess`、プロセス内ドメイン通知は所有者の型付きイベント、MCP は `Codable` JSON-RPC 2.0、5 系統 WebView は共通ホスト `DahliaWebSurfaceHost` を使う。

## モジュールトポロジー

依存は上位層から下位層への一方向 DAG のみを許す。Swift の推移的 import で境界を迂回させず、`Package.swift` と `import` の両方を CI で検査する。

```text
Layer 4: Executables (Composition Root & 外部 SDK アダプタ)
  ├── Dahlia                      (AppBootstrap, PreparedAppDatabase, AppContainer, AppLifecycleCoordinator,
  │                                ShutdownCoordinator, ResourceLocator 実装, DahliaImageBrokerServer,
  │                                Sentry, TelemetryDeck, Sparkle, OTel)
  ├── DahliaMCP                   (stdio helper, TelemetryDeck → DahliaMCPServerLib)
  └── DahliaSearchRankingBenchmark (非同梱 dev CLI → DahliaDomain, DahliaStorage, GRDB)

Layer 3: Presentation (SwiftUI / AppKit + UI 結合 Coordinator のみ)
  └── DahliaUI                    (DesignSystem/, Features/, Composition/)
        depends on: Layer 2 + DahliaCapture + DahliaWebSupport + DahliaFoundation
        forbidden:  GRDB, GRDBSQLite, DahliaStorage, Sentry, TelemetryDeck, Sparkle

Layer 2: Bounded Domain & Feature Engines
  ├── DahliaDomain                (会議中核。必ず機能別サブディレクトリへ配置)
  │     depends on: DahliaStorage, DahliaFoundation, GRDB, GRDBSQLite
  ├── DahliaRecordingWorkflow     (RecordingSession 永続化, TranscriptPersistenceWriter, 翻訳, 音声管理,
  │                                BatchTranscriptionCoordinator, PostRecordingPipeline)
  │     depends on: DahliaCapture, DahliaDomain, DahliaStorage, DahliaFoundation, GRDB
  ├── DahliaProviderAccounts      (ProviderAccount Store, Databricks/Google OAuth, Drive/Volume)
  │     depends on: DahliaDomain, DahliaStorage, DahliaFoundation, GRDB
  ├── DahliaCalendar              (Apple/Google Calendar Stores & Cache; ProviderAccounts と分離)
  │     depends on: DahliaDomain, DahliaProviderAccounts, DahliaStorage, DahliaFoundation, GRDB
  ├── DahliaAI                    (PiRuntime/Manager/Installer/Sandbox/Bundle, ChatSessionEngine,
  │                                AgentOrchestrator, AgentLearningEngine, SummaryWorkflowEngine,
  │                                BackgroundJobWorker, AI/Chat/Agent 永続 Store)
  │     depends on: DahliaDomain, DahliaProviderAccounts, DahliaStorage, DahliaFoundation, GRDB
  │     forbidden:  DahliaCapture (録音・要約の共有状態は DahliaDomain に置く)
  └── DahliaMCPServerLib          (Codable JSON-RPC 2.0, MCP Events, Canvas/Slides 画像描画)
        depends on: DahliaDomain, DahliaWebSupport, DahliaFoundation
        forbidden:  SwiftUI, GRDB, DahliaStorage, DahliaAI, DahliaCapture, DahliaCalendar

Layer 1: Storage, Capture & WebSupport
  ├── DahliaStorage               (GRDB, DatabaseEngine, ReadDatabase/WriteDatabase, Frozen Migrations,
  │                                内部専用 Record 閉鎖 + 共有 Record GRDB 準拠, ScreenshotFileStore, Lindera)
  │     depends on: DahliaFoundation, DahliaLindera, GRDB, GRDBSQLite
  ├── DahliaCapture               (Mic/System Audio, AEC3, Apple Speech, WhisperKit 言語判定, AutoScreenshot)
  │     depends on: DahliaFoundation, DahliaAEC3, WhisperKit (DB/UI/AI/Network 依存ゼロ)
  └── DahliaWebSupport            (ローカルファイル Scheme Handler。UI と MCP で共有、SwiftUI 非依存)
        depends on: なし

Layer 0: Shared Kernel & 共有リソースバンドル
  └── DahliaFoundation            (Values/, AgentValues/, ProviderAccounts/, Platform/[PreferencesStore,
                                   KeychainService, CredentialStore], ResourceLocator, libwebp, L10n, Skills)
        depends on: libwebp
```

Foundation / Storage / Capture / Domain / RecordingWorkflow / ProviderAccounts / Calendar / AI と検索 benchmark は `SwiftUI` と `AppKit` を import しない。`DahliaMCPServerLib` の Canvas / Slides 画像レンダラーは AppKit / WebKit を使い、SwiftUI には依存しない。`Combine` は Sparkle の KVO 境界（`CheckForUpdatesViewModel.swift`）を除き全ターゲットで禁止する。

### ディレクトリ配置の規則

- `DahliaDomain` はトップレベルに `.swift` ファイルを直置きしない。責務に合うサブディレクトリ（`Workspaces/`, `Projects/`, `Meetings/`, `Transcripts/`, `Summary/`, `Screenshots/`, `Search/`, `Documents/`, `Access/`, `Recording/`, `Settings/`, `MCP/`, `Integration/`, `Database/`, `Backup/`）へ置く。
- `DahliaUI` はトップレベルを `Features/`, `DesignSystem/`, `Composition/` の 3 つに限定する。横断的な `Views/`・`ViewModels/`・`Models/`・`Services/` フォルダを作らない。
  - `Features/`: 垂直スライス（`Recording/`, `MeetingDetail/`, `Meetings/`, `SidebarSearch/`, `Chat/`, `Agents/`, `Calendar/`, `Canvas/`, `Artifacts/`, `Documents/`, `Navigation/`, `Projects/`, `Settings/`, `SetupTour/`, `Startup/`, `Summary/`, `Workspace/`）。View、表示モデル、Feature Store、UI 結合 Coordinator（`MeetingLaunchCoordinator`, `SettingsCatalog`, `SettingsUIRouter`, `MeetingDetectionService` 等）を機能の近くに置く。
  - `DesignSystem/`: Typography、共通コントロール、Modal、および 5 系統 WebView 共通ホスト（`DahliaWebSurfaceHost`）。
  - `Composition/`: 画面へ注入する型付き Scope（`RuntimePresentationScope`, `CalendarPresentationScope`, `RecordingPresentationScope`, `NavigationPresentationScope`）と機能間の配線。

## 所有権と横断パターン

### 永続化・Record・データアクセス

- **接続 capability**: `DahliaStorage` が `ReadDatabase`（読み取りと `ValueObservation`）と `WriteDatabase: ReadDatabase` を公開し、`DatabaseEngine` が単一の SQLite 接続（WAL `DatabasePool`、競合時は `DatabaseQueue` へ縮退）を提供する。
- **機能別 Store**: SQL と監視クエリはデータ操作を所有する Layer 2 ターゲットの機能別 Store（`MeetingReadStore` / `MeetingWriteStore`、AI / Calendar / Provider / RecordingWorkflow の各 `Persistence/` Store）に限定する。`AppDataStore` のような機械的ラッパーや `MeetingRepository` のような互換ファサードを作らない。
- **会議一覧と Project**: `SearchQueryService` は日付順の一覧で Workspace による絞り込み、同時刻の並び順、次ページの境界を共有する。全文検索の順位付けは別に扱う。`ProjectStore` が階層の読み書きと削除を担い、`ProjectDomainService` が Workspace のロック、Summary の移動と変更通知を調整する。`ProjectWorkspaceService` は UI からの操作を MainActor 外で実行し、削除時の Summary のゴミ箱移動と失敗時の復元を扱う。
- **Record の可視範囲**: Storage / Domain 内だけで使う内部専用 Record は `DahliaStorage/Records/` に閉じ、`DahliaFoundation` へ露出しない。複数層で共有する値型だけを `DahliaFoundation/Values/` に置き、DB の protocol conformance・テーブル名・SQL helper は `DahliaStorage` 側に限定する。
- **安全な親削除と FileStore**:
  - 録音音声を持つ Meeting / Workspace / Project の削除は、共通の `RecordingAudioDeletion` を使う。session lease を保持して清掃計画を永続化し、原本を元パスに保ったまま MainActor 外で DB transaction を commit し、commit 後だけボリューム UUID・inode・作成時刻・親経路の同一性を確認して清掃する。起動時は生存する親の計画を取り消し、削除済みの清掃だけを再試行する。起動時の無条件な孤立ファイル掃除は行わない。
  - `ScreenshotFileStore`（`FileStore/index.sqlite`）は WAL と 5 秒の `busyMode` を使い、削除は DB 行削除 commit の後に原本ファイルを削除する。
- **暫定バックアップの隔離**: 既存バックアップ／復元実装は暫定実装として `DahliaDomain/Backup/` に薄く隔離し、他ドメインと密結合させない。

### 起動・ライフサイクル・終了

- `AppBootstrap` がプロセスロック、バックアップ復元、DB 準備（`PreparedAppDatabase`）、単一アカウント移行を MainActor 外で順に完了してから `AppContainer` を構築する。DB 準備は実行ターゲットが所有し、UI モデル（`AppStartupModel`）は起動段階の表示と起動タスクの待機だけを担当する。
- `AppLifecycleCoordinator` が DB 準備後のサービス起動（`BackgroundJobWorker`, `DahliaImageBrokerServer`, `Housekeeping`, カレンダー・Google 接続）と寿命を所有し、ウィンドウの有無でサービスの寿命を変えない。
- `ShutdownCoordinator` は Document 保存、起動タスクとの同期、録音と保存の drain、画像 broker の in-flight 取得 drain、保守タイマー・画像変換タスクのキャンセル完了待ちを終えてからサービスと Pi を停止する。
- 起動準備中に届いた OS リンク・通知アクションは AppDelegate の一時キューで受け取り、準備完了後に順に渡す。

### リソース配布（2 バンドル契約）

- アプリと `Contents/Helpers/dahlia-mcp` は `Dahlia_DahliaFoundation.bundle`（L10n と同梱 Skills）を共有し、アプリ固有リソース（`Resources`, `AgentSkills`, `PiExtension`）は実行ターゲットの `Dahlia_Dahlia.bundle` に置く。
- 実行ターゲット（`Dahlia`, `DahliaMCP`）が配布位置を解決し、Foundation の不変値 `ResourceLocator` または個別 URL を下位サービスと画面（独立ウィンドウを含む）へ注入する。下位モジュールは `Bundle.appModule` やファイルシステム探索を行わない。

### 設定・認証情報・ドメインイベント

- **設定**: `DahliaFoundation/Platform/PreferencesStore` と `PreferencesAccess`、型付き `PreferenceKey<Value>` を使う。Views は同じストアを扱う `@Preference` を使う。生の `UserDefaults` API 呼び出しと `UserDefaults.standard` は `DahliaFoundation/Platform/` と Frozen Migration に限定する（テスト注入用の `UserDefaults` 引数アダプタのみ許容）。既存キー名・保存形式・登録済みデフォルト・旧値フォールバックを維持する。
- **認証情報**: `DahliaFoundation/Platform/KeychainService` と `CredentialStore` が `com.dahlia.app` の Keychain を所有する。
- **プロバイダー一覧とイベント**: `AppContainer` が所有する `ProviderAccountDirectory` が DB 保存成功後のメモリスナップショットを公開し、provider 一覧・選択・認証変更は注入されたオーナーの型付きイベントで伝える（別グラフへ共有しない）。Pi モデル変更は各 `PiRuntimeService` が伝える。`NotificationCenter` は OS・AppKit・プロセス間境界に限定し、ドメイン通知に使わない。
- **単一アカウント退避**: 単一アカウント移行後の旧 Pi ディレクトリと廃止設定は `MigrationArchive/SingleAccount`（ディレクトリ `0700`、設定アーカイブ `0600`）へ退避してから実行時の場所から除き、失敗時は次回起動で再試行する。

### UI 状態・WebView・非 UI からの認証提示

- **Feature Store 分離**: `RecordingStore` は録音要求と停止調整に専念し、`MeetingDetailStore`, `BatchTranscriptionStore`, `SummaryWorkflowStore`, `ScreenshotCaptureStore`, `MeetingNotesStore` を構成時に独立生成して注入する。チャットは `ChatComposerState`, `ChatTimelineState`, `ChatTurnControlState`, `ChatApprovalState` と `ChatSessionController` に分離し、打鍵やストリーミング時の SwiftUI 再評価を局所化する。
- **Scoped DI**: `AppContainer` は画面へ `RuntimePresentationScope`, `CalendarPresentationScope`, `RecordingPresentationScope`, `NavigationPresentationScope` の型付き Scope を渡す。`AppPresentation` がメイン画面、メニューバー、独立ウィンドウごとに必要な設定と機能を SwiftUI の環境に渡す。画面はアプリ全体のサービス一覧を参照しない。設定モーダルは `SettingsModalDestination` の値で保持し、window navigation に `AnyView` を置かない。
- **カレンダー更新**: Google と Apple の各 Store はそれぞれ `CalendarRefresh` を持つ。通常の更新は進行中の処理を共有し、取得済みの予定があれば完了を待たない。強制更新は前の処理をキャンセルし、認証状態と結果を反映できる世代の判定は各 Store が担う。
- **5 系統 WebView 共通ホスト**: Transcript / Chat / Notes / Canvas / Slides は `DahliaUI/DesignSystem/DahliaWebSurfaceHost` が非永続構成・外観・受信元検証・watchdog・後始末・復帰タスクを共有し、受信メッセージは `WebSurfaceMessage` が検証する。Notes は受理済み編集をネイティブへ即時渡し、WebContent 終了時も保存してから再構築する。ローカルファイル scheme adapter は `DahliaWebSupport` で UI と MCP が共有する。
- **非 UI からの認証提示**: `DahliaProviderAccounts` と `DahliaCalendar` は AppKit を import せず、ブラウザ認証ウィンドウの提示・復帰を Foundation の `AuthenticationWindowPresenting` 経由で UI の `NativeAuthenticationWindow` に委譲する。Apple Calendar の色変換は CoreGraphics を使う。

### AI・録音・MCP・Broker の境界

- **Capture / RecordingWorkflow / AI**: `RecordingSessionController`（`DahliaCapture`）が capture / recognition / segmented writer の実リソースを所有し、再構成と認識計画の純粋計算は `RecordingSessionPlanner` に分離する。`DahliaRecordingWorkflow` が SQLite 保存・音声登録・バッチ復旧・`PostRecordingPipeline` を所有する。録音と要約が共有する処理状態 Store は `DahliaDomain` に置き、`DahliaAI` から `DahliaCapture` へ依存させない。
- **Pi / Chat / Agent / BackgroundJobWorker**: `DahliaAI.PiRuntimeService` と `PiRuntimeManager` が接続・生成・子プロセス有界再試行・トレース秘密失効を所有し、起動コマンドやアプリ依存は `PiRuntimeAdapters` で注入する。`ChatSessionEngine`, `AgentOrchestrator`, `AgentLearningEngine`, `SummaryWorkflowEngine`（`SummaryRequestQueue` / `SummaryWorkflowCoordinator`）, `BackgroundJobWorker`（`jobs_background`、全体 2 枠・検索 1・画像 2）は DB 接続を直接持たず、所有する Store や adapter を通じて動く。Swift と `PiExtension/*.ts` の bridge method 契約は自動テストで照合する。
- **チャットの購読**: `ChatSessionEngine` が実行を所有する。`ChatThreadStore` は履歴を開くときと再接続時に同じ形式で保存済みの会話を返す。`ChatTurnBroadcast` は実行中の未確定部分と承認待ちを購読開始時に渡し、その後のイベントを購読者ごとに有界なキューで配信する。
- **MCP と Image Broker**: `DahliaMCPServerLib` は数値を `Decimal` で保持する `MCPValue` で JSON-RPC 2.0 / MCP Events を処理する。`MCPToolCatalog` の入力スキーマをツール一覧と未知の引数の検出で共有する。`DahliaMCPServer` が公開範囲、書き込み権限、Workspace、引数の型と値を検証し、`DahliaDomain` の問い合わせ・変更 API を使う。`DahliaImageBrokerServer`（実行ターゲット `Dahlia`）は `DispatchSource` / `DispatchIO` による非同期 I/O で同時処理を 2 件に制限し、UID と `proc_pidpath` を検証する。

### テストの層別配置

- 単体テストは対象コードと同じ層の `*Tests` ターゲット（`DahliaFoundationTests`, `DahliaStorageTests`, `DahliaDomainTests`, `DahliaCaptureTests`, `DahliaRecordingWorkflowTests`, `DahliaProviderAccountsTests`, `DahliaCalendarTests`, `DahliaAITests`, `DahliaMCPServerTests`, `DahliaUITests`）へ置く。
- 層別テストの許可 import は [`test_allowed_modules`](../../apps/macos/scripts/check-architecture.py) が定義する。所有ターゲットとその推移的依存先に加え、`DahliaUITests` は `DahliaMCPServerLib` とその推移的依存先も import できる。その他の Dahlia ターゲット（実行ターゲット `Dahlia` を含む）は import しない。
- `DahliaTests` には E2E、起動・終了、`ReleaseSchemaMigrationTests`、パッケージ・バンドル統合テストだけを置き、テストファイル総数の 20% 以下を維持する。

## CI ガードレール

`CI=true ./scripts/lint.sh` の一部として `apps/macos/scripts/check-architecture.py` が次を自動検査する。違反は allowlist の追加ではなく設計修正で解消する。

| 検査 | 強制する契約 |
| --- | --- |
| ターゲット依存と import 検査 | `Package.swift` と `.swift` の `import` が Layer DAG・`FORBIDDEN_IMPORTS`・`PRODUCT_DEPENDENCIES` を逸脱しないこと |
| テスト層別検査 | 層別テストターゲットの上位層 / 実行ターゲット import 禁止、`DahliaTests` 比率 20% 以下 |
| ディレクトリ配置検査 | `DahliaDomain` トップレベル直置き禁止、`DahliaUI` は `Features/`・`DesignSystem/`・`Composition/` のみ |
| 禁止パターン検査 | `ObservableObject` / `@Published`、`@AppStorage`、境界外の生 `UserDefaults` API / `UserDefaults.standard`、UI モデルの `UserDefaults` 保持、ドメイン内 `NotificationCenter`、`MeetingRepository`、`AppDataStore`、`Bundle.appModule` / `"Dahlia_Dahlia.bundle"` 探索、window navigation の `AnyView`、allowlist 外の `static let shared` |
| 型ファイルクラスタ行数上限 | 同一型名のファイル群（`Foo.swift` + `Foo+*.swift`）の総行数を既定 1,200 行（例外は `architecture-cluster-limits.json`）に制限し、lint 回避の水平分割を防ぐ |
| `Task.detached` 禁止 | `apps/macos/scripts/task-detached-allowlist.txt`（現在 0 件） |

`architecture-allowlist.json`（現在 `shared` 5 件の診断/ログ・`Combine` 1 件の Sparkle KVO のみ）と `architecture-cluster-limits.json` は縮小方向のみとし、新規拡大を原則認めない。

## アンチパターン

- **中間ターゲットの安易な追加や二重マッパーの量産**: 既存 14 ターゲットと `ReadDatabase` / `WriteDatabase` で境界は十分に保てる。
- **互換ファサードの再導入**: `MeetingRepository` や `*+AppDataStore` のような転送ラッパーを作らず、所有層の機能別 Store を直接呼ぶ。
- **lint 回避のための水平 extension 分割**: `file_length` や `type_body_length` を避けるためだけに `+Part2.swift` を増やさず、値型プランナーや小状態モデルとして責務を抽出する。
- **UI への非 UI ロジック滞留**: SwiftUI / AppKit / `@MainActor` に依存しない処理は下位ターゲットへ置く。
- **推測による最適化**: 実測なしに起動後ろ倒し、JSC スレッド共有、共有 Actor 分割、設定通知細粒度化を入れない。
- **アクセス修飾子の無用な拡大**: 新規・移設コードでは `internal` を優先し、ターゲット境界に必要な最小の API だけを `package` / `public` にする。

## 未検証の境界

- 署名済みアプリでの実機手動検証（録音・Speech・OAuth・復元・全画面操作）および、録音・要約・Always-on を組み合わせた実機負荷計測（起動再計測、MainActor 最大停止時間、録音中の設定無効化頻度、要約の JSC 初期化、Always-on と対話の競合）は未実施。これらに基づく条件付き最適化（起動後ろ倒し、`PreferencesStore` キー単位化、`DocumentPersistence` 共有、`ChatSessionEngine` Actor 分割）は採用していない。
