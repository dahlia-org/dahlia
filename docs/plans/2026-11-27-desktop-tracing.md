# デスクトップアプリのトレーシング（OpenTelemetry）

対象: macOS アプリ（`apps/macos`）と、同梱する Pi package。Private Web、Electron alpha、Desktop v2 は対象外。
状態: 段階 0〜3 を実装・自動検証済み（2026-11-29）。現在の契約は[トレーシング](../spec/desktop/tracing.md)に移した。実アプリでの確認と、共有テーブルを後から使う利用者の権限の確認が残る。計画のうち実装で変えた点は「実装での変更」。
関連: [バックアップの刷新](2026-11-27-desktop-backup-redesign.md)（Databricks 接続の `catalog.schema` の設定はここで実装済みで、この計画はそれを使う）。

## 実装での変更

2026-11-29 の実装で、この計画から次を変えた。契約は仕様の側が正しい。

- 他の extension との受け渡しは `pi.events` ではなく `globalThis[Symbol.for("pi-otel-exporter")]` の同期の関数にした。`pi.events` が同期で handler を呼ぶかが文書になく、受け渡しの値をその場で返す必要があるため。
- アプリの metrics の名前は、`UsageTelemetryEvent` の名前から機械的に作る `dahlia.<component>.count`（例: `dahlia.aichat.count`）にした。`dahlia.pi.process.exit.count` は作らない（Pi 側の `pi.otel.lifecycle` の span で起動と終了が分かる）。
- マイクの診断と音声プロセスの監視のログはデバイス名や他のアプリの bundle ID を含むので、collector へ送らない（`AppLogger(isLocalOnly:)`）。
- Pi の package のソースは `packages/pi-otel-exporter` に置き、ルートの pnpm workspace には入れない（入れると他の package の lock の依存解決が変わるため）。
- 以前に利用者が自分で入れた同名の package の扱いは入れていない。`pi-otel-exporter` は npm に公開していないので、利用者が同じ名前を入れていることがない。

## 目的

Pi の実行とアプリの動作を、OpenTelemetry の traces、metrics、logs として、利用者が選んだプロバイダーアカウントへ送る。
どのモデルを何回呼び、どの tool が何秒かかり、エージェントがどのワーカーを起動し、どこで失敗したかを、利用者や所属組織が自分の環境で確認できるようにする。

今は、実行の経過はアプリ内のスレッド履歴とローカルのログファイルにしか残らない。

## 結論（推奨案）

1. 役割を2つに分ける。
   - **Pi 側**: 新しい Pi package `pi-otel-exporter` が、Pi の実行を traces、metrics、logs にする。Dahlia に同梱し、「プラグイン」の画面にカードで出す。Dahlia の外でも単独で使える。
   - **アプリ側**: アプリ自身の logs と metrics を作る。traces は作らない。あわせて、Pi 側から受け取ったものも含めて、送信先への送信をすべて担う。
2. `ProviderCapability` に `tracing` を足す。Dahlia account と Databricks 接続が持つ。送信先の違いは「signal ごとの URL とヘッダー、token の取り方」だけにする。
3. Pi は、アプリがこの Mac の中だけに開くポートへ、標準の OTLP/HTTP で送る。アプリがそれを送信先へ転送する（カスケード）。Pi の process は送信先の URL も token も持たない。
4. エージェントがワーカーを起動したときは、起動した tool の span を親にして、ワーカーの実行を同じ trace につなぐ。
5. 送信はベストエフォートにする。上限付きのメモリ上のバッファから送り、失敗したら捨てる。実行、録音、保存を待たせない。
6. Databricks は接続の `catalog.schema` に、利用者の間で共有する OTel テーブル（接頭辞 `dahlia_desktop`。spans、logs、metrics）を使う。なければ作り、あればそれを使う。書き込みは workspace の OTLP 受け口へ送る（判断 1）。
7. 既定では本文（プロンプト、応答、tool の引数と結果）を送らない。

## 判断が必要な点

レビューで決めてほしい点。推奨を先に書く。

| # | 論点 | 推奨 | 理由 |
| --- | --- | --- | --- |
| 1 | Databricks への書き込み経路 | **決定（2026-11-29、ユーザー）**: workspace の OTLP 受け口（`<workspace>/api/2.0/otel/v1/traces`、`/logs`、`/metrics`）へ、今の `all-apis` の token で送る | 同日にユーザーが一度「Zerobus へ送る」と決めたが、実 workspace での確認で、利用者のサインインからは Zerobus 用の token を取れなかった（all-apis の scope での取り直しを含めて試し、すべて失敗）。workspace の OTLP 受け口は今の token のままで3つの signal を受けた。logs と metrics は文書にない使い方なので、予告なく変わり得る。詳細は「Databricks」の「書き込み」 |
| 2 | テーブルを作る方法 | **決定（2026-11-29、ユーザー）**: MLflow の、experiment とテーブルを同時に作る API を使う（非公開） | テーブル定義を Databricks に持たせられる（Server 側の [create_otel_tables.py](../../deploy/databricks/notebooks/create_otel_tables.py) と同じ考え方）。非公開の API なので、予告なく変わり得る。呼び出しは1か所にまとめ、失敗したら作らずに理由を出す。DDL をアプリに持つ代替は用意しない |
| 3 | 本文を送るか | 既定は送らない。`pi-otel-exporter` に「本文を含める」の設定を用意するが、Dahlia の中では当面オフに固定する | Server の OTLP 受け口は「利用者の内容、credential、パスを送らない」と定めている（[Server README](../../apps/server/README.md)）。Databricks のテーブルは schema と catalog の所有者も読める。Dahlia で本文を選べるようにするのは別の計画にする |
| 4 | 「Dahlia account を既定で入れる」の意味 | capability を最初から持たせる。送信そのものは、利用者が送信先に選ぶまで始めない | サインインしただけで記録が Server へ流れ始めると、利用者が気付かない送信になる。「サインイン済みなら自動で送る」の意味だった場合は、ここを変える |
| 5 | 送信先の数 | 1つだけ選ぶ（なし＝送らない）。3つの signal は同じ送信先へ送る | バックアップの保存先と同じ形にする。signal ごとに送信先を分ける要求はまだない |
| 6 | テーブルの単位 | **決定（2026-11-29、ユーザー）**: 接頭辞は `dahlia_desktop` で、同じ `catalog.schema` を使う利用者の間で共有する（`dahlia_desktop_otel_spans`、`_otel_logs`、`_otel_metrics`）。すでにあれば、誰が作ったものでもそれを使う | 組織の中の記録が1組のテーブルに集まり、横断して見られる。Server のテーブル（`dahlia_otel_*`）とは接頭辞で区別できる。引き換えに、最初に作った人以外は、テーブルへの書き込みの権限を管理者などから付与してもらう必要がある（「テーブルの作成」）。一度「利用者ごと」としたが、同日に共有へ替えた |
| 7 | Pi 側の作り方 | `@leocavalcante/pi-otel`（0.1.7、MIT）を土台にし、`pi-auto-review` と同じく `UPSTREAM.md` に出所を書いて同梱する | 2026-11-29 にユーザーが「既存の pi package の実装を流用して良い」と指定。中身を読んで確かめた: traces、metrics、logs の3つを出す。本文を送らず、送る属性を許可リストで絞る。標準の `OTEL_*` の環境変数で動く。Pi 1.5.2 で試験されている。足りないのは、compaction の span、ワーカーの親の読み取り、GenAI の属性名、protobuf での送信の4点で、これを足す。`@desek/pi-opentelemetry`（0.1.1、Apache-2.0）は gRPC が既定で更新も古いので採らない |
| 8 | Pi 側の依存 | **承認（2026-11-29、ユーザー）**: 土台の package の依存をそのまま使い、build で1ファイルにまとめて同梱する | 依存は OpenTelemetry の JS SDK（`@opentelemetry/api` 1.10.0、`sdk-trace`・`sdk-metrics`・`sdk-logs`・`resources`・`core` 3.1.0、OTLP の exporter 3つ）と、Pi 公式の `@earendil-works/pi-telemetry`。土台は OTLP を JSON で送るが、Zerobus は protobuf しか受けないので、exporter を同じ系列の protobuf 版（`exporter-*-otlp-proto`）に替える。同梱する Pi package は今 `node_modules` を持たないので、1ファイルにまとめる build の手順が新しく要る。承認しない場合は、Pi 側は OTLP/JSON を自前で組み立て、アプリのポートが JSON を受けて protobuf に変換する（アプリ側のエンコーダーが3 signal 分に増える） |
| 9 | アプリ側の符号化 | 手書きの最小 protobuf エンコーダー（logs と metrics の、使う field だけ） | Databricks は protobuf だけを受ける。swift-protobuf や opentelemetry-swift を足すと依存が増える。アプリが作るのは log record と、合計値・現在値の metric だけで、field は少ない |
| 10 | アプリ側の logs の範囲 | ログファイル（`Dahlia.log`）に書く行と同じものを送る | 取り口が1か所（`ApplicationLogFile.append`）で済み、計測の箇所を増やさない。ただし [desktop-logs.md](../desktop-logs.md) は「既存の行にはデバイス名やエラー文が含まれることがある」としている。送り始める前に `AppLogger` の呼び出し（15ファイル）を見直し、エラー文を `domain` と `code` に直す |
| 11 | アプリ側の metrics の範囲 | 既存の `UsageTelemetryEvent`（録音、文字起こし、要約、書き出し、チャットの開始・完了・失敗）を数える。MCP tool の件数は Pi 側の metric に任せる | すでに型と許可リストで絞られた値で、取り口が1か所（`UsageTelemetryService`）で済む。capture と永続化の経路に新しい計測を足さない（T3） |
| 12 | 識別子 | スレッド、実行、セッションの不透明な ID（UUID）は送る。名前、タイトル、メールアドレス、パスは送らない | traces、logs、metrics をつなぎ、アプリの履歴と照らすのに要る。送信先は利用者が選んだ自分の環境で、匿名テレメトリとは扱いが違う。ID も送らない方針にする場合、signal の間は trace ID だけでつなぐ |
| 13 | capability の名前 | `tracing` のまま。画面の表示は「トレーシング」 | 最初にもらった方針と、[accounts.md](../spec/desktop/accounts.md) の記述に合わせる。logs と metrics も含むので `observability` に替える案もある。`telemetry` は匿名テレメトリと紛れるので避ける |
| 14 | 匿名テレメトリとの関係 | 別の仕組みとして仕様を分ける | [匿名テレメトリ](../telemetry.md)は Dahlia の開発元へ送る。こちらは利用者が選んだ自分の環境へ送る。送る項目は新しい仕様に列挙する。`UsageTelemetryEvent` を取り口として共有するが、TelemetryDeck と Sentry へ送る内容は変えない |
| 15 | Dahlia account のサインイン | この計画では足さない。Dahlia account を送信先に選べるのは、すでにサインイン済みの Mac だけとし、完了条件もそう限定する | サインインの表示は [accounts.md](../spec/desktop/accounts.md) の未確定事項で、接続の削除の導線もまだない。新規の利用者にも Dahlia account へ送らせたい場合は、サインインと削除の導線を戻す作業を段階 1 の前に入れる |
| 16 | Pi からアプリへの渡し方 | **決定（2026-11-29、ユーザー）**: アプリが管理するポートへ送り、アプリがカスケードする | package が標準の環境変数だけで動き、Dahlia 用のコードを持たずに切り出せる。送信先の token を Pi の process に渡さずに済む。送信、上限、切り替えがアプリの1か所にまとまる。認証情報を渡して Pi が直接送る案は、token の更新のために Dahlia 用の差し込み口が package に残るので採らない |
| 17 | 共有テーブルの中で、誰の記録かを分けるか | **決定（2026-11-29、ユーザー）**: Databricks へ送るときは、Databricks の利用者 ID（SCIM `Me` の `id`、数字）を resource の属性 `user.id` に付ける。メールアドレスは付けない | 組織として誰の記録かまで見られる。ID はその workspace の中でだけ意味を持つ。Dahlia account へ送るときは付けない（Server は送り手の利用者を認証で知っている）。`service.instance.id` には使わない（下の「resource」）。土台の package は resource の属性を絞っているので、許可リストに足す |

## 全体の流れ

```text
Pi の process                          アプリ                           送信先
┌───────────────────────┐ OTLP/HTTP  ┌────────────────────────┐ OTLP/HTTP  ┌──────────────┐
│ pi-otel-exporter      │ ─────────▶ │ 受け口（127.0.0.1）     │ ─────────▶ │ Dahlia Server│
│ traces/metrics/logs   │ 127.0.0.1  │   ↓                    │  protobuf  │ または       │
└───────────────────────┘            │ OTLPForwarder          │            │ Databricks   │
                                     │  上限付きバッファ        │            └──────────────┘
                                     │  token、再試行、世代     │
                                     │   ↑                    │
                                     │ アプリの logs/metrics   │
                                     └────────────────────────┘
```

- Pi 側は signal ごとに OTLP の `Export*ServiceRequest`（protobuf）を作り、アプリの受け口へ POST する。
- アプリは受け取った bytes を開かずに転送する。アプリ自身の logs と metrics も同じ送信係に入れる。Server の `/api/v1/traces` などと同じカスケードの形である。
- token、401 のやり直し、送信先の切り替え、上限の管理は、アプリの送信係（`OTLPForwarder`、actor）の1か所で行う。

## 送信先の抽象化

```swift
enum OTLPSignal: String, Sendable { case traces, logs, metrics }

/// Where a provider account receives OTLP.
struct OTLPDestination: Sendable {
    struct Endpoint: Sendable {
        let url: URL
        let headers: [String: String]
    }
    /// nil for a signal the account cannot receive.
    let endpoint: @Sendable (OTLPSignal) -> Endpoint?
    /// `forceRefresh` skips the cached token, for the retry after a 401.
    let accessToken: @Sendable (_ forceRefresh: Bool) async throws -> String
}
```

- `ProviderAccount` に `otlpDestination() async throws -> OTLPDestination?` を足す。`.dahlia` と `.databricks` が返す。新しい送信先は case と、この値を返す実装を1つ足せば入る。
- `accessToken` は強制更新を区別する。既存の `DatabricksOAuthService.accessToken(connectionID:forceRefresh:interactive:)` と `SyncAPIClient.accessToken(connectionId:forceRefresh:)` は、どちらも `forceRefresh` を受ける。引数なしで包むと、401 の後に呼び直しても、期限が残っている cache の token が返り、同じ token でやり直すことになる。
- `ProviderAccount.capabilities` の `.dahlia` と `.databricks` に `.tracing` を足す。`AgentProviderCapability` と `AgentProviderRegistrationView` の表示、L10n（日英）を合わせる。
- 受けられない signal（`endpoint` が nil）は送らずに捨て、設定画面に「この送信先は logs を受け付けない」のように出す。

| 送信先 | URL | ヘッダー | token |
| --- | --- | --- | --- |
| Dahlia account | `<origin>/api/v1/traces`、`/logs`、`/metrics` | なし | `SyncAPIClient.accessToken` |
| Databricks（推奨: workspace の OTLP 受け口） | `<workspace>/api/2.0/otel/v1/traces`、`/logs`、`/metrics` | `X-Databricks-UC-Table-Name: <signal のテーブル>` | `DatabricksOAuthService.accessToken`（`interactive: false`） |

## Pi 側: `pi-otel-exporter`

### 置き場所と読み込み

- `apps/macos/Sources/Dahlia/PiExtension/pi-otel-exporter/` に、独立した Pi package として置く（`pi-mcp-elicitation` と同じ形）。`package.json` の `pi.extensions` で extension を宣言し、Dahlia の外では `pi install` で入れて使える。
- 送信先は、標準の `OTEL_EXPORTER_OTLP_*` の環境変数（`http/protobuf`）だけで決める。未設定なら何もしない。Dahlia の中と外で同じコードが動き、package は Dahlia 用のコードを持たない。
- Dahlia の中では、送信先を選んでいるときだけ `-e` で読み込み、Pi の起動時に次の環境変数を渡す。

  | 環境変数 | 値 |
  | --- | --- |
  | `OTEL_EXPORTER_OTLP_ENDPOINT` | `http://127.0.0.1:<アプリの受け口のポート>` |
  | `OTEL_EXPORTER_OTLP_PROTOCOL` | `http/protobuf` |
  | `OTEL_EXPORTER_OTLP_HEADERS` | `authorization=Bearer <その process 用の合言葉>` |
  | `OTEL_SERVICE_NAME` | `dahlia-desktop-pi` |
  | `OTEL_RESOURCE_ATTRIBUTES` | Pi の起動の種別（`dahlia.pi.mode`、`dahlia.pi.profile`。`DAHLIA_PI_MODE` と `DAHLIA_PI_PROFILE` と同じ値）と、Databricks へ送るときは `user.id` |

- **Dahlia の中では、Pi は必ずアプリの受け口へ送る**。Pi の起動時の環境は、アプリ自身の環境と、利用者が設定した変数を引き継ぐ（`PiRuntimeService.launchEnvironment`）。土台の package は、signal ごとの `OTEL_EXPORTER_OTLP_TRACES_ENDPOINT` などを、共通の `OTEL_EXPORTER_OTLP_ENDPOINT` より優先する。引き継いだ変数が残っていると、Pi がアプリを通さずに別の宛先へ送り得る。
  - 送信先を選んでいるときは、引き継いだ環境から `OTEL_` で始まる変数と `TRACEPARENT`、`TRACESTATE` をすべて除き、その後で上の表の変数だけを入れる。利用者が設定した `OTEL_*` も、この間は効かない。
  - 送信先を選んでいないときは、今の動作を変えない（package を読み込まず、環境にも手を入れない）。
- `OTEL_EXPORTER_OTLP_HEADERS` は、tool の子 process から隠す環境変数の一覧（`DAHLIA_PI_SANDBOX_HIDDEN_ENV`）に足す。
- 対話チャット、要約、定期実行、バックグラウンドのレビュー、Curator のすべての Pi の process で読み込む。
- 「エージェント → 詳細設定 → プラグイン」に、同梱のカードとして出す（`pi-auto-review` のカードと同じ並び）。スイッチは送信先の有無を映し、設定ボタンは「トレーシング」の節を開く。カードからは外せない。以前に利用者が自分で入れた同名の package の扱いは、`pi-auto-review` と同じにする（一覧に出さず使わない。新規のインストールは同梱済みと案内して拒否する）。

### traces

Pi の extension のイベントで span を切る。アプリが RPC のイベントから推測していた前の案と違い、開始と終了のイベントがそろう。

| span | 始まり | 終わり | 属性 |
| --- | --- | --- | --- |
| 実行（root、またはワーカーなら子） | 最初の `agent_start` | `agent_settled` | 結果（種別は resource の属性で分かる） |
| モデル呼び出し | assistant の `message_start` | 同じメッセージの `message_end` | provider、モデル ID、入力・出力・cache の token 数、`stopReason` |
| tool 実行 | `tool_execution_start` | `tool_execution_end` | tool 名、`isError` |
| compaction | `session_before_compact` | `session_compact`、失敗なら `session_compact_failed` | きっかけ（`manual` / `threshold` / `overflow`）、結果 |

- 実行、モデル呼び出し、tool 実行の3つは、土台の package（`pi.coding.run`、`pi.coding.model`、`pi.coding.tool`）の切り方をそのまま使う。compaction の span はこの計画で足す。
- モデル呼び出しは assistant のメッセージの始まりから終わりまでで測る。Pi には provider への要求の前後のイベント（`before_provider_request`、`after_provider_response`）もあるが、transport によっては届かないので使わない。
- 1つの実行の中で `agent_start` は何度も来る（再試行、compaction の後のやり直し、queue に入ったメッセージ）。2回目以降は同じ実行の続きとして扱う。
- 実行の終わりは `agent_settled` だけにする。`agent_end` の後も、再試行、自動 compaction、queue に入ったメッセージで実行が続くためである。
- **compaction は実行を閉じない**。コンテキスト上限による自動 compaction（`threshold`、`overflow`）の後もモデルの実行は続く（[ChatSessionEngineTests](../../apps/macos/Tests/DahliaUITests/ChatSessionEngineTests.swift) にそのイベント列がある）。実行の途中で起きた compaction は実行の子の span にする。実行の外で起きた手動の `/compact`（`manual`）は単独の span にする。`session_compact_failed` なら結果を `error`（`aborted` が付いていれば `aborted`）にする。`ok` に固定しない。
- 結果は固定の分類だけにする: `ok`、`error`、`aborted`、`authentication`。エラーの本文は送らない。
- **span は終わるたびに送信の待機に入れる**。root が閉じるのを待たない。長いエージェントの実行でも、完了済みの span が root の終了までたまることがない。メモリに持ち続けるのは開いている span だけで、数は同時に動く tool の数で決まる。
- process が終了したときに開いていた span は届かない。その実行が失敗したことは、アプリ側の log と metric で分かるようにする（「アプリ側」の節）。
- 属性名は、土台の `pi.*` の名前に加えて、OpenTelemetry の GenAI semantic conventions（`gen_ai.operation.name`、`gen_ai.request.model`、`gen_ai.usage.input_tokens`、`gen_ai.usage.output_tokens`、`gen_ai.usage.cache_read.input_tokens`）を付ける。MLflow はこの名前から span の種類、モデル名、token 数を読む。足した名前は土台の許可リストにも足す。
- Pi 1.5.0 未満では読み込まない（土台の package の要件）。

### metrics

土台の package の metrics をそのまま使う。

| metric | 種類 | 内容 |
| --- | --- | --- |
| `pi.ai.tokens`、`pi.ai.cost` | counter | provider とモデルごとの、入力・出力・cache の token 数と、Pi が報告した費用 |
| `pi.coding.run.duration` など | histogram | 実行、モデル呼び出し、tool 実行の所要時間 |
| `pi.coding.tool.results` | counter | tool の結果（成否、実行されたか） |
| `pi.otel.export.errors` | counter | 送信に失敗した回数（signal 別） |
| `pi.coding.compaction`（この計画で足す） | counter | compaction の回数（きっかけ、結果） |

### logs

- 土台の package は、span が1つ終わるたびに、固定の文言の log record を1つ出す。その span の trace ID と span ID が付く。これをそのまま使い、compaction の分を足す。

### ワーカーの追跡

エージェントは `delegate_task`、`thread_launch`、`thread_send` などの tool で別のスレッドを動かす（`thread-tools.ts`）。動く先は別の Pi の process なので、trace の文脈を渡す。

1. 起動する側: `pi-otel-exporter` は、実行中の tool の span の文脈（W3C の `traceparent`）を、tool call ID から引けるように持つ。`thread-tools.ts` は bridge でアプリを呼ぶ前に、Pi の extension の間の共有のイベントバス（`pi.events`）で `pi-otel-exporter` に tool call ID を渡して `traceparent` をもらい、payload に足す。package が入っていなければ何も足さない。
2. アプリ: 受け取った `traceparent` を、その呼び出しの相手に結び付けて持つ。相手が新しく始まる実行なら「親」として、すでに動いている実行への追加指示（steer）なら「関連」として持つ。保存はしない。アプリの再起動をまたぐ実行は、新しい trace になる。
3. 起動される側: `pi-otel-exporter` は、実行の最初の `agent_start` で、標準の環境変数 `TRACEPARENT` から親の文脈を読む。親があれば、その実行の span を子にする。なければ新しい trace の root にする。
4. Dahlia の extension（`dahlia.ts`。すべての Pi の process に入っている）が、実行の前（`before_agent_start`）に bridge（`dahlia:otel_context`）でアプリに親を聞き、その process の `TRACEPARENT` を書き換える。親がなければ消す。Pi は `before_agent_start` を終えてから `agent_start` に進むので、順序は保たれる。

5. 動いている実行への追加指示: `thread_send` は、すでに動いているワーカーの実行へ steer することがある。その実行の span はもう作られていて、親は替えられない。この場合は親子にせず、**span link** でつなぐ。`dahlia.ts` は、実行中に user のメッセージが届くたびにアプリに聞き、「関連」の `traceparent` が返ってきたら `pi.events` で `pi-otel-exporter` に渡す。package は、動いている実行の span に、送った側の span への link を足す。

| 場合 | つなぎ方 |
| --- | --- |
| 新しい実行を始める（`delegate_task`、`thread_launch`、止まっているスレッドへの `thread_send`） | 親子。ワーカーの実行が、起動した tool の span の子になり、同じ trace に入る |
| 動いている実行へ追加で指示する（`thread_send` の steer） | span link。ワーカーの実行は元の trace のままで、送った側の span への link を持つ |
| queue に入り、今の実行が終わってから始まる指示 | 親子（新しい実行として始まるため） |

- 土台の package は、`traceparent` の読み書き（inject と extract）と span link をすでに持っている。足すのは、extension の入口でそれを使う部分だけである。
- package が `pi.events` で受ける合図は2つ（tool call ID から `traceparent` を返す、動いている実行に link を足す）で、どちらも Dahlia に依らない形にする。
- package 自体は標準の `TRACEPARENT` を読むだけで、Dahlia 用のコードは `dahlia.ts` と `thread-tools.ts` に置く。
- これで「エージェントの実行 → `delegate_task` の span → ワーカーの実行 → その中のモデル呼び出しと tool」が1つの trace に並ぶ。
- 定期実行や inbox のイベントなど、tool を経ずに始まる実行は、新しい trace の root になる。きっかけは種別の属性で分かる。

### 上限

- 土台の package の上限をそのまま使う。待機は span と log record がそれぞれ 512 件まで、1回の送信は5秒で打ち切る。超えた分と失敗した分は捨て、`pi.otel.export.errors` で数える。
- metrics を送る間隔は、土台の既定の15秒にする。

## アプリ側

### 受け口

Pi の process からの OTLP/HTTP を受ける、アプリ内の小さな HTTP の受け口。

- `127.0.0.1` だけで待ち受ける。ポートは起動ごとに空いているものを使う。送信先を選んでいる間だけ開く。
- 受けるのは `POST /v1/traces`、`/v1/logs`、`/v1/metrics` の `application/x-protobuf` だけ。ほかは 404 か 415 を返す。
- 合言葉は Pi の process ごとに発行する乱数で、アプリのメモリにだけ持つ。process が終わったら捨てる。合言葉のない要求と、知らない合言葉の要求は 401 で断る。これで、この Mac の他の process からの投稿を受けず、どの Pi の process の記録かも分かる。
- 合言葉は必須である。Pi 自体は sandbox の外で動くので受け口に届くが、Pi が bash で動かすコマンドも、sandbox の中からこの Mac のサービスに IP で届く（`pi.sb` が許可している）。合言葉がなければ、モデルが動かしたコマンドが受け口へ投稿できてしまう。
- 1回の要求は 4 MiB まで。超えたら 413 を返す。
- 受け取った bytes は、送信係のバッファに入れた時点で 200 を返す。送信先の応答を待たない。
- バッファがいっぱいのとき、または送信先を替える前に起動した process からの要求は、200 を返して捨て、捨てた件数を数える。エラーを返すと Pi 側の SDK がやり直しのために持ち続けるので、返さない。

### 送信係（`OTLPForwarder`）

- 入るもの: 受け口に届いた Pi の bytes と、アプリ自身の logs と metrics。
- **メモリの上限は1つ**: 待機中と送信中を合わせて 4 MiB。超えた分は新しいものから捨て、捨てた件数を数える（アプリの metric と、設定画面の状態に出す）。Server の受け口の上限（4 MiB）とそろえる。Pi 側の待機（上の「上限」）と合わせて、実行中、待機中、送信中のどこにも上限のない置き場を作らない。
- 5秒ごとに、signal ごとに送る。失敗した分は捨てる。再送の queue も、ディスクへの保存も持たない。
- 401 のときだけ、`accessToken(true)` で token を取り直して1回やり直す。ブラウザは開かない。
- Pi の実行、履歴の保存、録音、画面は、どれも送信を待たない。受け口と送信は MainActor の外で動く。
- 直近の送信結果（signal ごとの成功、失敗の理由、捨てた件数）を設定画面に出す。

### logs

- 取り口は `ApplicationLogFile.append` の1か所。ログファイルに書く行（`info`、`notice`、`error`）を、そのまま log record にする。body はメッセージ、属性は category、severity は level から決める。
- `Logger.debug` で直接出している計測（録音中のフレーム、token、segment 単位）は、ファイルと同じく対象外。
- Pi の process の起動と終了、`prompt` 要求の失敗、`dahlia_prompt_handled` での終了を、ここで1行ずつ記録する（すでにある行は使い、ない分を足す）。Pi 側の span が届かなかった実行も、ここで失敗が分かる。
- 送り始める前に、`AppLogger` の呼び出しを見直す（判断 10）。

### metrics

- 取り口は `UsageTelemetryService` の1か所。`UsageTelemetryEvent` を、許可済みのパラメータを属性にして数える。

| metric | 種類 | 元のイベント |
| --- | --- | --- |
| `dahlia.recording.count`、`dahlia.recording.duration` | counter、合計（分） | `Dahlia.Recording.*` |
| `dahlia.transcription.count` | counter | `Dahlia.Transcription.*` |
| `dahlia.summary.count` | counter | `Dahlia.Summary.*` |
| `dahlia.export.count` | counter | `Dahlia.Export.*` |
| `dahlia.chat.prompt.count` | counter | `Dahlia.AIChat.promptSubmitted` |
| `dahlia.pi.process.exit.count` | counter | Pi の process の終了（正常か異常か） |
| `dahlia.otel.dropped.count` | counter | 送信係が捨てた件数（signal 別） |

- MCP tool の件数は、アプリの metrics に入れない。`UsageTelemetryEvent` に MCP のイベントはなく、匿名テレメトリの MCP の件数は、別の process（MCP helper）が `MCPUsageTelemetryEvent` として直接送っているので、この取り口には届かない。Pi が呼んだ MCP tool は、Pi 側の `pi.coding.tool.results`（tool 名ごと）ですでに数えられる。アプリ側でも数えると二重になるので、足さない。Pi 以外の client（Claude Code など）から Local MCP を呼んだ分は、この計画では数えない。
- 表の「元のイベント」は、実装の最初に `UsageTelemetryEvent` の定義と照らし、定義にあるものだけを metric にする。
- 属性の `outcome` は `started` / `completed` / `failed`。そのほかは [telemetry.md](../telemetry.md) の許可済みパラメータと同じ値にする。
- 60秒ごとに、起動からの累計として送る。
- capture の callback、フレーム、token、segment の経路からは出さない（今の `UsageTelemetryEvent` の規則のまま）。

### resource

- アプリ: `service.name = dahlia-desktop`、アプリのバージョン、OS のバージョン。
- Pi: `service.name = dahlia-desktop-pi`、Pi のバージョン、package のバージョン。
- `service.instance.id` は process ごとの乱数にする。Pi は、土台の package が process ごとに作る値をそのまま使う。アプリは起動ごとに作る。同じ Mac で複数の Pi の process（エージェントとワーカーなど）が同時に動くので、これを共有すると、同じモデルの累計の counter や histogram が1つの時系列に混ざり、値がぶつかったり、リセットと誤認されたりする。
- Databricks へ送るときは、Databricks の利用者 ID を `user.id` として、アプリと Pi の両方に付ける（判断 17）。Pi へは `OTEL_RESOURCE_ATTRIBUTES` で渡す。利用者 ID は送信先の準備（テーブルの作成）のときに取り、メモリに持つ。まだ取れていないときに起動した Pi の process には付けない。
- 送らないもの: 端末名、利用者名、メールアドレス、パス、Workspace 名、会議名。

### 送信先を替えたとき

ある送信先のために作った記録を、別の送信先へ送らない。

- 送信係は「設定の世代」を1つ持つ。送信先の選択、Databricks 接続の `catalog.schema`（`DatabricksCatalogSchema.didChange` の通知）、選択中の接続のサインアウトや削除のどれかが変わると、世代を進める。
- 世代が進んだら、その場で次を行う。
  - 待機中のものをすべて捨てる。
  - 送信中の要求を取り消す。取り消しが間に合わず届いた分は、古い送信先に残る。
  - アプリの metrics の累計を 0 に戻す。
- 合言葉は、発行した時点の世代を持つ。受け口に届いた bytes は、その合言葉の世代が今の世代と同じときだけ受け取る。違えば捨てる。
- つまり、切り替えの時点で動いていた Pi の process の記録は、その process が終わるまで、どちらの送信先にも届かない。切り替えの後に始まった process の記録だけが、新しい送信先に届く（プラグインの変更が「次に開始する process から」効くのと同じ）。
- 「送信しない」に替えた場合も同じ扱いで、受け口を閉じ、以後は Pi に package を読み込まず、アプリも記録を作らない。

## Databricks

### 設定

接続ごとの `catalog.schema` は実装済みのもの（[accounts.md](../spec/desktop/accounts.md) の「既定の `catalog.schema`」）をそのまま使う。この計画で設定の入力や保存先は足さない。

- 読み出し: `DatabricksCatalogSchema.load(connectionID:)`。
- 画面: トレーシングの節からは、未設定のときだけ既存のモーダルを開く（`navigation.editDatabricksCatalogSchema(for:)`。「クラウドストレージ」と同じ扱い）。
- 名前の制約: `DatabricksCatalogSchema` は `.`、`/`、バッククォート、空白を含む名前を受け付けない。テーブル名と experiment の名前は、この検証を通った値だけから作る。
- 利用者の情報: experiment の名前にメールアドレスが要る。`DatabricksVolumeStorage` が private に持つ SCIM `Me` の取得（`me()`）を、volume とここの両方から呼べる場所へ移して共有する。写しは作らない。テーブル名には利用者 ID を使わない。
- HTTP: bearer token 付きの要求と 2xx の確認は `ProviderStorageHTTP` を使う。
- [accounts.md](../spec/desktop/accounts.md) の「Tracing での利用は未実装」の記述は、段階 3 で書き換える。

### テーブルの作成

- 送信先に Databricks 接続を選んだとき、または `catalog.schema` を保存したときに1回確認する。
- テーブルは、下の手順 2 で「なければ作り、あればそれを返す」。手順 2 は同じ `catalog.schema` と接頭辞に対して何度呼んでも同じテーブルを返すので、アプリ側で有無や所有者を先に調べない。
- 他の利用者が先に作ったテーブルも、そのまま使う。所有者は確かめない。
- なければ、MLflow の API で作る（判断 2）。MLflow 3.18.0 の client が呼んでいる手順は次の3つで、これをそのまま使う。1つの関数にまとめ、応答が想定と違うときは、作らず送らずに止め、理由を設定画面に出す。

  | 手順 | 要求 | 内容 |
  | --- | --- | --- |
  | 1 | `POST /api/2.0/mlflow/experiments/create` | experiment を作る（公開の API） |
  | 2 | `POST /api/5.0/mlflow/tracing/locations` | body は `uc_table_prefix`（`catalog_name`、`schema_name`、`table_prefix`）と `sql_warehouse_id`。テーブルを作る。すでにあればそれを返す。応答は spans、logs、annotations のテーブル名を含む |
  | 3 | `POST /api/5.0/mlflow/experiments/<ID>/trace-location:link` | body は `experiment_id` と、手順 2 が返した `uc_table_prefix`。experiment に結び付ける |

  - 2026-11-29 に実 workspace で、3つとも利用者の token で通ることを確かめた。手順 2 の応答は spans、logs、metrics、annotations の4つのテーブル名を返した。

  - ユーザーの言う「experiment とテーブルを同時に作る API」がこの3つと別のものなら、それに替える。調べた範囲では、1回の要求で両方を作る API は client のソースに見当たらなかった。
  - 同じ名前の experiment があるときに読む tag（`mlflow.experiment.databricksTraceDestinationPath`）が、結び付けの後に実際に付くことも確かめた。
  - テーブル名は、手順 2 の応答が返したものを使う（接頭辞から組み立てない）。
  - テーブルは共有するが、experiment は利用者ごとに作る（`/Users/<メールアドレス>/dahlia-desktop-traces-<catalog>.<schema>`）。experiment のパスは利用者のフォルダの下にあり、他の利用者は書けないためである。複数の experiment が同じ保存先を指すので、どの利用者の Traces タブにも、共有テーブルの全員分の記録が出る。
  - experiment は後から別の trace location に結び直せないので、名前に保存先を入れて、保存先ごとに別の experiment にする。
  - `catalog.schema` を替えると、新しい experiment と新しいテーブルができる。前の experiment とテーブルは消さずに残す。元の `catalog.schema` に戻すと、前のものをまた使う。
  - 手順 1 では、experiment に Dahlia の tag（`dahlia.desktop.traceDestination` = `<catalog>.<schema>.<接頭辞>`）を付けて作る。アプリが作った experiment であることと、どの保存先のために作ったかを、これで見分ける。
  - 同じ名前の experiment がすでにある場合は、2つの tag を読んで次のように扱う。MLflow の保存先の tag（`mlflow.experiment.databricksTraceDestinationPath`）は、手順 3 が終わると付く。

    | MLflow の保存先の tag | Dahlia の tag | 扱い |
    | --- | --- | --- |
    | 今の設定と一致 | どちらでも | 設定済み。そのまま使う |
    | ない | 今の設定と一致 | 前回、手順 2 か 3 で止まった experiment。作り直さず、手順 2 から続ける |
    | 今の設定と違う | どちらでも | 作らず送らずに止め、experiment の名前を設定画面に出す |
    | ない | ない、または今の設定と違う | 同上（アプリが作ったものではない） |

  - 手順 1 の後で、権限の不足や通信の失敗で止まっても、原因を直してもう一度設定すれば、同じ experiment で続きから終えられる。手順 2 は何度呼んでも同じテーブルを返す。
  - アプリは experiment を消したり名前を変えたりしない。
- SQL warehouse が1つ要る（手順 2 に ID を渡す。MLflow の client は、止まっていれば起動してから呼ぶ）。Server の notebook と同じ順（実行中、次に serverless）で、利用者が使えるものから1つ選ぶ。1つもなければ作らず、warehouse が要ることを設定画面に出す。アプリは warehouse を作らない。
- 必要な権限は、最初に作る人と、後から使う人で違う。足りないときは、どれが要るかを設定画面に出す。
  - 最初に作る人: `USE CATALOG`、`USE SCHEMA`、`CREATE TABLE`、warehouse の `CAN USE`。
  - 後から使う人: `USE CATALOG`、`USE SCHEMA`、3つのテーブルへの `SELECT` と `MODIFY`。テーブルの所有者か管理者が付与する。schema に対して付与しておけば、後から来る利用者ごとの付与は要らない。アプリは他の利用者への付与を行わない。
  - 後から使う人が、作成を伴わない手順 2 と手順 3 を、どの権限で呼べるかは確かめていない（「未確認」3）。
- 書き込みが権限で断られたとき（403）は、送信を止めずに、その signal の状態として「このテーブルに書く権限がない」とテーブル名を設定画面に出す。
- 送信先を外しても、接続を削除しても、テーブルと experiment は消さない。

### 書き込み

2026-11-29 に実 workspace（`fevm-dahlia`、AWS `ap-northeast-1`）で、上の手順で作ったテーブルに対して試した結果。

| 経路 | 結果 |
| --- | --- |
| Zerobus に、利用者の `all-apis` の token をそのまま送る | 401 `Invalid token audience` |
| 利用者の access token を、Zerobus 用の token に交換する（token exchange） | テーブルへの `SELECT` と `MODIFY` を明示的に付与するまでは「権限がない」。付与した後は `Missing authorization details in access token claims` で失敗 |
| refresh token で、`resource` と `authorization_details` を付けて取り直す | 同じエラーで失敗 |
| サインインの時点（認可の要求、コードの交換）で `authorization_details` を付ける | 認可の要求では無視され、コードの交換では同じエラーで失敗 |
| **workspace の OTLP 受け口（`/api/2.0/otel/v1/traces`、`/logs`、`/metrics`）に、利用者の `all-apis` の token をそのまま送る** | **3つとも 200。約20秒後に、3つのテーブルに行が入っていた** |

- 利用者のサインイン（client `databricks-cli`）からは、Zerobus が求める「テーブルに限った token」を作れない。token の発行元は、元の token がすでにその指定を持っていることを求め、利用者のサインインではその指定を持つ token を得られなかった。
- workspace の OTLP 受け口は、文書では traces だけが案内されているが、logs と metrics も受けた。`SELECT` と `MODIFY` の明示的な付与を外した状態でも書けた（所有者で、catalog からの `ALL PRIVILEGES` を持つ利用者の場合）。
- **推奨: workspace の OTLP 受け口へ送る**。URL は workspace の URL そのままで、token は今あるものを使い、テーブルごとの token も region の取得も要らない。ヘッダーは `X-Databricks-UC-Table-Name: <signal のテーブル>`。
- この受け口の logs と metrics は文書にない使い方なので、予告なく変わり得る。失敗は signal ごとに設定画面へ出す。上限は、文書では workspace 全体で毎秒200 trace で、デスクトップ1台の送信量では届かない。
- Zerobus を使い続ける場合は、service principal の client ID と secret を接続に持たせる設計になる（Server と同じ）。利用者ごとに service principal と権限の付与が要るので、推奨しない。

## Dahlia account

- Server の `POST /api/v1/traces`、`/logs`、`/metrics` へ送る。Server は保存せず、設定された OTLP の送信先へ転送する。
- Server は、送信先が設定された signal の受け口だけを持つ。受け口がない signal は設定画面に「この Server は logs を受け付けていない」のように出し、その signal は捨てる。
- 今、Dahlia account のサインインは設定画面に出していない（[accounts.md](../spec/desktop/accounts.md) の未確定事項）。この計画ではサインインを足さない（判断 15）。
  - サインイン済みの Mac では、送信先のピッカーに Dahlia account が出る。
  - サインインしていない Mac では、ピッカーに出さない。「プロバイダーを追加」にも Dahlia account の行は足さない。
  - 止める手段は、送信先を「送信しない」か別のアカウントに替えること。

## 画面

- 設定 → エージェント → 詳細設定 → 一般に「トレーシング」の節を足す。
  - 送信先のピッカー: 「送信しない」（既定）と、tracing を持つプロバイダーアカウント。
  - 送る内容の説明（何を送り、何を送らないか）。
  - 状態: signal ごとの直近の送信結果と捨てた件数、Databricks ならテーブル名。
- 設定 → エージェント → 詳細設定 → プラグインに `pi-otel-exporter` のカードを出す。設定ボタンは上の節を開く。
- `catalog.schema` が未設定の Databricks 接続は候補に「設定が必要」と出し、その場で `catalog.schema` のモーダルを開けるようにする。
- 「プロバイダーを追加」の機能フィルターに「トレーシング」を足す。

## 対象の面

| 面 | 扱い |
| --- | --- |
| クライアント | macOS アプリと、同梱する Pi package。`pi-otel-exporter` は Dahlia の外の Pi でも単独で使える |
| アカウント | アプリのアカウントの Dahlia account と Databricks 接続。Google、ChatGPT、Anthropic は tracing を持たない |
| 入口 | 設定 → エージェント → 詳細設定（一般の節、プラグインのカード）、設定 → プロバイダー（Databricks の `catalog.schema`）。メニューとショートカットには置かない |
| AI | Local MCP（`dahlia-mcp`）と Pi の tool には足さない。`thread-tools.ts` の tool は `traceparent` を渡すだけ、`dahlia.ts` は `TRACEPARENT` を書き換えるだけで、動作は変えない |
| 戻る経路 | 送信先を「送信しない」に戻すと、待機中のものを捨て、受け口を閉じて送信を止める。送信済みのデータ、テーブル、experiment は残る |
| 同梱の skill | `dahlia-guide` の references に、トレーシングの設定と送る内容を足す |

## 段階

1. **段階 0: 確認**（済み、2026-11-29）。結果は「調査の結果」。
   - 判断 1、8、17 は 2026-11-29 にユーザーが決めた。
2. **段階 1: アプリの送信係と、アプリの logs と metrics**。capability、`OTLPDestination`、`OTLPForwarder`、logs と metrics のエンコーダー、`AppLogger` の呼び出しの見直し、Dahlia account の送信先、設定の節、仕様（`docs/spec/desktop/tracing.md` を新設し、[accounts.md](../spec/desktop/accounts.md) の capability の記述と [telemetry.md](../telemetry.md) の適用範囲を合わせる）。
3. **段階 2: `pi-otel-exporter`**。最初に、まだ動かして確かめていない2点を小さな試作で確かめる: 土台の package を1ファイルにまとめたものを Pi が extension として読み込めるか（「未確認」6）、`pi.events` で `traceparent` をその場で受け取れるか（「未確認」5）。通らなければ、ここで作り方を決め直す。その後に、package、アプリの受け口、Pi の起動時の環境変数、プラグインのカード、ワーカーの追跡。[pi-runtime.md](../spec/desktop/pi-runtime.md) の同梱 package、環境変数、bridge の記述を合わせる。
4. **段階 3: Databricks**。最初に、共有テーブルを後から使う利用者（所有者ではなく、権限の少ない利用者）が、どの付与で設定と書き込みを通せるかを実 workspace で確かめる（「未確認」3）。設定画面に出す「必要な権限」の文言は、この結果で決める。その後に、利用者の情報の取得の共有、MLflow の API でのテーブルの作成、送信先。
5. **この計画に含めない**: Dahlia の中で本文を含める設定、録音と文字起こしの中の span、Dahlia account のサインインの導線、`pi-otel-exporter` の npm への公開。

## 検証

- 送信係: `URLProtocol` の stub で、signal ごとの URL とヘッダー、失敗で再送しないこと、受け口のない signal を捨てること。
- token: 401 の後のやり直しが `accessToken(true)` を呼び、**やり直しの要求が新しい token を持つ**こと。やり直しは1回だけであること。
- 上限: 4 MiB を超えて入れたとき、新しいものから捨て、捨てた件数が数えられること。送信が止まっている間も、メモリの使用が上限を超えないこと。
- 受け口: 合言葉がない要求と知らない合言葉の要求を 401 で断ること。4 MiB を超える要求を 413 で断ること。protobuf 以外を 415 で断ること。バッファがいっぱいのとき 200 を返して捨てること。`127.0.0.1` 以外からつながらないこと。
- 送信先の切り替え: A 向けのものが待機中に B を選ぶと、B への要求に A の時点のものが1つも入らないこと。切り替えの前に発行した合言葉の bytes を捨てること。切り替えの後に起動した process の bytes は B に届くこと。「送信しない」に替えると、以後は要求が出ないこと。`catalog.schema` の変更でも同じこと。
- エンコーダー: 固定の log record と metric から作った bytes が、Server の生成コード（`apps/server/src/otel/gen`）で復号した結果と一致すること。
- アプリの metrics: 各 `UsageTelemetryEvent` が、表のとおりの metric と属性になること。許可リストにない値が属性に入らないこと。
- `pi-otel-exporter`（`node --test`。Pi のイベント列を流して、出てきた OTLP を見る）:
  - 通常の完了、tool の失敗、中断、エラー終了で、表のとおりの span と親子関係ができること。本文が属性に入らないこと。
  - **自動 compaction をはさむイベント列で、root の span が閉じず、compaction が子の span になり、その後のモデル呼び出しが同じ root の下に入ること**。手動の compaction が失敗したとき、結果が `error` になること。
  - **root が閉じないまま span が多数（例: 5000）終わるイベント列で、終わった span が順に送信へ渡り、package が持つ span の数が上限を超えないこと**。
  - 親の文脈があるとき、実行の span が同じ trace ID の子になること。ないとき、新しい trace になること。
  - 動いている実行に link の合図が届いたとき、その実行の span の親と trace ID は変わらず、送った側への span link が1つ足されること。
  - 同時に動く2つの process の `service.instance.id` が違うこと。
  - 環境変数が未設定のとき、何も送らないこと。環境変数だけで、任意の OTLP/HTTP の受け口へ3つの signal を送ること（Dahlia 用のコードなしで動くことの確認）。
- ワーカーの追跡: `delegate_task` の bridge の payload に `traceparent` が入り、アプリがそれを起動した実行に結び付け、`dahlia:otel_context` で返すこと。`dahlia.ts` が実行の前に `TRACEPARENT` を書き換え、親がない実行では消すこと。動いている実行への `thread_send` では、アプリが「関連」として返し、親としては返さないこと。
- Databricks: テーブルの「ない→作る／ある→使う」、他の利用者が作ったテーブルを手順 2 が返したとき、それをそのまま使うこと。書き込みが 403 のとき、設定画面にテーブル名と必要な権限が出ること。MLflow の API の応答が想定と違うとき作らず送らないこと。手順 2 が失敗した後にもう一度設定すると、同じ experiment で手順 2 から続き、完了すること。Dahlia の tag のない同名の experiment では止まること。token を、その接続の workspace のホスト以外へ送らないこと。`catalog.schema` を替えると別の名前の experiment を作ること。同じ名前で trace location が違う experiment があるとき、作らず送らないこと。
- 既存の `PiChatServiceTests`、`PiRuntimeService` のテスト、`test-pi-extension.py` が通ること。送信先が未選択のとき、Pi の起動の引数と環境が今と変わらず、受け口が開かないこと。`OTEL_EXPORTER_OTLP_HEADERS` が tool の子 process に渡らないこと。
- Pi の起動時の環境: アプリの環境と利用者の設定に `OTEL_EXPORTER_OTLP_TRACES_ENDPOINT`、`OTEL_EXPORTER_OTLP_LOGS_HEADERS`、`OTEL_EXPORTER_OTLP_PROTOCOL`、`OTEL_SDK_DISABLED`、`TRACEPARENT` があっても、送信先を選んでいるときの Pi の環境には、アプリが入れた `OTEL_*` だけが残ること。
- 実機（`./scripts/run-dev.sh`）: 実際の Databricks workspace と Dahlia Server で、チャット1回、要約1回、エージェントがワーカーを1つ起動する実行1回を流す。3つの signal が届き、ワーカーの実行がエージェントの trace の下に見えること。

## 完了条件

- 設定画面だけで Databricks 接続を送信先に選べ、Pi の traces、metrics、logs と、アプリの logs と metrics がテーブルに届く。
- Dahlia account にすでにサインイン済みの Mac では、Dahlia account を送信先に選べ、同じものが届く。サインインしていない Mac で Dahlia account を使えるようにすることは、完了条件に含めない。
- エージェントが起動したワーカーの実行が、起動した側と同じ trace で追える。
- `pi-otel-exporter` が「プラグイン」の画面に出ており、Dahlia の外の Pi でも環境変数だけで動く。
- 送信の失敗や遅れで、チャット、要約、録音が止まらない。メモリの使用に上限がある。
- 送信先を替えた後、前の送信先のための記録が新しい送信先に届かない。
- 本文が送られていないことをテストで確認している。
- 仕様、L10n（日英）、同梱の skill が実装と一致している。

## 調査の結果（2026-11-29）

文書と、手元に取得したソースで確かめたものと、実 workspace（`fevm-dahlia`）で実行して確かめたもの。どちらで確かめたかは右の列に書く。

| 項目 | 結果 | 確かめた方法 |
| --- | --- | --- |
| Pi のイベント | 使うイベント（`agent_start`、`agent_settled`、`message_start`、`message_end`、`tool_execution_start`、`tool_execution_end`、`session_before_compact`、`session_compact`、`session_compact_failed`、`before_agent_start`、`session_shutdown`）は、すべて Pi 1.5.2 にある。`agent_end` は終わりの合図ではなく、`agent_settled` が最後である。失敗や中断で実行されなかった tool にも `tool_execution_end` が来る | この Mac の Pi 1.5.2 に同梱の `docs/extensions.md` |
| 土台の package | `@leocavalcante/pi-otel` 0.1.7 は MIT。3つの signal、本文なし、許可リスト、標準の環境変数、`traceparent` の読み書きを持つ。OTLP は JSON で送る。compaction と環境変数 `TRACEPARENT` は扱わない。`@desek/pi-opentelemetry` 0.1.1 は Apache-2.0 で gRPC が既定 | npm の tarball を取得してソースと README を読んだ（実行はしていない） |
| Pi 公式の `pi-telemetry` | Pi は、送り先に依らない telemetry の契約（`@earendil-works/pi-telemetry`）を持ち、Pi 1.5.2 に同梱している。土台の package はこれの OpenTelemetry 向けの実装である | 同上 |
| テーブルを作る API | MLflow 3.18.0 の client は、experiment の作成、`POST /api/5.0/mlflow/tracing/locations`、`POST /api/5.0/mlflow/experiments/<ID>/trace-location:link` の3つを順に呼ぶ。SQL warehouse の ID を渡す。既存の結び付きは experiment の tag で読める | `mlflow-skinny` 3.18.0 の wheel を取得してソースを読んだ |
| Zerobus の URL | region は `metastore_summary` で取れる。domain は cloud ごとに違う | Zerobus の手順書（Databricks の skill の資料） |
| MLflow での表示 | MLflow は `gen_ai.operation.name`、`gen_ai.request.model`、`gen_ai.usage.*` を読む変換を持つ。土台の package は `pi.*` の名前だけを出すので、GenAI の名前を足す | 同じ wheel の `tracing/otel/translation/genai_semconv.py` |
| experiment の名前 | experiment の名前は workspace のパスで、メールアドレスの `.` をすでに含む。保存先の tag は `.` で3つに分けて読まれるので、catalog、schema、接頭辞は `.` を含められない（`DatabricksCatalogSchema` の検証と合う） | 同じ wheel の `entities/experiment.py` |
| Pi から受け口への送信 | Pi 自体は sandbox の外で動くので届く。sandbox の中のコマンドも IP でこの Mac のサービスに届くので、合言葉が必須になる | `PiExtension/pi.sb` の記述 |
| テーブルの作成（実 workspace） | 3つの API は利用者の token で通った。experiment、spans・logs・metrics・annotations のテーブルができ、experiment に保存先の tag が付いた。SQL warehouse は止まっていたものを起動して使った | `fevm-dahlia` で実行 |
| 書き込み（実 workspace） | Zerobus は利用者のサインインでは書けなかった。workspace の OTLP 受け口は3つの signal を受けた（「Databricks」の「書き込み」） | `fevm-dahlia` で実行 |
| 利用者 ID | SCIM `Me` の `id` は数字だけで返った（`<user_id>@<account_id>` の形ではない） | `fevm-dahlia` で実行 |
| workspace ID | API の応答のヘッダー `x-databricks-org-id` と、token の `aud` は同じ値だった。CLI の設定ファイルにある `workspace_id` は別の値だったので、設定ファイルの値は使わない | `fevm-dahlia` で実行 |
| extension の間の受け渡し | Pi は extension の間の共有のイベントバス（`pi.events`）を持つ。handler は extension を読み込んだ順に動く | Pi 1.5.2 の `docs/extensions.md` |

## 未解決・未確認

1. **判断 1 の決め直し**。workspace の OTLP 受け口へ送る推奨でよいか。
2. workspace の OTLP 受け口が logs と metrics を受けることは、1つの workspace（AWS）で確かめただけである。Azure と GCP、Zerobus が使えない region では試していない。
3. 共有テーブルを後から使う利用者（所有者ではなく、catalog の `ALL PRIVILEGES` も持たない）が、手順 2 と手順 3 を呼べるか、どの付与で書けるか。試したのは、テーブルを自分で作った、catalog 全体の権限を持つ利用者だけである。共有にしたので、ここが実際の運用を決める。段階 3 の最初に、権限の少ない別の利用者で確かめる。
4. MLflow の変換（GenAI の属性名）が、Unity Catalog のテーブルに入った span にも効いて、Traces タブにモデル名や token 数が出るか。試験で入れた span は属性を持たないので、画面は見ていない。
5. `pi.events` の `emit` が同期で handler を呼ぶか（`traceparent` をその場で受け取れるか）。文書には書かれていない。非同期なら、受け渡しを別の形にする。
6. 土台の package を1ファイルにまとめる build が、Pi の extension として読み込めるか。同梱の package で依存を持つものは初めてになる。
7. Databricks の接続を削除して同じ workspace に再サインインすると、接続 UUID が変わり `catalog.schema` を選び直すことになる（バックアップと同じ）。テーブルは共有で名前が決まっているので、同じテーブルに戻る。

## 確認で workspace に残したもの

`fevm-dahlia` に、次のものを作って残してある。不要なら消してよい。

- experiment: `/Users/kazuki.matsuda@databricks.com/dahlia-desktop-traces-dahlia_catalog.app`（ID `2709464289950885`）
- テーブル: `dahlia_catalog.app.dahlia_desktop_3635764964872574_otel_spans`、`_otel_logs`、`_otel_metrics`、`_otel_annotations`。試験の行が spans に1件、logs に1件、metrics に2件入っている。接頭辞を利用者ごとにしていた時点の名前で、決定後の `dahlia_desktop` とは別のテーブルである。
- 権限: 自分自身に、spans と logs のテーブルの `SELECT` と `MODIFY` を付与した（metrics の分は外した）。
- SQL warehouse「Serverless Starter Warehouse」を起動した（自動で止まる設定のまま）。
