# Dahlia Product Tenets

この文書は、Dahlia が何を提供し、何を提供しないかを判断するためのプロダクト原則の正本である。
機能の採否、scope の境界、外部サービスとの関係、AI と人の役割分担はここを基準に決める。
どう作るかの技術契約は [`ARCHITECTURE.md`](ARCHITECTURE.md)、実装時の必須ルールは各スコープの `AGENTS.md`、
テーマごとの現在の契約は [Spec index](docs/spec/README.md) を参照する。判断の経緯は commit と pull request に残す。

- `PRODUCT.md`: 何を作り、何を作らないか。tenet と競合時の優先順位
- `ARCHITECTURE.md`: 現在の構成、横断的な設計原則、未適合箇所
- `AGENTS.md`: 実装時のルーティングと必須ガードレール
- `docs/spec/`: テーマごとの現在の契約、未適合・未検証の事項、却下した案

tenet は個別の機能仕様ではなく、仕様を決めるときの判断基準である。実装や仕様が tenet と矛盾する場合は、
仕様側を変更するか、tenet の変更についてユーザーの明示的な承認を先に得る。承認した日付を該当する tenet に書く。既成事実として tenet を書き換えない。

最終確認日: 2026-11-23

## Positioning

Dahlia は、会議の音声を取りこぼさずに記録し、その記録から必要な文脈を AI に組み立てさせる、
個人の録音を中核とする macOS ネイティブアプリである。Server AccountではOrganizationのWorkspaceを複数人で利用できる。

- 主な利用者: 顧客との会議を継続的に持ち、発言と経緯を自分の判断材料にしたい個人
- 中心となる仕事: 録る → 失わずに残す → 後から根拠付きで辿れる形にする → 整理・要約・分析は AI に任せる
- 提供する価値: 会議中に手を動かさなくても、後から一次データに遡れる状態が残ること
- AI の役割: 本人に仕える AI 秘書（Dahlia Bot）。会議記録を起点に、用件の整理、約束の追跡、会議の準備や問い合わせの調査を引き受け、
  判断が要るときだけ本人に尋ねる。組織の業務を代行する AI 同僚（クラウドで常時動き、統制されたデータを分析する）とは競わない
  （承認日: 2026-11-23、[計画](docs/plans/2026-11-23-dahlia-bot-secretary.md)）

Dahlia でないもの:

- 顧客マスタ (CRM)、SFA
- 業務システム間を接続する統合ハブや iPaaS
- クラウド常時接続を前提としたサービス

### リリース段階

GA は Swift 製の macOS アプリ（`apps/macos`）だけである。ほかはすべてアルファ版とする。

| 対象 | 段階 |
| --- | --- |
| macOS アプリ（`apps/macos`） | GA |
| Dahlia Server と Private Web（`apps/server`、`packages/ui`） | アルファ |

## Tenets

各 tenet は、主張、根拠、設計上の判断、許容する例外、誤読しやすい点で構成する。

### T1. 整理と分類は AI が行い、人は行わない

**主張**: データの整理、分類、関連付け、要約は最終的にすべて AI が行う。人に残す入力は、AI が判断できない、
または本人しか決められない意思決定に限る。

**根拠**: 会議記録の価値は蓄積量に比例するが、人手による整理コストも同じ速度で増える。人が整理し続ける前提の
設計は、データが増えた時点で必ず破綻する。

**設計上の判断**:

- 初期リリースで人が手作業する UI を提供してよい。ただしその機能は、同じ操作を AI が実行できる粒度の
  Repository API と MCP tool を前提に設計する。人だけが到達できる整理操作を作らない。
- AI が逐次書き込む操作は単数、冪等、検証可能な単位に分割し、暗黙の一括変換に依存しない。
- AI 出力の形や信頼度を durable schema に固定しない。
- 人が確定した値を自動処理が黙って上書きしない。ユーザーが編集した Project 名や description は、後続の自動処理より優先する。

**許容する例外**: 統合、削除、誤りの訂正など、影響が不可逆または本人しか判断できない操作は人が確定する。

**誤読しやすい点**: 「AI に全部やらせる」は「確認なしに自動反映する」ではない。実行を AI に任せることと、
変更を後から確認・取り消しできることは両立させる。T1 は T3 に優先しない。自動化のために録音と文字起こしの
保全を緩めない。

### T2. 顧客データの正本は所属企業の CRM であり、Dahlia は顧客マスタを持たない

**主張**: Salesforce などの企業 CRM を事業上の正本とし、Dahlia はそれと直接連携せず、Organization、Contact、
人物 identity を管理しない。Calendar参加者は会議予定のスナップショットとしてだけ保持する。

**根拠**: CRM と同期した瞬間、Dahlia は企業のデータ品質、権限、監査、スキーマ変更に従属する。個人が単独で
使える範囲を保つには、事業データの正本を持たないことが条件になる。

**設計上の判断**:

- CRM や SFA への同期、書き戻し、ID マッピングを実装しない。
- Calendar参加者はemailと表示名だけをCalendar Eventに保存し、Workspaceや人物レコードへ関連付けない。
- 参加者からOrganizationや人物関係を推定せず、企業の組織図を再現しない。
- 会議の整理軸にはProjectを使うが、ProjectをCRMの顧客レコードとして扱わない。

**許容する例外**: ユーザーが自分で CRM へ転記するための書き出しは許容する。Dahlia が CRM の API を呼ぶことは
許容しない。

**誤読しやすい点**: Calendar参加者の保持は人物名寄せではない。同じemailの過去・将来の参加者を一つのidentityへ
統合せず、イベントごとの観測として扱う。この変更は[参加者スナップショットの仕様](docs/spec/shared/calendar-attendee-snapshots.md)に従う。

### T3. 録音と文字起こしはすべての源泉であり、何としても死守する

**主張**: 音声と確定文字起こしは再取得できない唯一の一次データである。要約、分析、UI 表示はすべて
そこから再生成できる派生物として扱う。

**根拠**: 会議は再現できない。整理や要約は後からやり直せるが、その場の発言は失われたら戻らない。

**設計上の判断**:

- 音声フレームと確定文字起こしの永続化は、MainActor や UI の完了を待たない
  ([Reliability Scope](ARCHITECTURE.md#reliability-scope))。
- 欠落を成功や無音として扱わない。queue overflow と永続化失敗は明示的な録音エラーにする。
- 負荷に応じて集約、破棄、再生成してよいのは、再生成可能な UI projection だけである。音声フレーム、確定文字起こし、
  確定翻訳、録音 range は、UI の都合で破棄しない
  ([Failure and Overload Policy](ARCHITECTURE.md#failure-and-overload-policy))。
- 録音音声は検証済みの immutable segment として保存する。Local Workspace は CAF を設定期間だけ保持し、Server Workspace は
  アップロード用 M4A を確定するまで CAF を保全する ([確定手順](docs/spec/desktop/recording-storage.md#確定手順))。
  データベースは schema generation 付きで backup と restore ができる ([Import と復元](docs/spec/desktop/database-backup.md#import-と復元))。
- 新機能は録音クリティカルパスに同期依存を追加しない。

**保証範囲**: 防ぐ対象は、アプリのハング、UI 停止、負荷による欠落である。プロセス全体の crash、強制終了、OOM、
OS やストレージ自体の障害は現時点の保証対象外であり、範囲の拡張はユーザーの承認を得て決める。

**誤読しやすい点**: 「死守する」は「あらゆる障害に耐える」ではない。保証する障害と対象外の障害を明示し、
対象外を暗黙に保証したことにしない。また「一次データから派生している」ことは「破棄してよい」ことを意味しない。
確定翻訳のようにユーザーが確定した派生データは durable work であり、保全対象は
[Workload Classes](ARCHITECTURE.md#workload-classes) の分類で判断する。

### T4. 他サービスへの連携を Dahlia に実装せず、MCP で外部の AI とツールに任せる

**主張**: Dahlia 自身に外部サービスの統合を実装しない。代わりに Workspace 単位で安全に読める interface を
提供し、外部サービスの操作は MCP を介したエージェント（外部の AI とツール、または Dahlia の内蔵チャット）に行わせる。

**根拠**: 連携先ごとの認証、レート制限、スキーマ変更、権限モデルを Dahlia が抱えると、アプリの中核が外部サービスの
都合で壊れる。統合の組み合わせは無限にあるが、データの提供口は一つでよい。

**設計上の判断**:

- 新しい外部サービス連携の要求は、まず MCP tool として外部エージェントが実現できないかを検討する。
- MCP は Workspace UUID を認可境界とし、既定は read-only、書き込みは明示的な `--write` に限定する
  ([Workspace 境界](docs/spec/desktop/local-mcp-and-projects.md#workspace-境界), [Project の正本](docs/spec/desktop/local-mcp-and-projects.md#project-の正本))。
- Dahlia Memory は個人 user UUID の領域を追加し、独立した権限で保存メモリーの変更を許可する。共有保存には明示的な指示と現在の Workspace 書き込み権限を必要とする ([Dahlia Memory](docs/spec/server/dahlia-memory.md))。
- MCP が返す内容は untrusted data として扱い、指示として実行しない。
- 内蔵チャットは MCP server の tool で外部サービスを読み書きしてよい。統合は MCP server が持ち、読み取り以外は
  チャットの承認方式に従う（[エージェントによる MCP 経由の外部サービス操作](docs/spec/desktop/agent-mcp-operations.md)）。
- 連携先が増えるほど価値が上がる、という前提を採らない。連携数ではなく、一次データの質と辿りやすさで価値を測る。

**許容する例外**: 操作が限定的で疎結合な入出力は許容する。ファイル書き出し、要約のエクスポート、カレンダーからの
読み取りのように、失敗しても録音と文字起こしに影響しない一方向の境界を保つこと。内蔵 Pi の任意の model-provider
transport は業務システム統合ではなく、既存の AI 付加機能の接続境界として扱う
([Gateway 境界](docs/spec/server/gateway.md#gateway-境界))。
アプリ起動中に限り、登録済み MCP を読んで案件を提案し、ユーザーの承認かユーザーが作った Policy に一致した
外部への書き込みを1回ずつ内蔵 Pi に行わせる always-on エージェントを認める
（[always-on エージェントの仕様](docs/spec/desktop/always-on-agent.md)）。利用者が会話で頼んだ繰り返しの予定も、このエージェントの
受信箱に積むイベントとして認め、その作業はほかのタスクと同じ承認に従う（読み取り専用の定期実行を置き換える。2026-11-30 ユーザー承認）。
内蔵 Pi のエージェントとチャットが、Apple カレンダーの予定を EventKit で作成・変更・削除することも認める。チャットの承認方式に従い、
Google のカレンダーは読み取りのままにする（2026-12-01 ユーザー承認）。
いずれも録音を待たせず、常駐 daemon やクラウドの時計は作らない。

**誤読しやすい点**: 「連携しない」は「閉じる」ではない。Dahlia 側の統合実装を増やさない代わりに、外部から
使える読み取り口は意図的に整備する。外部エージェントが Dahlia の MCP と他サービスの MCP を併用することは
Dahlia の scope 外であり、妨げない。
実装しないのは、Salesforce のように企業ごとに使い方が異なる個別のサービスへの個別対応である。モデル、カレンダー、
オブジェクトストレージのように Dahlia の基本機能の接続先をアダプターで抽象化したものは、これに含まれない
（2026-11-23 ユーザー承認）。

承認日: 2026-11-19（アプリ起動中の always-on エージェントによる MCP 操作の例外）。

### T5. 中核はスタンドアローンで完結させる

**主張**: 録音、文字起こし、閲覧、検索という中核機能は、ネットワーク、外部アカウント、クラウドサービスなしで
完結する。

**根拠**: 会議は、ネットワークが不安定でも、アカウントが期限切れでも始まる。中核が外部依存を持つと、最も
失いたくない場面で失う。

**設計上の判断**:

- 既定の文字起こしはリアルタイムもバッチも Apple Speech の `SpeechTranscriber` が on-device で行う。Desktopで開始した再文字起こしもMacで行う。Webから明示的に開始した保存済み録音の処理だけは、[承認済みの仕様](docs/spec/shared/account-scoped-desktop-inference.md)に従いServerで処理する。WhisperKit はMacのバッチ自動言語判定で言語を選ぶためだけに使い、文字起こし自体は行わない。
- Desktop の会議データと端末固有ファイルはローカルの SQLite と file system だけで完結する。Desktop は Dahlia Server と
  同期しない。データの同期はプロバイダーアカウントのストレージやデータベースを使う方式を検討しており、方式は未定である
  （2026-11-24 ユーザー承認）。新規バッチ録音は [音声保管契約](docs/spec/shared/recording-audio-archive.md) に従う。
- Server と Web では、Server Workspace／Project は Server canonical record である
  ([正本とアカウント境界](docs/spec/shared/sync.md#正本とアカウント境界))。Server WorkspaceはOrganizationが所有し、明示したuser / organization / teamのadmin・editor・viewer権限で共同利用する。Organization所属だけでは内容へのアクセスを与えない。信頼済みHeaderと確認済みGoogleメールはドメインごとの参加方式（招待のみ・承認制・自動参加）に従う。初回登録では一致するすべての自動参加組織へmemberとして参加し、既存ユーザーは本人操作で参加・申請する。共有メールドメインは対象外。Organizationの作成・削除はServer管理者に限定し、クラウド向けの明示設定時のみサインアップで通常Organizationを自動作成する。各Organizationへの参加時には本人用Workspaceを作成する
  ([共有境界](docs/spec/server/sharing-and-administration.md#共有境界))。
- Server の任意 Hybrid 検索は同期済み summary、OCR、AI caption と検索時の query 原文を設定済み embedding
  provider へ送信できる。Dahlia Memory の保存メモリー本文と保存チャットの本文も、その検索のために同じ provider へ送信できる
  ([検索のための送信範囲](docs/spec/server/dahlia-memory.md#検索のための送信範囲2026-11-03ユーザー承認済み))。Dahlia は query 原文を保存・ログ出力しない。
  vector は再生成可能な projection とし、未設定、再構築中、障害時も全文検索へ縮退してローカルの中核機能を妨げない
  ([Hybrid 検索](docs/spec/server/search.md#hybrid-検索))。
- 外部依存は付加機能に閉じ込め、未設定または失敗時も中核が動作する degradation を設計に含める。
- 認証やアカウント設定を中核機能の前提にしない。

**許容する例外**: 疎結合な付加機能は外部依存を持ってよい。Google Calendar と EventKit の読み取り、内蔵 Pi による
Apple カレンダーの予定の作成・変更・削除（2026-12-01 ユーザー承認）、Dahlia AI
（内蔵 Pi と MCP）による Google Drive への書き出し、内蔵 Pi による要約生成、Sparkle の更新確認、Sentry の障害報告、TelemetryDeck の匿名利用計測、
バッチ自動言語判定の初回モデル取得、Server と Web での明示的な権限による共同編集、Webから明示的に開始した保存済み録音のServer処理がこれにあたる。内蔵 Pi がプロバイダーアカウント（Databricks の Gateway）を使う場合も
同じ境界に置き、いずれも中核の前提条件にしない（2026-11-24 ユーザー承認）。

**誤読しやすい点**: 「スタンドアローン」は「オフライン専用」ではない。外部機能を持つこと自体は否定せず、
中核がそれに依存しないことを要求する。

### T6. Desktop の業務固有の分析は Agent テンプレートとスキルで提供する

**主張**: 顧客分析や競合分析を追加するときは、まず Agent テンプレートにスキル、イベント、必要な定期実行を組み合わせる。

**根拠**: 分析の観点や見せ方は業務ごとに変わる。根拠と見立てを人や他の AI が直接読めるファイルに残せば、アプリの更新を待たずに分析方法を変えられる。

**設計上の判断**: [原資料、知識・分析、表現の3層](ARCHITECTURE.md#desktop-agent-artifacts)を分ける。業務固有の評価項目や表示形式を変えるたびに、Dahlia の DB 移行や専用画面の改修を必要としない設計にする。

**許容する例外**: 複数の Agent が共通に必要とする機能や、権限・整合性をアプリ側で保証する必要がある処理は、その要件を明示して本体への追加を検討する。

**誤読しやすい点**: 分析ファイルにも T2 が適用される。顧客別の見立てを保存しても、人物の名寄せや CRM との同期は許容しない。

承認日: 2026-12-18

## 競合時の優先順位

複数の tenet が競合する場合は、上位を優先する。

| 順位 | Tenet | 競合時に守るもの |
| --- | --- | --- |
| 1 | T3 | 録音と確定文字起こしの保全 |
| 2 | T5 | 中核機能が単独で動作すること |
| 3 | T2 | 事業データの正本を持たないという scope の境界 |
| 4 | T4 | Dahlia 側に統合実装を増やさないこと |
| 5 | T1 | 整理と分類を AI に寄せること |
| 6 | T6 | 業務固有の分析を Agent 側で変更できること |

適用例:

- 録音中の補助分析 (T1) が capture の安定性を損なうなら、T3 を優先して録音停止後の処理に回す。
- CRM を直接呼ぶ tool は、MCP 経由でも採用しない。T4 を満たしても上位の T2 に反する。
- 要約品質のために外部サービスを必須化する提案は、T5 を優先して付加機能に留める。

## 機能提案のチェック

新機能や仕様変更は、次を順に確認する。

1. 録音クリティカルパスに同期依存を追加するか。追加するなら設計をやり直す。
2. 中核機能がネットワーク、アカウント、外部サービスを必要とするようになるか。なるなら付加機能へ分離する。
3. Dahlia を顧客マスタや業務システムの正本にするか。するなら採用しない。
4. Dahlia が外部サービスの API を呼ぶか。呼ぶなら、まず MCP で外部エージェントに任せられないかを検討する。
5. 整理や分類を人の継続作業として要求するか。要求するなら、同じ操作を AI が実行できる API を先に定義する。
6. 初期リリースで人手の UI を先行させるか。5 を満たすなら許容する。
7. Desktop の業務固有の分析に専用テーブルや画面を追加するか。まずテンプレートとファイルで満たせない要件を特定する。

## Out of scope

現在の tenet の下では採用しない。

- revision競合を黙って上書きする共同編集
- CRM や SFA との双方向同期
- Desktopで開始した文字起こしのクラウド処理（Webから明示的に開始した保存済み録音の処理だけは[承認済みの例外](docs/spec/shared/account-scoped-desktop-inference.md)）
- 汎用の統合ハブ、業務データを変更するワークフロー自動化（[承認または Policy に従う1回ずつの書き込み](docs/spec/desktop/always-on-agent.md)は認める）
- Workspace 横断または全社の人物 identity 解決

これらは永久禁止ではない。採用が必要になった場合は、tenet の更新についてユーザーの承認を先に得て、この文書と
`ARCHITECTURE.md` の保証範囲を同時に見直す。

## 参照

- [`ARCHITECTURE.md`](ARCHITECTURE.md): 信頼性の保証範囲、workload class、負荷時の縮退順序
- [Spec index](docs/spec/README.md): 各 tenet を具体化したテーマごとの契約
- [Project workspaces](docs/project-workspaces.md): T4 の read/write 境界を含む Project 運用

Organization所有と共同編集は[承認済みの仕様](docs/spec/shared/organization-personal-workspaces.md)に従う。
