# Dahlia Architecture

この文書は、Dahlia の現在のシステム構成、守るべき architecture contract、実装との適合状況、修正完了条件を示す正本である。
設計レビューと修正作業では、ここに記載した target state と現状との差分を基準にする。実装時の必須ルールは各スコープの
`AGENTS.md`、機能を作るかどうかの判断基準は [`PRODUCT.md`](PRODUCT.md)、テーマ別の契約は
[Spec index](docs/spec/README.md) を参照する。判断の経緯は commit と pull request に残す。

- `AGENTS.md`: Codex が最初に読む、短いルーティングと必須ガードレール
- `PRODUCT.md`: 何を作り何を作らないかを決める product tenet と、競合時の優先順位
- `ARCHITECTURE.md`: 現在の構成、横断的な設計原則、未適合箇所、修正の到達条件
- `docs/architecture/`: 特定領域の現在の data flow、runtime scenario、永続化境界
- `docs/spec/`: テーマごとの現在の契約、未適合・未検証の事項、却下した案。判断の経緯は commit と pull request に残す

`Reliability Scope` から `Failure and Overload Policy` までは normative な target state である。
`Runtime Data Flow` と `Conformance Status` は現在の実装を記述する。未適合箇所は既成事実として追認せず、保証範囲、
source of truth、再生成可能性、実測値に基づいて target state を再評価するか、`Remediation Plan` に従って減らす。

最終確認日: 2026-08-12

## Document Scope

この文書は複数 runtime の構成を含む。対象別の操作・詳細仕様は [Documentation index](docs/README.md) から選ぶ。

| 範囲 | 適用先 |
| --- | --- |
| Reliability Scope、Execution Context、UI、Failure / Overload、Conformance / Remediation | Desktop の録音・保存・応答性。Server の可用性や process crash 耐性の保証へ一般化しない |
| Runtime Data Flow のローカル処理 | Desktop / local MCP / 内蔵 Pi |
| Runtime Data Flow の Server・同期・認証境界 | Desktop と Server。API・運用の詳細は [Server README](apps/server/README.md) |
| Electron alpha（`apps/desktop`） | Server オンライン専用の開発用クライアント。録音・ローカル保存を持たず、Reliability Scope の保証対象外。構成は [Electron README](apps/desktop/README.md) |
| Desktop v2（`apps/desktop-v2`） | Server・共通 UI と共有しない独立の Electron 開発版。録音・Mac での文字起こし・要約だけを持ち、録音保全は Reliability Scope より弱い（[Desktop v2 の仕様](docs/spec/desktop/electron-v2.md)） |
| テーマ別の契約 | [Spec index](docs/spec/README.md)。採択と実装・検証の完了は別 |

以下の確認日・適合状況は元の観測時点を示し、文書整理によって再検証済みにはしない。

## Reliability Scope

Dahlia が優先して防ぐ障害は、録音中の MainActor または UI の一時停止によって音声や確定文字起こしを失うことである。
UI の応答性と録音データの保全は別の品質軸として扱う。操作が遅く感じられても durable data が保全される場合があり、
反対に UI が応答していても永続化が遅延する場合があるため、両者を独立に検証する。

設計上の保証対象は次のとおり。

- MainActor が一時停止しても、すでに受理した音声フレームの保存処理は UI の完了を待たない。
- 確定文字起こしと確定翻訳の永続化は、再生成可能な UI projection の処理を待たない。
- 音声保存キューの overflow や永続化失敗を、成功または無言の欠落として扱わない。
- 正常な停止処理は capture、recognition、event pipeline、永続化を順に drain する。

次の障害は現時点の保証対象外である。

- プロセス全体の deadlock、crash、強制終了、メモリ枯渇
- OS、音声デバイス、ストレージ自体の停止または故障
- ディスク容量不足など、データを物理的に保存できない状態

録音専用 helper process は、process-wide hang の再現または計測結果によって必要性が示された段階で検討する。
単に actor や `Task` を追加しても、同一プロセスの CPU、メモリ、GPU、ファイル記述子は分離されない。

## Runtime Data Flow

### Desktop module boundaries

Desktop の共有型・レンダラー・日英ローカライズ・同梱 Skills は `DahliaFoundation` に置く。アプリと
`Contents/Helpers/dahlia-mcp` は同じ Foundation リソースバンドルを読む。アプリ固有リソースとの 2 バンドル構成を維持する。`Dahlia` と `dahlia-mcp` の実行ターゲットが配布位置を解決し、Foundation の不変値 `ResourceLocator` または個別 URL を下位のサービスと画面へ注入する。下位モジュールはアプリバンドルを探索しない。

単一アカウント移行後の旧Piディレクトリと廃止設定は、移行済みデータと競合する内容も含め、旧Application Supportルートの `MigrationArchive/SingleAccount` へ退避してから実行時の場所から除く。退避先はディレクトリ `0700`・設定アーカイブ `0600` とし、Keychainと現在のプロバイダー設定は残す。後片付けの失敗は記録して次の起動で再試行し、移行済みアプリの利用を妨げない。

`DahliaStorage` は共有 Record の GRDB mapping、Storage / Domain 専用 Record の定義と mapping、検索 tokenizer、FileStore、読み取りと書き込みの capability を所有する。Storage / Domain 専用の型は Foundation へ公開しない。チャットとAgentの共有値は `DahliaFoundation` に置き、DBのprotocol conformance・テーブル名・SQLはStorage側に限定する。
`DahliaDomain` はアプリと Local MCP が共用するデータ操作を所有し、`DahliaMCPServerLib` は MCP の受付・検証・応答と画像描画を担当する。
MCP adapter は DB 接続を受け取らず、Domain の問い合わせ・変更 API を使う。検索・画像解析ワーカーの起動と停止は
DB の初期化から分離し、アプリの composition root が所有する。`DahliaAI.BackgroundJobWorker` は解析の並行実行・停止・再試行を、`DahliaDomain.SearchIndexStore` はジョブのリース・取得・解放と索引トランザクションを所有する。ワーカーへ DB 接続を渡さず、画像解析サービスと設定・診断 adapter を注入する。チャット索引は Foundation の文脈コーデックで表示対象本文を取り出す。画像解析結果の `file_text_bodies` への反映と検索 projection の更新は `ScreenshotWriteStore` が同じトランザクションで行い、削除済み・利用不能・stale な画像へ解析結果を書き戻さない。

`DahliaAI.PiRuntimeService` は接続・モデル一覧・生成・サインインの実行を所有し、`PiRuntimeManager` が子プロセスの受付・有界再試行・終了を管理する。実行本体はアプリの型を参照せず、起動コマンド、同梱リソースのURL、バックグラウンド実行方針、シークレット削除、トレース認可を `PiRuntimeAdapters` から受け取る。PiのOAuthのブラウザー操作はUI adapter、`OTelCollector` はアプリ側に置く。トレースのシークレットはプロセス終了時に失効させ、親子トレースの連結は現在の世代に限定する。モデルカタログの解釈とユーザー選択・フォールバック、Pi のインストール・パッケージ操作・Sandbox プロファイル生成はAI側が所有する。同梱カタログ・学習用プロンプト・検証規則は、実行ターゲットから渡されたリソースで解決する。検証規則が欠落した学習内容は保存しない。

`DahliaProviderAccounts` と `DahliaCalendar` は画面や描画状態を所有せず、AppKit を import しない。ブラウザー認証の提示・復帰は Foundation の `AuthenticationWindowPresenting` を介し、UI の `NativeAuthenticationWindow` が呼出元ウィンドウとブラウザーを操作する。Databricks OAuth のブラウザー認可処理も UI から注入する。Apple Calendar の色は CoreGraphics で文字列へ変換して公開する。非 UI ターゲットへの AppKit import は依存検査で拒否する。

`dahlia-search-ranking-benchmark` はアプリへ同梱しない開発用CLIであり、Domain・Storage・GRDBへ依存する。明示された検証用DBを読取専用で開き、索引世代と候補ごとの検索順位を計測する。アプリとLocal MCPにはDB接続を公開しない。

`DahliaAI.ChatSessionEngine` はユーザーとAgentのスレッドの接続・要求・実行状態・承認・イベントを単一所有する。AgentOrchestratorは取り込みの実行方針・timeout・cursor commit、AgentLearningEngineは学習処理を所有する。セッションの共有actorには同期履歴問い合わせが残り、優先度や障害ドメインの完全分離は保証していない。履歴・Agent・Inbox・学習のデータ操作は同じ AI ターゲットの機能別 Store が所有し、Storage の capability と GRDB を使う。設定ツールはMainActorのprotocol、Calendar書き込みはDomainのprotocolを使う。アプリは `ChatSessionAdapters` を通じてバンドル解決・学習内容の検証・再起動方針・診断・Omnigent実行を注入する。

`DahliaUI` は native Views、表示モデル、Feature Stores、画面操作サービスと全5系統のWebViewを所有する。チャットの入力・履歴・ターン状態・承認は独立した観察モデルが持ち、`ChatSessionController` はサービス呼び出しと状態間の遷移を調整する。入力の変更は履歴ウィンドウを更新せず、確定履歴と送信準備中の表示は同じ timeline が管理する。UI と app、MCP は GRDB / Storage を import せず、SQL と監視クエリは Domain または機能を所有するターゲットの Store が扱う。接続 capability は Storage の `ReadDatabase` / `WriteDatabase` に統一し、`DatabaseEngine` が同じ SQLite 接続を提供する。構成側は capability を機能別 Store の生成へ使い、表示専用モデルには機能別 Store を渡す。SQL と監視クエリはデータ操作層に限定する。アプリの構成ルートは同じ設定・Pi Runtime・録音Storeを Runtime / Calendar / Recording / Navigation の型付きスコープへ束ねて画面へ渡す。画面はアプリ全体のサービス一覧を参照しない。起動側の AppBootstrap が構成ルートを保持し、ウィンドウの有無でサービスの寿命を変えない。更新UIは `AppUpdating` 経由で app の Sparkle adapter を呼ぶ。復元準備フラグは同じグラフの `BackupRestoreState` を録音とバックアップで共有する。

全5系統の WebView は `DahliaWebSurfaceHost` が非永続構成・外観・受信元検証・後始末・復帰タスクを所有する。Transcript / Chatは共通watchdog、Canvas / Slidesは1件ずつの描画受付と共通watchdogを使う。非表示時はフレームを待たず、再読込は古い完了通知を無効にする。Notesの編集はネイティブへ即時に渡し、WebContent終了時は受理済み編集を保存してから通常文書・下書きの保存状態を再構築する。保存失敗時は未保存編集を保持して再試行し、古いcheckpointへ置換しない。全5系統の受信bridgeは `WebSurfaceMessage` が型と入力値を検証する。UI と MCP のローカルファイル scheme adapter は `DahliaWebSupport` で共有する。リソースは app / Foundation の2バンドルに保持し、アプリ所有の `ResourceLocator` を画面の environment とサービスの initializer に渡す。独立ウィンドウも同じリソースを使う。各機能は表示差分とフロー制御、再読込または保存を伴う復帰手順をホストへ渡す。ホストは文書の復帰を重複実行せず、取り消した旧処理の完了で新しい復帰を解除しない。

Preferences は注入した `PreferencesStore` と `PreferenceKey<Value>`、Workspace・Agent・provider の永続設定は各機能の Store、secret は Credential Store が所有する。Views の `@Preference` も同じ保存と無効化を使う。ViewModelは生のUserDefaultsを保持せず、同じsuiteを読む `PreferencesAccess` の型付きキーと機能設定APIを使う。既存serializerは下層の設定オーナーに保持し、旧値の補正と削除済みproviderの拒否を維持する。Pi モデル変更は各 runtime、provider 一覧・選択・資格情報とアカウント設定変更は注入した ProviderAccountDirectory が所有する型付きイベントで伝える。同じ provider account の Calendar と Drive はイベントを共有し、別の構成グラフには配送しない。購読は同期登録し、即時無効化は直接観察、非同期処理は順序を保つストリームを使う。NotificationCenter は OS・プロセス間の境界に限定し、サインアウト時の世代無効化・資格情報削除・イベント配送の順序を維持する。

[Desktop architecture plan](docs/plans/2026-12-09-desktop-architecture-zero-base-redesign.md) の各ターゲット境界は lint で固定する。署名済みアプリでの録音・認証・復元は実機検証ゲートとする。
Record と出荷済みマイグレーションは `DahliaStorage`、Project の変更とファイル移動・ロールバック、検索 SQL、Meeting の読み取り・書き込み、要約ファイルの保存先解決と書き込みは `DahliaDomain` が所有する。
会議の問い合わせと変更は `MeetingReadStore` / `MeetingWriteStore`、Workspace と Provider 設定は対応する Store が所有する。親の削除は共通の `RecordingAudioDeletion` が清掃計画を永続化し、原本を元パスに保持したまま DB transaction を実行する。DB commit 後だけ音声を清掃する。起動時は親が残る計画を取り消し、削除済みの清掃を再試行する。清掃失敗は削除成功や起動を妨げない。下書き作成と最初のノートは Domain の同じ非同期トランザクションで保存し、受理済みの編集は画面遷移後もキューが保持する。失敗した最新の編集は再試行対象として保持し、終了時に保存できなければ終了を中止する。遅延した完了は別の会議の表示を変更せず、古い再試行は新しい編集を上書きしない。生成要約の反映と処理状態の更新も Domain の同じトランザクションで実行する。`DahliaCapture` は音声 capture・逐次認識・イベント ingress・画像取得を所有し、DB・UI・アプリ設定に依存しない。
録音と要約が共有する処理状態とその更新 Store は Domain に置き、AI から Capture へ依存させない。
`DahliaRecordingWorkflow` は SQLite への transcript 保存、録音音声の登録と reconciliation、バッチ文字起こしと録音後処理の復旧判定を所有する。
`PostRecordingPipeline` が未完了録音の復旧対象を判定し、ジョブ ID を検証して処理段階、再試行、キャンセル、失敗通知の既読状態を更新する。
全 session の SQLite 完了マーカーから要約の準備完了を判定し、Foundation の `PostRecordingSummaryTrigger` へ一度だけ依頼する。録音停止後の自動処理と起動時復旧は同じ再開処理を通り、確認画面を介さず保存済みの言語設定を復元する。通常時も復旧時も同じ処理 ID が有効な場合だけ確認を commit する。後続処理は enqueue 前に登録し、登録中のキャンセルでも再開しない。要約の全文入力読み取り、生成時点の期待値検証、生成結果の保存と Workspace 書き出しは `SummaryWorkflowEngine` が MainActor 外で実行し、表示側へ型付きの進捗を返す。確認画面は提示時点の処理 ID を保持し、後から再試行された処理を変更しない。`PostRecordingSummaryExecutor` は画面モデルなしで生成から書き出しまで実行できる。保存済み処理型と言語識別子の互換デコードは Domain / Foundation が所有し、Domain と Local MCP は Capture / WhisperKit に依存しない。要約エンジンの stage イベントは有界ストリームで表示へ渡し、SQLite 保存・Workspace 書き出しは MainActor の消費を待たない。生成と画像入力準備は MainActor 外で行う。`SummaryRequestQueue` は文字起こし入力群の完了・失敗、旧入力の同一保存先での統合、会議ごとの受付状態を所有し、表示ジョブの進捗から実行可否を判定しない。`SummaryWorkflowCoordinator` は受け付けた実行を保持し、同じ会議の保存・書き出しを直列化しながら別会議を並行処理する。手動と録音後・復旧の実行経路はこのオーナーを共有し、画面の購読終了は実行を取り消さない。明示キャンセルは保存済み処理 ID を検証した後に対象実行を取り消す。アプリ終了では実行を取り消して完了を待ち、未完了の保存済み段階を次回の復旧用に保持する。
表示状態はMainActor上のObservationで管理する。`MeetingDetailStore` は会議の読込・下書き・編集キューと表示コンテキスト、`BatchTranscriptionStore` は復旧・確認・再試行・バッチ進捗、`RecordingStore` は録音操作と停止調整を所有する。`MeetingNotesStore` はノートのdebounceと受理済み編集、`ScreenshotCaptureStore` は撮影対象・自動撮影・削除と表示projection、`SummaryWorkflowStore` は要約の要求キュー・表示ジョブ・文書projectionを所有する。会議読込と要約読込は世代で古い完了を退け、生成・保存と表示の購読終了を分離する。設定モーダルは `SettingsModalDestination` の入力値と識別子をwindow navigationに保持し、window hostがViewを構築する。チャット遷移は型付きコマンドをホストが受理するまで保持する。

`RecordingActivitySource` は Capture の準備から停止完了までの lease とアプリの前後処理を合成し、型付きストリームを配信する。
AI は注入された `RecordingActivityObserving` を購読し、同期的な保存直前の適格性チェックにも同じ現在値を使う。
`DahliaFoundation.PreferencesStore` が既存キーと suite を保って設定アクセスと変更通知を所有する。`AppSettings` と設定 View は Observation / Bindable を使い、移行を注入された suite 内で実行する。画面の `Preference` binding も同じストアを使い、明示した suite または environment のストアを優先する。設定キー・保存形式・登録済みデフォルトは維持する。録音とライブ字幕も注入した設定を監視し、録音再構成は変更された入力に限定する。
`DahliaProviderAccounts` は Databricks / Google の OAuth、Google Calendar の HTTP 通信と Databricks プロキシ認証、Drive / Volume の通信、Unity Catalog metadata、共通 HTTP / OAuth 値処理を所有する。プロバイダー設定の共有値は Foundation、JSON 更新 Store は ProviderAccounts が所有する。通信処理と SQL は別の型へ分ける。
`DahliaCalendar` は Apple / Google のカレンダーストアと接続コレクションを所有し、SwiftUI・AI に依存しない。予定書込 Store は Storage / GRDB を使う。カレンダー選択と有効接続は Foundation の `CalendarPreferences` を介して注入した `PreferencesStore` へ保存する。既存の JSON 文字列・配列・未設定と空選択の区別を保つ。ストア・接続コレクション・自動録音予約・上位の会議検出は Observation を使い、コレクションの予定・接続状態は各ストアから導出する。使い捨ての予定キャッシュは専用 actor が読み書きし、書き込みと接続解除時の削除を同じ順序付きレーンで処理する。アプリは接続・ストアの factory、OAuth 完了ページ、サニタイズ済み診断 adapter を注入する。プロバイダー一覧の同期参照は起動時と保存成功後に公開するメモリスナップショットを使い、SQLite を読まない。
プロバイダー接続一覧は AppContainer が所有する `ProviderAccountDirectory` のインスタンスに保持し、OAuth・Google 登録・Pi・Calendar・Backup・Tracing に同じ一覧を注入する。DB 保存に成功してから公開し、別のグラフへ接続を共有しない。設定アクセスは `PreferencesStore` と同じ suite を持つ `PreferencesAccess` を介する。出荷済みマイグレーション内の既定値参照は履歴の一部として凍結する。

設定カタログの型付きアクセスと変更可否は Domain の `SettingsCatalogDomain`、画面の遷移はアプリの `SettingsUIRouter` が所有する。AI の設定ツールとカレンダー読み取りは起動時にサービスを注入し、画面と同じカレンダー選択・接続状態を使う。`AppBootstrap` が復元・DB 準備・単一アカウント移行を完了してから `AppContainer` を構築する。サービス起動まで成功してから各 Scene へ同じグラフを公開する。準備中の OS リンク・通知アクションは AppDelegate の一時キューで受け取り、準備後に既存のウィンドウ操作・通知サービスへ順に渡す。Databricks OAuth、Pi Runtime / Chat、画像 Content Provider / Loader はこのグラフで一度だけ生成し、認証・Calendar・Backup・Tracing・Omnigent・要約・画像検索・画面へ同じインスタンスを渡す。Pi の認証変更は対応する Runtime の Chat にだけ通知し、機能サービスの `static let shared` は持たない。`AppLifecycleCoordinator` が DB 準備後のサービス起動と実行時の DB・画像配信・検索ワーカーを所有する。`ShutdownCoordinator` は Document 保存・起動との同期・録音と保存の drain が成功した後だけ、サービスと Pi を停止する。会議検出とカレンダー取得の停止は保存済み選択を変えず、停止前の取得結果を受理しない。会議通知・カレンダー・メニューからの起動は `MeetingLaunchCoordinator` に集約する。カレンダー、通知、ウィンドウ操作、ナビゲーション、ライブ Canvas、音声プロセス監視と保守タイマーは `AppContainer` が所有し、画面とサービスへ注入する。会議検出の停止では監視解除と通知取り消しを待つ。保守タイマーは実行中の同名処理を重ねず、他の処理の完了で次の tick を遅らせない。終了時はタイマーと実行中の処理を取り消して完了を待つ。
`AppSettings`、インスタンス単位の `SettingsCatalog`、Workspace AI 設定、トレーシング設定、Google アカウント一覧、Pi パッケージ管理とヘッダーヘルプ timeline も同じルートが所有する。Pi の準備状態は Runtime が所有するストアで管理し、UI モデルへ問い合わせない。最初の設定反映の enqueue 前に待機状態を確立し、準備済みの設定変更では初期化を繰り返さない。トレーシング設定の停止は監視・取得タスクの取り消しと完了待ちを行い、終了前の取得結果を拒否する。Google 認証解除マーカー、Agent 学習設定と起動復元の画像変換マーカーも注入した設定 suite を使い、キー・値型・旧設定 fallback を保つ。画像変換の終了時にはタスクの取り消しと完了待ちを行う。
認証 DB の接続 capability もルートが所有し、OAuth・Google 登録・設定カタログ・ストレージ保存先の読み書きへ注入する。別グラフの DB を全体共有から取得する経路は持たない。履歴の準備に失敗した場合は起動を停止し、途中まで起動したサービスも終了する。Pi の Runtime / Chat は `PreferencesStore` と同じ suite の reader を使い、プロセス起動・モデル選択・MCP・学習・Curator・履歴復旧も注入した設定を参照する。ターゲット依存と import の制約はアーキテクチャ検査で固定する。

Server のバックグラウンド処理は共通の永続キューから実行し、Node の子プロセス数と各プロセスの並列数を設定できる。Cloudflare は一つの起床通知 Queue から同じ claim・lease・種類別上限を使う。Server の実行状態・lease・試行回数・待機時刻は `jobs.queue` だけが保持する。インフラ障害・入力準備待ちは別の `dispatch_attempts` で3回までとし、用途別の処理試行上限や rate limit の返却条件は維持する。UUIDv7 ID と一意な `dedupe_key`、種類別に検証した運用情報の `payload` を使い、正本更新と同じ transaction で登録する。要約の暗号化入力・stage・公開 ID は専用テーブルに残す。保存は queue の ID・lease・generation・期限と正本の revision/hash・認可を同じ transaction で検証する。キャンセルや実行中の更新でも有効な lease を保持し、現行の種類のジョブは並列数と同一 target の排他に数える（退役した種類の行は数えない）。Desktop の `BackgroundJobWorker` は検索・画像解析を `jobs_background` で管理し、全体2枠、検索1・画像2を上限とする。録音と文字起こしの永続化、バッチ文字起こし、同期トランザクション、Documents は既存の専用経路を維持する。

音声と文字起こしの mode／ライブ機能の組み合わせ、データごとの永続化境界、開始・停止・異常時の runtime scenario は
[`音声・文字起こしデータフロー`](docs/architecture/audio-transcription-data-flow.md) を正本とする。

```text
MicrophoneAudioCaptureSession / SystemAudioCaptureManager
    ↓ capture callback
AudioSourcePipeline
    ├─ session-relative timestamp assignment (synchronous, lock-bounded)
    ↓
AudioFrameRouter
    ├─ recording-critical lane
    │   SegmentedAudioSourceWriter.appendBuffer
    │       ↓ bounded queue; overflow becomes an explicit recording error
    │   immutable audio segments
    │
    └─ live-recognition lane
        LiveAudioFrameWorker
            ↓
        AudioBufferBridge → SpeechTranscriberService
            ↓ TranscriptionEvent
        TranscriptionEventPipeline
            ├─ bounded live-caption relay
            │   └─ MainActor → LiveCaptionStore
            │
            ├─ UI lane
            │   ├─ latest preview / bounded reloadable projection
            │   └─ TranscriptStore
            │
            └─ persistence lane
                TranscriptPersistenceWriter
                    ↓
                GRDB / SQLite
```

`RecordingSessionController` actor が capture、recognizer、segmented writer、batch scheduler の runtime resource を所有する。
`RecordingStore` は録音要求と停止シーケンスの調整を担当し、AVFoundation や Speech の
runtime resource を所有しない。

`TranscriptStore` は再読込可能な bounded UI projection であり、確定文字起こしの正本ではない。
完全な文字起こしを必要とするサマリー、書き出し、外部アクセスは SQLite を MainActor 外で読む。
macOS の手動要約は録音中も実行でき、入力読込時点で SQLite に保存済みの文字起こしを使う。バッチ録音のライブ初版も対象とし、未確定の発話や読込後の追記はその要約に含めない。録音停止の確定処理中やバッチ文字起こしの処理待ち・実行中は引き続き生成を制限する。
カレンダーの会議参加リンクは録音中も開ける。録音開始の可否はリンクを開く操作と独立して判定し、進行中の録音を重複して開始しない。
録音音声は writer queue への受理や partial CAF への書き込みではまだ durable ではなく、検証済みの immutable CAF と
対応する SQLite state が `ready` になった時点で再読込可能な正本となる。

Desktop は画像の原本だけを永続保存し、本文の部分保持はしない。
文字起こし原文・要約・画像解析本文は専用の本文テーブルへ保存し、metadata・翻訳・音声特徴量・端末固有参照から分離する。アプリと MCP の完全な本文読取は共通 `TextContentAccess` が同一 DB snapshot 内で検査・取得する。
Desktop のスクリーンショット本体は Application Support の共通ファイルストアへ保存し、SQLite には画像のファイル参照を保持する。
ファイルを検証・確定してから画像 metadata を SQLite transaction で保存する。
表示・解析・書き出しは `ScreenshotContentProvider` が移行待ちの旧 BLOB と共通ファイルを解決する。
一覧用 `thumb_480`（長辺最大480px）、`thumb_1280`（1280px）、プレビュー用 `thumb_1568`（1568px）、`thumb_1920`（1920px）は Node Server が要求時に生成し Volume に永続化する。生成非対応の環境は variant を広告しない。Web の画像リンクは1568px版を開き、原寸リンクも提供する。Desktop はスクリーンショットの全領域を撮影時の解像度の WebP 品質80で保存し、切り抜き座標は別メタデータに保持する。旧ローカル画像の WebP 変換でも解像度を維持する。表示・要約・OCR・キャプション・MCP の画像応答には座標を透過的に適用する。MCP の `file_path` は切り抜き前の原本を指し、`crop_rect` はその原本に対する正規化座標を返す。Workspace Markdown が参照する切り抜き画像は、アプリと helper の両方で Markdown の更新前に原本から生成する。要約前のスクリーンショット選別は長辺480px、要約と OCR・キャプションへの画像入力は切り抜き後に長辺1568pxを上限として縮小する。チャットの添付画像は1280px上限を使う。
MCP の本文・画像の cache miss は同梱 helper 用 broker でアプリの共通 provider に取得を依頼する。
broker は非同期 I/O を使い、同時処理を2件に制限する。タイムアウトで取り消した取得も完了まで枠に数え、終了時は取得を drain してから provider を停止する。全文取得は既存のページ単位の期限を保つ。
`files` は Workspace 所有の原本と metadata、`meeting_attachments` は会議への独立した紐付けを保持する。端末の保存先は FileStore/index.sqlite と local/files/{fileId}/original。索引は WAL と5秒の busy timeout を使い、読み取り専用ヘルパーと書き込みを並行実行する。
会議・Workspace・Project の削除は、分割録音の capture／reader lease を保持して清掃計画を永続化し、親レコードの DB commit まで音声を元パスに保持する。DB 失敗時は計画だけを取り消す。清掃は永続ボリューム UUID とファイルの inode・作成時刻の一致を確認し、確認不能なら原本と計画を残す。記録した親パスの同一性をルート側から確認してから配下を個別に照合し、ディレクトリは空の場合だけ非再帰的に削除する。清掃の失敗や外部ボリュームの不在は起動を妨げない。スクリーンショットの FileStore は index の削除 commit が成功した後に原本を削除する。起動時の無条件な孤立ファイル削除は行わない。
Desktop は Dahlia Server と同期しない（2026-11-23 にユーザーが承認して削除した）。Server を正本とする Web の同期は Server 側に残る。
Server 側の契約は [同期の仕様](docs/spec/shared/sync.md) を参照する。

利用テレメトリは録音・永続化の正本から独立した lossy projection である。`RecordingStore` などの owner は低頻度の
workflow 境界で型付き `UsageTelemetryEvent` を生成し、`UsageTelemetryService` が公式 SDK の非ブロッキングキューへ渡す。内蔵 MCP helper も型付きの粗い tool-call event だけを専用 adapter へ渡し、外部 MCP client は計測しない。
SDK 初期化時の cache I/O は background で行い、準備完了前のイベントは欠測を許容する。送信完了を待たず、独自の再送・永続キューを持たない。許可データと SDK 境界は
[`匿名テレメトリ収集ポリシー`](docs/telemetry.md) を正本とする。

Calendar参加者は、ContactやOrganizationへ名寄せせず、Calendar Eventのスナップショットとして保持する。

```text
Google Calendar / EventKit
    ↓ CalendarEvent.participants
CalendarAttendeeNormalizer
    ↓ person・有効なemail・現在ユーザー除外・正規化emailで重複排除
calendar_events.attendees_json
    ↓ writable Server WorkspaceのMeeting更新
meetings.calendar_event.attendees
    └─ encrypted Workspaceではcalendar_event全体をencrypted_payloadへ格納
```

Desktopはemailと表示名だけを保存し、Serverは旧Desktopがattendeesを省略した更新では既存値を維持する。
空配列は参加者だけを消去し、`calendarEvent: null`はCalendar Eventスナップショット全体を消去する。
廃止した顧客インテリジェンスについて残る制約は[参加者スナップショットの仕様](docs/spec/shared/calendar-attendee-snapshots.md)に書く。

任意の Dahlia Server runtime は内蔵 Pi の provider transport を所有し、macOS の録音・文字起こし critical path には入らない。
macOS アプリのアカウントは 1 つで、Workspace はアカウントに属さない。外部への接続はプロバイダーアカウントとして `provider_accounts` に登録し、OAuth credential と remote identity は
接続 UUID ごとに Keychain が所有し、token 利用側は接続を指定する。サインアウトは選択した接続の credential を削除し、アカウントの履歴と設定は残す。Pi の agent directory は
`~/.dahlia/pi` の 1 つで、Pi のプロセスはアカウントに 1 組だけ持つ。モデルは
OpenAI (ChatGPT subscription) と Anthropic (Claude Pro/Max) のサブスクリプション、Databricks の各接続の AI Gateway から選ぶ。この境界は
[内蔵 Pi runtime](docs/spec/desktop/pi-runtime.md#provider)を正本とする。
Better Auth、Gateway 管理 metadata、meeting sync は単一の Drizzle application database を共有する。PostgreSQL は生成済み認証 table を
`auth`、Dahlia 所有の全テーブルを `app` schema に置き、参照は `app → auth` の方向とする。
`DAHLIA_DATABASE_TYPE` は `sqlite`、`postgres`、`lakebase`、`hyperdrive` から選び、SQLite／PostgreSQL の接続先は
`DAHLIA_DATABASE_URL` で指定する。Node は SQLite／PostgreSQL／Lakebase、Workers は Hyperdrive／PostgreSQL を扱う。
Lakebase は公式 `@databricks/lakebase` connector で OAuth credential を更新する。
database 選択は認証および AI backend と独立する。`DAHLIA_AI_BACKEND` で Databricks、Cloudflare、OpenAI を選択し、Databricks Responses は Apps proxy の `X-Forwarded-Access-Token` を優先して、ない場合は App service principal の短期 token を使う。その他は `OPENAI_API_KEY` と必要に応じて `OPENAI_BASE_URL` を使う。
Databricks Apps の header identity は sessionless だが、認証・administrator・Server canonical data のため Lakebase を使用する。
AI Gateway は `AIGatewayBackend.listModels` と `responses(body, context)` を共通境界とする。Databricks は `/ai-gateway/codex/v1` のモデル一覧・metadata・モデル認可を正本とし、モデル ID をそのまま上流へ渡す。OpenAI と Cloudflare は `DAHLIA_FOUNDATION_MODELS` で公開モデルを列挙し、通常の Responses は列挙された ID だけを受け付ける。それぞれの JSON catalog が一致する slug の metadata を供給する。上流ヘッダーの構築は各 backend が所有する。
Server 共通層は `DAHLIA_CODEX_AUTO_REVIEW_MODEL` による予約モデル上書きを所有し、設定された上流 ID はスキーマを補完せず転送する。
Responses request は上限内で検証し、upstream response body は streaming relay する。request と response の content は DB、cache、analytics、application log へ保存しない。
Databricks request tags には認証済み user ID を付与する。Model Alias テーブル・store 型・CRUD と管理画面・API は廃止する ([Backend モデル契約](docs/spec/server/gateway.md#backend-モデル契約))。

```text
Dahlia macOS / installed Pi
    ↓ authenticated OpenAI Responses request
/api/v1
    ├─ Better Auth OAuth access token
    └─ Databricks Apps / trusted proxy identity
        ↓ backend model resolution + Server auto-review override
    OpenAI-compatible upstream adapter
        ↓ deployment credential or forwarded Databricks user token
    upstream Responses API

Drizzle application store (SQLite, PostgreSQL, Lakebase, or Hyperdrive)
    ├─ auth: 共通 user directory + session/OAuth/organization/Team membership
    └─ app: Workspace + Project + principal permission + meetings + transcript_segments + screenshots
            + search projections + sync receipts / changes + jobs

/mcp
    ├─ Workspace permission-scoped synchronized meeting read tools
    └─ Dahlia Memory tools (mcp:memory:read / mcp:memory:write)

/api/v1/transactions
    └─ immutable Workspace-scoped domain operations → atomic canonical commit
/api/v1/workspaces/{workspace_id}/meetings/{meeting_id}
    ├─ transcript patch chunks
    └─ screenshot metadata + local / S3 / R2 / Databricks Volume bytes
/api/v1/events + /api/v1/workspaces/{workspace_id}/changes
    └─ SSE invalidation + cursor-based canonical catch-up

app.workspace_permissions
    ├─ user / Better Auth organization / Team principal
    └─ admin / editor / viewer（Organization所属だけではアクセスを付与しない）
```

`/mcp` は MCP 2026-07-28 の stateless endpoint とし、accounts mode では DPoP-bound access token と exact resource audience を必須とする。`mcp` と `mcp:read` は既存の会議参照 tool を許可する。Dahlia Memory は独立した `mcp:memory:read` / `mcp:memory:write` を使い、認証済み本人の個人領域と現在認可された Workspace 領域を分離する。Router は候補の提案に限定し、共有保存は明示的な指示と書き込み権限を必要とする ([仕様](docs/spec/server/dahlia-memory.md))。Desktop が main API を呼ぶ capability scope は `all-apis` に統一する。Node の authorization server は CIMD を提供し、RFC 7591 DCR は開かない。Databricks Apps の header mode では Apps proxy が OAuth 認証を完了済みのため、転送 identity を owner として使う。

Cloudflare では Hono Worker は `/api/**`、`/.well-known/**`、`/mcp`、`/healthz` だけを処理する。React SPA と静的 asset は
Workers Static Assets が直接配信し、Worker 内から asset binding を呼ばない。`/dashboard/**` の navigation は
`index.html` へ fallback する一方、API と discovery の未定義 path は Hono の 404 を維持する。

Gateway、認証 store、upstream、storage の停止は Server 操作だけを失敗させる。macOS の起動、録音、音声保存、文字起こし、
閲覧、検索はこの runtime を待たない。Server Workspace の Project、meeting、summary、transcript 原文、screenshot、OCR、AI caption は Web と Server が扱う Server canonical data である。Desktop はこれを同期しない。Server Workspaceの所有主体は変更不能なOrganizationとする。Workspace Adminがuser／Organization／Teamへadmin・editor・viewerを付与し、Admin／Editorは内容を編集、AdminだけがWorkspaceの設定・共有・削除・reset・全内容移管を行う。本人用Workspaceはpersonal_user_idで識別し、本人かつ現在のOrganizationメンバーに限定する。Personal OrganizationとOrganization.kindは廃止した。Header認証では設定されたメールヘッダーを識別に使い、初回登録時だけドメイン組織を作成・参加する。
PostgreSQL／LakebaseではBetter Authの機械生成migrationとDahlia application migrationを別ledgerに置き、認証方式によらず
`auth`、`app`の順で適用する。Header identityは検証直後に`auth.user`へ射影し、Webはaccountsと共通のBetter Authセッション・Organization APIを使う。保護操作では検証済みHeaderを引き続き必須とし、Cookie本人不一致を拒否する。Serverは各identity transactionで
`app.user_id`だけをtransaction-localに設定する。Workspace/content RLSは`app.workspace_permissions`を評価し、organizationとTeam membershipを
`auth.member`と`auth.team_member`から直接解決する。
Server は meeting の名前・説明・summary 表示本文と screenshot の OCR・caption を domain transaction 受理時に自前で token 化し、
共通の `app.search_documents` projection を canonical row と同じ transaction で更新する。PostgreSQL は GIN、Lakebase は
`lakebase_text`、SQLite は FTS5 を使う。Node で embedding model が設定されている場合だけ、App service principal による
非同期 worker が summary／OCR／caption の自然文から再生成可能な vector projection を作る。Lakebase は `lakebase_vector`、
その他の PostgreSQL は pgvector、SQLite は exact cosine を使う。query 時は FTS と vector の上位候補を
RRF で統合し、embedding の未設定・未完成・障害時は FTS に縮退する。transcript と内部識別子は Server 検索対象に含めず、
すべての検索 query は `workspace_id` 経由の permission／RLS を通す。D1 adapterは削除し、WorkerはPostgreSQL／Hyperdriveを使用する。
Desktopで作成した画像はMacの内蔵 Pi でOCR・captionを生成する。Serverは同期や不足データの巡回から画像解析を開始しない。旧版で受付済みのジョブだけ既存の認可・lease・revision検証で処理する。
AI設定とミーティング設定（文字起こし・ライブ字幕・スクリーンショット）はこのMacのアプリのアカウントに保存し、Workspaceの既定出力言語だけをWorkspaceに持つ。文字起こし・要約の実行場所は[操作元の契約](docs/spec/shared/account-scoped-desktop-inference.md)に従う。プロバイダーアカウントの追加・削除では Pi を止めず、待機中のチャットから新しい設定で開き直す。
翻訳文、音声、SQLite file、note、tag、calendar、
Project は階層参照と meeting 絞り込みのためだけに同期し、Server の全文・vector projection へは含めない。transcript の `audio_source` は `mic`／`system` の収録経路、nullable な `speaker_label` は将来の話者分離ラベルとし、音声特徴量は同期しない。runtime と data boundary の判断は次を正本とする。

- [Server database と認可 identity](docs/spec/server/database-and-identity.md): schema、Workspace permission、content RLS、header user 射影。
- [Server の Remote MCP](docs/spec/server/remote-mcp.md): DPoP、CIMD、request 上限、ログの扱い。
- [Databricks upstream identity](docs/spec/server/databricks.md#upstream-identity): Responses と background AI の認証境界。
- [Canonical sync](docs/spec/shared/sync.md): Workspace／Project、transcript 話者モデル、Web からの変更（Desktop は同期しない）、revision、transaction、delta、SSE。
- [Workspace 共有と管理者](docs/spec/server/sharing-and-administration.md): shared read、Organization／Team 共有、Server 管理者権限。
- [Server Hybrid 検索](docs/spec/server/search.md#hybrid-検索): 同期済み content の検索 projection。

### 起動準備と録音開始

メインウィンドウは起動準備中も処理名と待機案内を表示する。プロセスロック取得後、
バックアップ復元とDB変換をMainActor外で順に完了させてから、ワークスペースとサービスを構成する。
実行ターゲットの `PreparedAppDatabase` が DB 準備を所有し、`AppStartupModel` は共有の起動段階値を表示して起動タスクと終了待機を管理する。
DB初期化失敗は起動を止める。復元の失敗・一部失敗は利用可能なDBの準備完了後に確認を求め、
「続ける」まで録音を開始しない。起動中の終了要求は、復元・DB初期化とサービスの終了処理登録までは
所有された起動タスクの完了を待ち、その後のワークスペース取得はキャンセルしてサービスを停止する。

Desktop Pi は、会話の run に起点と権限を保存し、Item を run に関連付ける。
メモリーとスキルの変更記録はアプリのアカウントの Mac 内 GRDB に置き、Workspace バックアップへ含めない。
Hermes のふり返りと Curator の統合パスは utility の独立した1本を共有し、録音中・非選択アカウントでは開始しない。
時計はアプリの `Housekeeping`（1分刻み）が持ち、ふり返り・Curator は各自の回数間隔で判定する。
無人実行の履歴は `agent_system_runs` に置き、chat_threads・検索索引・バックアップに入れず、30日で消す。
繰り返しの予定はエージェントのタイマーが同じ `Housekeeping` の毎分の処理で受信箱にイベントを積み、エージェントが振り分ける。
[自己学習](docs/spec/desktop/pi-self-learning.md)・[always-on エージェント](docs/spec/desktop/always-on-agent.md)を参照。
always-on エージェントの取り込みも同じ `Housekeeping` が毎分判定し、全エージェントの Source を1本ずつ、`intake` プロファイルの Pi（その Source の読み取り専用 MCP と記録ツールだけ）で読む。
エージェントの正本は `agents` の行で、Source・イベント・タスク・Item は `agentID` でそのエージェントに属する。記録先は `agent_event_inbox` で、状態の遷移は `AgentInboxService` だけが行い、エージェントを指定して読み書きする。会話と振り分けは各エージェントの1本の現行のスレッドが `bot` プロファイルの Pi（`~/.dahlia/agents/<フォルダ名>` の home で動き、Dahlia の読み取りとスレッドの tool だけ）で行い、新しいイベントがあると件数だけの無人のターンがそのエージェントのスレッドの待ち行列に積まれる。仕事はエージェントが `thread_launch` で起動する通常のスレッドが行い、そのスレッドが `agent_tasks` のタスクになる。結果は既存のスレッド間の通知でそのエージェントに戻る（`ChatSessionEngine+DahliaBot`、作成・変更・削除は `AgentOrchestrator+Agents`）。取り込みは Source のエージェントの home で動く。録音中は通知のターンを開始せず、実行中の取り込みと通知のターンも閉じる。エージェントが依頼した run は録音中も動く。Server 同期・バックアップに含めない（[always-on](docs/spec/desktop/always-on-agent.md)）。

## Workload Classes

機能全体ではなく、処理の各段階を durability、latency、overload behavior によって分類する。
同じユーザー操作でも、ボタンの状態更新は interactive UI、DB commit は durable work、
補助画像の prefetch は rebuildable UI になり得る。

| Class | Examples | Required behavior |
| --- | --- | --- |
| `recording-critical` | capture callback、timestamp 付与、audio routing、writer への受け渡し | 短時間・有界・non-suspending。MainActor を待たず、欠落を隠さない |
| `durable` | immutable audio segment、確定文字起こし、確定翻訳、ユーザーが確定した保存操作 | 順序と完了を追跡し、停止時に drain する。失敗は呼び出し元へ返す |
| `interactive UI` | 選択、画面遷移、開閉、操作開始のフィードバック | 重い処理を待つ前に応答し、投機的処理より優先する |
| `rebuildable UI` | preview、表示 window、画像・Markdown cache、prefetch | 有界、キャンセル可能、集約または再生成可能にする |
| `lossy observability` | 匿名の workflow event、技術診断 | 中核処理を待たせず、内容データを持たず、欠測を許容する |

durable work を開始する UI は、操作を受理したことと保存が完了したことを区別して表示する。
先に UI を更新する場合でも、永続化失敗を成功として隠さない。

## Execution Context Rules

同期 API か非同期 API かではなく、処理時間、入力サイズ、待機可能性、状態所有権から実行場所を決める。

| Work | Default |
| --- | --- |
| 小さく上限が明確な値変換、状態参照、UI 状態変更 | 同期処理のまま保つ |
| capture callback 内の timestamp 付与と routing | lock 範囲を小さくした同期処理。`await` や callback ごとの `Task` を入れない |
| DB、disk、network、同期 OS query、画像・文書解析など入力サイズ依存の処理 | MainActor 外の所有された service／worker で実行する |
| 長寿命な可変 runtime と順序保証 | actor または明示的に同期された owner に閉じ込める |
| 高頻度イベントから UI への通知 | batch、window、latest-wins など、意味に合う粗い境界で hop する |

追加のルール:

- `async` は実際の suspension、isolation crossing、非同期 lifecycle がある場合に使う。将来重くなる可能性だけで追加しない。
- actor は状態の直列化境界であり、専用 thread や priority queue ではない。優先度の異なる処理を一つの actor に無差別に集約しない。
- lock 内では I/O、外部 callback、unbounded allocation、`await` を行わない。
- queue と stream は、容量、overflow 時の意味、終了方法、drain 方法を所有者の契約として定める。
- unbounded queue は、drop した入力を再生成できず、別の durable source of truth もない場合に限って使い、理由と停止時の
  drain を明記する。この例外は process-wide stall や OOM を保証対象へ追加するものではない。
- ソース内の `Task.detached` は lint で禁止する。DB は GRDB の非同期 API、disk・同期 OS query・入力依存の処理は明示的な `@concurrent` service method、長寿命の処理は停止・drain を所有する worker を使う。
- Apple framework の同期 API を `Task {}` で包むだけでは MainActor から離れない場合がある。呼び出し元の isolation を確認する。

realtime-only recognition は、batch 音声という再処理可能な正本を持たないため、`LiveAudioFrameWorker` と
`AudioBufferBridge` の lossless queue を意図的に unbounded とする。batch 音声を保存する mode では live recognition を
rebuildable projection として bounded latest-wins にできる。この選択はモードごとに行い、同じ capture frame を
recording-critical lane から捨てる根拠にはしない。

## UI and Interaction Responsiveness

このセクションは、特定の View やメディア形式ではなく、Dahlia の UI/UX 全体に適用する。

### Immediate acknowledgement

ユーザー操作では、重い処理の完了前に操作が受理されたことを示す。選択状態、遷移先の shell、placeholder、進捗、disabled state
などを先に提示し、処理中なのか入力が無視されたのかを区別できるようにする。

### Progressive presentation

利用可能な bounded result を先に表示し、必要な場合だけ詳細または高品質な結果へ更新する。初期表示に必要な範囲を超えて、
全データの読込、decode、layout、parse が終わるまで待たない。

### User intent before speculation

ユーザーが開始した処理は、prefetch、cache warming、off-screen rendering、一覧の先読みより優先する。
対話的処理と投機的処理を同じ直列待ち行列に置く場合は、priority inversion が起きないことを明示的に保証する。

### Bounded and replaceable projections

表示専用データは windowing、pagination、coalescing、byte cost など、データ特性に合う上限を持たせる。
画面や選択対象が変わった場合は不要な処理をキャンセルし、identity または generation を確認して古い完了結果を捨てる。
UI projection を破棄しても、durable source of truth は変更しない。

Databricks DAB の既存受付済み画像解析とWeb要約内の画像選別は `system.ai.gpt-6-luna` を使う。Desktop の画像解析も既定モデルを GPT 6 Luna とし、GPT 5.6 Luna は旧クライアントとの互換用に Gateway の公開モデル一覧へ残す。

全文検索は `search_documents` registry と contentless `search_documents_fts` を再構築可能な projection として扱う。meeting metadata、構造化 summary の本文、project、全 screenshot の検出文字と画像説明を索引し、summary の metadata・内部識別子と文字起こし・翻訳文は対象にしない。ミーティング自由文検索はアプリと MCP のどちらも title、description、summary、calendar、tags を対象とし、project path は Project 専用検索と明示的な Project 絞り込みだけに使う。画像解析の正本は `file_text_bodies.ocrText` と `file_text_bodies.caption` に保存し、meeting_attachments insert trigger は coalesce 可能な `screenshotAnalysis` job の upsert だけを行う。utility-priority の `BackgroundJobWorker` actor は内蔵 Pi にアカウント設定の画像解析モデル（既定 `gpt-6-luna`、Claude Subscription は `claude-haiku-5-5`。Codex 時代の ID は Pi のモデル ID の末尾一致で解決する）、推論強度は固定の `low` を使い1枚ずつ最大2並行で送り、正本保存、Lindera tokenization、FTS 更新を一つの複合 job として処理する。画像検索を無効にしたアカウントでは新たな OCR・caption の生成を実行せず、既存の本文を保持する。値の欠如だけでは解析中と表示しない。設定したフォールバックモデルがあれば生成・応答検証の失敗時にそのモデルを1回だけ試す。保存したモデルがどれも一覧にないかプロバイダーが未サインインを返した場合は、試したモデルとサインインに失敗したプロバイダーを除き、アカウント自身のプロバイダーの先頭の画像対応モデルを1回だけ使い、設定値は変えない。Pi の未設定、未認証、使えるモデルがない場合は並行処理を停止し、試行回数を消費せず job を queue に残す。画像解析と索引更新を含むバックグラウンド処理は録音中も継続し、録音開始・停止は worker の完了を待たない。screenshot は meeting 検索結果へ統合せず、同じ検索画面と MCP の独立した結果として返す。要約生成には従来どおり画像を渡し、抽出結果を代替入力にしない。画像検索の有効・無効にかかわらず、要約前に OCR・caption と共通の画像解析モデル（アカウント設定、既定 `gpt-6-luna`）と固定の推論強度 `medium` で候補の縮小画像を解析し、共有資料の重複しない最大24枚に絞る。読み込みと判定は合わせて90秒で打ち切り、失敗・時間切れでは全候補を渡す。明示再構築は実行中の job の完了後、未着手の画像解析より先に処理する。設定では索引エラーと前回の画像解析エラーを分け、画像解析には利用可能なエラー詳細を端末内に保持する。初期構築・再構築中は不完全な結果を返さず検索 unavailable とし、索引の遅延や failure は録音、確定文字起こし、正本 metadata と summary の commit を待たせない。

`DahliaAI.PiRuntimeManager` は子プロセスの登録・有界再試行・終了と、一時プロンプト・起動ごとのテレメトリ秘密の破棄を所有する。同ターゲットは stdio・RPC・設定世代・実行プロファイル・入力型・エラー型と bridge の型付きルーティングも所有する。bridge は認証・セッション・会話・学習・スレッド管理・Agent・カレンダー・設定のドメイン別にハンドラを登録し、未定義の通信名は拒否する。設定世代が起動中に変わった場合は、その子プロセスと一時入力・テレメトリ秘密を閉じて最大 3 回まで再試行する。

Desktop の AI チャットは GRDB の `chat_threads`／追記専用 `chat_items` を正本にし、Pi ファイルは実行再開状態だけを持つ。
手動送信でターンを開始するときは、Pi の起動を待たずに送信内容を表示して入力欄をクリアする。受付前の失敗・キャンセルでは、次の入力がなければ送信内容を入力欄へ戻す。
`ChatSessionEngine` は `chat_runs` の実行・待機・承認を画面から独立して所有し、表示側は有界の購読と保存履歴から再接続する。
`AgentLearningEngine` が学習ツール・Optimizer・レビューと Curator の実行枠・プロセス・完了通知を所有する。メモリとスキルの検証・台帳・保存は `DahliaAI` の `AgentMemoryService` と `AgentSkillService` が所有し、アプリのリソースに依存する検証ルールと同梱スキル一覧は注入する。会話の終了はツールの書込権限を同期的に失効させ、停止後に届く Optimizer の結果を保存しない。対話の実行世代と実行中状態は同期スナップショットで参照し、Curator の保存前認可は新しい対話開始を拒否する。`AgentOrchestrator` が Always-on の取り込み・読取位置・タイマー・通知の受付、Agent の作成・設定・ホーム・ツール実行を所有する。会話 actor は承認 UI とセッションの生存確認を提供する。録音開始・期限切れ・終了時は取り込みの起動待ちも取り消し、結果を確定できない読み取りではカーソルを保持する。セッション実行側は各プロセスのツール呼出し上限を検証する。
スレッド管理と自動結果通知の判断・境界・検証状態は[スレッド管理の仕様](docs/spec/desktop/chat-thread-orchestration.md)を参照。
履歴表示は直近40メッセージを初期取得し、過去分を操作時に追加取得する。タイトルと各メッセージを別々の全文検索文書にし、
追記では新しいメッセージだけを索引化して結果を Thread ごとにまとめる。推論文・ツール引数／結果・画像は索引化せず、
Thread は Project・タグの絞り込み結果に含めない。Thread は Workspace・Project に属さず、Workspace を切り替えても会話を維持する。辞書の再構築時はチャットも再構築する。チャットとその索引はバックアップの対象外。

Desktop 検索は旧 Advanced 相当の全文検索に統一し、Simple／Neural とモード切替を廃止した。Gemma 推論、モデル取得、vector worker は実行しない。追加 migration で vector 検索を無効化し、専用 trigger を撤去する。互換性のため旧 schema、既存 vector と job は保持する。起動時に現在のアプリプロファイルの `Models/EmbeddingGemma` だけをバックグラウンド削除し、失敗時は次回起動で再試行する。Web と Server MCP の検索は `POST /api/v1/search` の共通順位を使う。上位100件は全件完了としない。旧 GET FTS ページングは local content broker と既存クライアントの全件探索用に維持する。

ミーティングサイドバーは SQLite を正本とし、最新 50 件から keyset pagination で段階表示する。表示用 projection は
最大 500 件に制限し、それ以前は全履歴の FTS projection から検索可能にする。文字列検索は索引 revision 付き relevance
cursor、filter-only 検索は時系列 keyset cursor を使い、新しい検索語で古い処理をキャンセルする。選択詳細とチャット候補は一覧とは別の projection とし、チャット候補は
チャット UI が必要とするまで読み込まない。
複数語の全文検索は FTS vocabulary の文書頻度が最小の token から候補 meeting を作り、残りの token を候補文書内で
検証する。SQLite read は 30 秒でキャンセルし、広すぎる query には絞り込みを求める。主 DB は WAL の `DatabasePool` で、
検索、画面の読み取り、`ValueObservation` は読み取り接続で動き、確定文字起こしや索引の書き込みを待たない。起動時に別プロセスとの競合で WAL へ切り替えられない場合はアプリ起動を優先して 1 本の `DatabaseQueue` へ縮退し、次回起動で再試行する。

ここでいう上限は、必ずしもユーザーが閲覧する一つの完全な文書を切り詰めることではない。チャット本文のように raw content
自体を完全に残す必要がある場合は、同時に保持する解析世代、待機要求、cache cost、実際に materialize する layout を有界にし、
入力サイズ依存の parse を MainActor 外へ置く。完全な raw content の保持と、再生成可能な projection の負荷制御を混同しない。

### MainActor budget

MainActor では、表示状態の反映と短い計算だけを行う。同期 API であっても I/O や入力サイズ依存の処理は MainActor 外へ置く。
一方、単純な値変換まで非同期化して actor hop と task scheduling を増やさない。

次は適用例であり、個別の実装方式や定数を規範にはしない。

| Situation | Application of the policy |
| --- | --- |
| メディアの詳細表示 | 画面の shell と利用可能な preview を先に示し、表示サイズに必要な詳細を後から更新する |
| 長い文字起こし | 全件を常時 layout せず、SQLite を正本とした bounded window を表示する |
| streaming Markdown | 解析と layout を MainActor の外（WebContent プロセス）で行い、変わったブロックだけを描き直す |
| 検索、calendar refresh、候補取得 | 新しい要求で古い結果を無効化し、完了まで UI 操作を占有しない |

## Failure and Overload Policy

負荷が競合した場合は、次の順序で縮退する。

1. 未開始または不要になった prefetch と off-screen work を中止する。
2. rebuildable UI の更新頻度、表示範囲、品質を下げる。
3. interactive UI は操作受付と進行状態を維持し、完了を待つ必要があることを明示する。
4. durable work は破棄せず、所有された queue で順序を保つか、受付不能を明示的なエラーにする。
5. recording-critical lane は UI を待たず、容量超過を録音失敗として表面化する。
6. lossy observability は中止または欠測を許容し、他の class の成功条件にしない。

preview や cache は意味を保てる範囲で集約・破棄できる。音声フレーム、確定文字起こし、確定翻訳、録音 range は
UI の都合で破棄しない。正常停止では、capture を止めた後に in-flight routing、recognition、event pipeline、
persistence の順で完了を待つ。

観測では少なくとも次を分離する。

- 操作受付から最初の UI feedback まで
- MainActor stall
- background work の待ち時間と実行時間
- audio queue overflow と保存失敗
- finalized event の enqueue から SQLite commit まで
- 正常停止時の各 drain 時間

## Validation Scenarios

設計変更では、影響する workload class に応じて次のシナリオを選んで検証する。

- MainActor を同期的に占有しても、受理済み音声の segment 保存と確定イベントの persistence が進む。
- rebuildable background work が実行中でも、ユーザー操作への最初の UI feedback がその完了を待たない。
- 画面または対象を変更した後、古い非同期結果が現在の UI を上書きしない。
- 入力を queue の想定容量まで増やしたとき、preview は規則どおり集約され、durable data は欠落しない。
- 正常停止時に、各 owner が新規受付を止めてから in-flight work を drain し、最初の失敗を返す。

process-wide hang、crash、OOM の注入は現在の受け入れ条件には含めず、保証範囲の拡張をユーザーが承認したときに追加する。

## Conformance Status

2026-07-25 時点の実装を target state と照合した結果を示す。`Partial`、`Gap`、`Unverified` は修正、証明、または target state
自体の再評価が必要である。意図的な unbounded queue や OS-owned stage は根拠と保証範囲を表中に明記し、記載範囲を超えた前例にしない。

| Area | Status | Evidence and deviation |
| --- | --- | --- |
| Capture hot path | Conforms | `AudioSourcePipeline.capture` と `AudioFrameRouter.route` は小さな lock と同期処理で構成され、per-frame task を作らない |
| Immutable audio ingestion | Conforms | `SegmentedAudioSourceWriter.appendBuffer` は bounded queue を使い、overflow を明示的な recording error にする |
| UI／persistence separation | Conforms | `enqueue` は suspension より前に durable ingress を確定する。逐次 recognition producer は MainActor を直接待たず、ライブ字幕は bounded relay への短い actor enqueue 後に独立して配送する |
| Bounded UI projection | Conforms | preview と文字起こしは集約／window 化する。batch mode の一時的なライブ字幕は DB reload で復元できないため、100 event 上限で preview／translation を latest-wins にする専用 relay から `LiveCaptionStore` へ分離する。`LiveCaptionStore` は録音セッション中の履歴を保持する一方、overlay は最大 5 Hz で最新 1〜5 件だけを表示し、1 回の layout でパネルの高さを決める。reloadable な `TranscriptStore` projection だけを bounded UI lane に置く。文字起こしの行は WebContent プロセスで描画する（[送信と回復の契約](docs/spec/desktop/concurrency-and-projection.md#transcript-projection)）。AI チャットの会話も WebContent プロセスで描画し、stream 中は変わった行と、その中の変わったブロックだけを送り直す（[会話の契約](docs/spec/desktop/concurrency-and-projection.md#チャットの会話)） |
| Realtime recognition backlog | Conforms (documented unbounded) | batch 音声がない realtime mode は再生成不能な入力を落とさない lossless queue、batch mode は bounded latest-wins を使う。長時間の Speech stall による process-wide memory exhaustion は保証対象外 |
| Persistence overload | Validation in progress | ingress／retry backlog を件数と text bytes で制限し、容量不足時は durable producer が待機する。SQLite stall と復旧時の全件保存、停止中の受付 drain をテストで検証する。計測値は OSLog と test snapshot で取得する |
| Recording-start MainActor I/O | Conforms | `createNew`／`createAppending` が DB transaction を非同期実行し、MainActor は完了後の store／context 反映だけを行う |
| System-audio runtime isolation | Conforms (app-owned boundary) | manager actor が generation ごとの single-flight stop と callback drain を所有する。delegate adapter の lock は sample admission だけに限定し、停止前に受理済みの callback は routing まで完了させる。concrete `SCStream` の動作は OS integration validation として別に扱う |
| Normal stop drain and failure | Conforms | capture の新規受付を閉じて in-flight callback、recognition、batch writer を drain する。realtime stop が失敗した場合は controller が runtime 参照を保持し、呼び出し側が `abort()` で capture／recognition／batch resource を解放してから state を reset する。capture の最初の失敗は realtime では throw し、batch では有効な録音結果と併せて返して batch 専用の failure state で明示する |
| Async surface | Conforms | `preparedCaptureFormat` は同期化し、未使用の非同期 no-op `endActiveRanges` は削除した |
| Screenshot interactive scheduling | Conforms | overlay shell と既存 thumbnail を先に表示し、cacheable decode と非 cache の interactive decode を別 lane にする。decode は状態を持たないので並列に動き、一覧の decode が拡大表示の decode を待たせない。一覧と検索結果の thumbnail は content hash を鍵に符号化済みのバイト列を cache し（32 MB、約 1,500 枚）、内容が変わると鍵が変わる。検索結果で cache を再利用する場合も、現在の Workspace・画像の存在・接続先をメタデータで確認する。鍵を持たない呼び出しは decode 済み画像の cache と同一 miss の集約を使う。削除は両方の cache を無効化し、スクロールで外れたセルの要求は読み込み前に取り消す |
| UI-lane isolation proof | Conforms | 停止した UI sink の解放前に audio acceptance と finalized persistence が進み、解放後に UI が追いつくことを回帰テストで検証する |
| Process-wide isolation | Partial (rendering only) | 文字起こしと AI チャットの会話の描画は WebContent プロセスで動き、その停止はアプリの MainActor を止めない（[回復の契約](docs/spec/desktop/concurrency-and-projection.md#transcript-projection)）。録音の helper process は導入せず、process-wide hang の証拠が得られた場合に、保証範囲の変更として判断する |

## Remediation Plan

修正は次の順序で行う。すべてを一度に refactor せず、各項目を独立した変更として受け入れ条件まで検証する。

### R1: Durable ingress を observer より先に確定する

実施状況: Completed (2026-07-24)

`TranscriptionEventPipeline.enqueue` では、acceptance check と durable event の persistence ingress の間に `await` を置かない。
UI projection と optional observer はその後に処理する。逐次 producer が後続 event を生成できるよう、MainActor や外部 I/O を
observer callback 内で直接待たない。observer が独自に backlog を持つ場合は rebuildable lane として容量と集約規則を定め、
callback はその lane への短い enqueue だけを行う。

完了条件:

- block した observer を解放する前に finalized event が persistence sink へ到達する。
- observer の停止中も、後続の finalized event と translation event の順序が persistence lane で維持される。
- MainActor の同期停止中も逐次 recognition producer が後続 finalized event を durable ingress へ渡せる。
- `finish()` と同時に `enqueue` が再開しても、close 済み stream へ受理済み扱いで書き込まない。

### R2: 録音開始時の同期 DB transaction を MainActor から外す

実施状況: Completed (2026-07-24)

`DahliaRecordingWorkflow.MeetingPersistenceService` は UI projection を参照せず、MainActor 外の async factory で
meeting、recording session、継承 project を一つの transaction として準備する。呼び出し側は返された値を録音元の UI state へ反映する。
停止や保存再試行でも、画面の選択先ではなく録音元の projection を保存成功後に更新する。
DB transaction 自体は非同期化する正当な理由があるが、結果の値変換や store 更新まで別 actor に移さない。

完了条件:

- `@MainActor` initializer と同期 UI callback から `DatabaseQueue.read/write` が呼ばれない。
- DB を意図的に遅延させても操作受付後の MainActor が応答し、録音 runtime は transaction 成功前に部分開始しない。
- 新規 meeting、追記、開始失敗 rollback の既存 transaction 境界とデータを維持する。

### R3: MainActor stall に対する保証を同期的に検証する

実施状況: Completed (2026-07-24)

有限時間 MainActor を同期的に占有する test harness を追加し、その間に別 executor から audio ingestion と finalized event を進める。
async gate だけを使った既存テストは残し、異なる failure mode として扱う。

完了条件:

- MainActor 解放前に audio writer の accepted frame count と persistence probe の進行を観測できる。
- MainActor 復帰後に UI projection が再読込または集約済み状態へ追いつく。
- test は timeout を持ち、失敗時にも MainActor と worker を必ず解放する。

### R4: 正当な suspension がない async API を同期化する

実施状況: Completed (2026-07-24)

`preparedCaptureFormat` は同期関数へ戻す。未使用の `endActiveRanges` は、protocol requirement でなければ削除し、
必要なら実際の lifecycle operation を表す名前と契約に置き換える。機械的に周辺 API まで同期化せず、各 `await` の理由を確認する。

完了条件:

- 変更対象に `await`、isolation crossing、非同期 cleanup がないことを call site と test で確認する。
- recording start、reconfiguration、finish の順序が変わらない。

### R5: Persistence backlog の上限と failure mode

実施状況: bounded backpressure 実装・自動回帰検証済み（2026-12-08）。

合成 DB で SQLite write を停止し、4,096 event / 1,048,576 UTF-8 text bytes の ingress と解除後の全件保存を確認した。
pipeline ingress と writer retry に、それぞれ 4,096 event / 8 MiB の予算を適用する。書き込み中の batch を含めて計数し、
単一の巨大 event は単独で受け付ける。本文の切り詰めや silent drop は行わない。

容量不足時は認識結果・翻訳の送り手を await し、pipeline は worker に flush を要求する。writer は retry backlog を
single-flight で flush し、SQLite failure には指数 backoff で再試行する。audio router と録音音声 writer はこの待機を通らない。
停止は進行中の admission と認識を drain してから stream を閉じ、永続化完了を待つ。UI / observer の待機はこの容量制御に含めない。

queue の予算と所有権は [実行コンテキスト](docs/spec/desktop/concurrency-and-projection.md#確定イベントの-backlog) に定める。
process-wide OOM、Speech 自体の長時間停止、OS・ストレージ障害までを保証するものではない。

完了条件:

- SQLite stall 中に ingress／retry の使用量が予算内に留まり、音声受付が独立して進む。
- producer を再開した後、確定本文と翻訳が全件保存される。
- 停止時に受付待機と in-flight write が drain され、保存できなければ成功を返さない。

### R6: `@unchecked Sendable` の ownership を狭める

実施状況: Completed for the app-owned `SystemAudioCaptureManager` lifecycle (2026-07-24)。
署名済み debug build／launch smoke も同日に完了した。実 `SCStream` の start／stop を伴う手動 integration scenario は未実施であり、
app-owned lifecycle の完了状況とは分けて扱う。

Apple delegate callback を受ける adapter と、可変 capture state の owner を分離する。`@unchecked Sendable` が必要な場合は
最小の adapter に限定し、各 mutable property が actor、serial queue、lock のどれで保護されるかを型またはコード上で一意にする。
同じ generation の重複 stop は一つの framework operation を共有し、停止完了は serial audio callback queue の drain 後にだけ返す。
format／converter はその serial queue に閉じ込め、lock は sample admission の短い更新と参照だけに使う。

完了条件:

- `SystemAudioCaptureManager` の start、callback、stop が同じ state をどの executor から変更するか説明できる。
- strict concurrency を抑制する範囲が拡大せず、start／stop／unexpected stop の race test を維持する。

ScreenCaptureKit の concrete stream 自体を fake 化するためだけの abstraction は追加しない。抽出した lifecycle state、
sample admission、serial callback drain を決定的に検証する。実 `SCStream` の start／stop は自動 test の完了条件と混同せず、
framework wiring を変更した場合の署名済み debug app による手動 integration scenario として扱う。

### R7: Interactive UI と speculative work の競合を計測して解消する

実施状況: Completed for app-owned screenshot enlargement stages (2026-07-24)

スクリーンショット一覧の cacheable decode と拡大表示の interactive decode は別 worker lane を使う。
クリック時は collection item が保持する thumbnail を overlay へ渡して shell と同時に表示し、詳細 decode 完了後に置き換える。
拡大画像は共有 cache を読み書きせず、閉じると解放し、再度開いた場合は再 decode する。操作から overlay 表示、
worker queue wait、decode、適用までを content／identifier なしで OSLog に記録する。cacheable lane の同一 key miss は
single-flight に集約し、削除中の decode 完了は cache へ再挿入しない。

操作受付、SwiftUI overlay の挿入、worker queue wait、実処理、MainActor への画像適用を別々に計測する。
SwiftUI から compositor の最初の frame presentation を正確には観測できないため、app log の「overlay 表示」「画像適用」を
compositor paint と呼ばない。pixel presentation が必要な性能検証では Instruments など外部 trace を使う。
user-initiated request が共有直列 worker の
background backlog 後方で待つことが確認された場合、cache ownership は共有したまま admission lane を分離するか、
不要な speculative work をキャンセルする。すべての UI 処理へ新しい scheduler を導入しない。

完了条件:

- background workload 中でも、操作受付と画面 shell の表示が重い処理の完了を待たない。
- user-initiated work が開始済みの bounded unit を超えて speculative backlog の後ろへ滞留しない。
- cancellation、cache cost、stale-result rejection の既存保証を維持する。

R1〜R4 と R6 は完了した。R7 は報告されたスクリーンショット拡大経路について app-owned stage の計測点を追加し、
lane を分離した。R5 は bounded backpressure を実装し、自動回帰検証を完了した。

## Related Specs

テーマ別の契約の一覧は [Spec index](docs/spec/README.md) を参照する。録音と UI 応答性に直接関係する契約:

- [録音クリティカルパスを MainActor から分離する](docs/spec/desktop/concurrency-and-projection.md#録音と保存の分離)
- [録音データを分割された不変セグメントとして保全する](docs/spec/desktop/recording-storage.md#確定手順)
- [大量文字起こしを bounded projection と keyset pagination で表示する](docs/spec/desktop/concurrency-and-projection.md#transcript-projection)
- [実行コンテキストと負荷縮退順序を定める](docs/spec/desktop/concurrency-and-projection.md#実行コンテキスト)

## Recording audio archives

New Local Workspace batch sessions keep verified source-specific CAF segments for the configured retention period and do not create `recording_archives` jobs or joined M4A files. Local retranscription reads those CAF segments, detects each segment's language, and uses Apple Speech. Existing Local M4A archives remain compatible inputs and expire through the same purge state machine.

Desktop does not upload recordings to Dahlia Server or resume Server recording jobs. Retired Server columns and tables remain in the released schema without runtime reads or writes. Local content completeness is checked against the actual body rows, including backup creation and restoration; missing bodies cannot become empty successful results. Server-side retention and APIs are defined in [the archive spec](docs/spec/shared/recording-audio-archive.md).

### ライブ MCP 配信

ローカル stdio MCP は追加済み全 Workspace を既定とし、任意の起動引数で読み書きの範囲を制限する。Local / Server の `get_meeting_transcript` は保存済みの確定文だけを読み、`after` で差分取得、`wait` で最大25秒の待機を行う。待機中に DB ロックを保持せず、Server は認証と Workspace 共有権限を各読取で再確認する。Local MCP は MCP Events の `events/stream` で、1 つの会議の確定文を保存順に push する。helper は既存の `transcript_segments` を読み、送信済みの位置はメモリにだけ持つ。未確定文の MCP 公開や専用ライブ HTTP は持たない。AI Chat のライブ自動投入は廃止し、通常チャットと履歴は維持する。契約は [MCP の差分取得とワークスペース](docs/live-mcp.md) にまとめる。Local MCP の `update_meeting_canvas` は会議ごとの Canvas（`meeting_canvases`）を書いて会議ごとの通知を送り、アプリはその行から読み直す projection として WebContent プロセスで描く（[ミーティング Canvas](docs/spec/desktop/meeting-canvas.md)）。

## Organization-owned Server Workspaces

Server Workspaces are owned by Organizations ([Organization ownership spec](docs/spec/shared/organization-personal-workspaces.md)); there is no personal Server Workspace ownership or read-only sharing model. Organization membership and Workspace access are separate; admin manages the Workspace and permissions, admin/editor writes content, and viewer reads. Header/accounts share Better Auth browser sessions while retaining their identity-entry and machine-client boundaries. The sync ledger, search projection work, and encryption keys are Workspace-scoped.

## Collaborative meeting Documents

The [Documents spec](docs/spec/shared/documents.md) defines meeting Notes as Yjs checkpoint plus update logs. `packages/ui/src/documents` owns portable operations, batching, and recovery detection; Server reuses that core for canonical merges. Web owns incremental canonical/staging replicas in a Worker and retains pending changes in memory. Desktop shares persistent replicas per database on a dedicated JavaScriptCore thread, commits deltas and recovery copies atomically before local acknowledgement, and builds projections on explicit reads. Normal editor notifications carry deltas and state vectors. Recovery synchronization uses monotonic high-water cursors; history display retains a single bounded page. Web document synchronization runs independently of domain transactions; Desktop Documents never wait on recording stop. Server Node and Workers use the same authorized store and encryption layer.

Legacy Server Notes stay private until explicit Workspace publication. Desktop conversion of legacy Notes preserves literal text and dates; the Desktop does not sync Documents with the Server. Server summaries capture an internal encrypted `notesSnapshot` at acceptance. Presence is a DB-backed expiring session list; there are no block locks.

Documents have independent IDs, a Workspace owner, an optional meeting, kind, and title ([identity spec](docs/spec/shared/document-identity.md)). Only meeting Notes are unique per meeting; summary input resolves kind=notes. Desktop consolidates unshipped Documents, sync, and background jobs in v54; released v47 and earlier migrations remain unchanged. Development databases retain their rows through GRDB merging. The prerelease Server baseline includes the new schema. Generated assets and license notices are verified by `pnpm --filter @dahlia-ai/ui documents:check`; ordinary Swift builds use committed resources.
