# トレーシング（OpenTelemetry）

対象: Desktop（macOS アプリ）と同梱の Pi package `pi-otel-exporter`。採択: 2026-11-29（[計画](../../plans/2026-11-27-desktop-tracing.md)）。開発元へ送る [匿名 telemetry](telemetry.md) とは別の仕組みで、利用者が選んだ自分の送信先へ送る。

## 構成

Pi の process は `pi-otel-exporter` で traces・metrics・logs を作り、アプリの OTel collector（`OTelCollector`）が 127.0.0.1 で受けて、選んだプロバイダーアカウントへ転送する。collector はアプリ自身の logs と metrics も同じ送信先へ送る。collector は MainActor の外の actor で、受信・送信・待機のどれも録音・保存・画面・Pi の実行を待たせない。

送信先は capability `tracing` を持つプロバイダーアカウント（Databricks 接続）から1つ選ぶ。既定は「送信しない」。設定はこの Mac の `tracingAccount` に保存し、「データ → トレーシング」で選ぶ。

| 送信先 | URL | ヘッダー | token |
| --- | --- | --- | --- |
| Databricks 接続 | `<workspace>/api/2.0/otel/v1/{traces,logs,metrics}` | `X-Databricks-UC-Table-Name: <signal のテーブル>` | 接続の `all-apis` の token |

Databricks へは workspace の OTLP 受け口に送る。Zerobus は利用者のサインインからテーブル単位の token を取れないので使わない（2026-11-29 に実 workspace で確認）。logs と metrics をこの受け口に送るのは文書にない使い方である。

## Pi 側（`pi-otel-exporter`）

- ソースは `packages/pi-otel-exporter`（独立した pnpm workspace）。`@leocavalcante/pi-otel` 0.1.7（MIT）からの派生で、出所と変更は `UPSTREAM.md`。build で OpenTelemetry の依存ごと1ファイルにまとめ、`apps/macos/Sources/Dahlia/PiExtension/pi-otel-exporter/`（`index.js`、`package.json`、`LICENSES.txt`）に書き出して commit する。`pnpm check` が書き出しの最新と package のテストを確かめる。
- 標準の `OTEL_*` の環境変数と `TRACEPARENT` だけを読み、Dahlia 用のコードを持たない。endpoint がなければ何もしない。
- span 名はハーネスによらない OpenTelemetry GenAI の名前にする。`invoke_agent`（最初の `agent_start` から `agent_settled`）、`chat <モデル>`（assistant のメッセージ）、`execute_tool <ツール>`、`compaction`。最初の `agent_start` で有効なツールがない実行（要約、スクリーンショットの解析と選択）は単発の推論として `invoke_agent` を作らず、`chat <モデル>` を root にする（親の `TRACEPARENT` が指定されていればその子にする）。compaction は実行を閉じず、実行中なら実行の子になる。span は終わるたびに送り、root の終了を待たない。操作・使用量・ツールは OpenTelemetry GenAI の属性で送り、モデルとプロバイダーは `gen_ai.request.model` と `gen_ai.provider.name` に記録する。`chat` は CLIENT、それ以外は INTERNAL（下の `classify` と `review` は CLIENT）。入力トークン合計は cache read/write を含め、metrics は従来の区分別で数える。終了理由は `gen_ai.response.finish_reasons`（文字列配列）、ツールの識別は `gen_ai.tool.name` と `gen_ai.tool.call.id` に統一する。単発推論は最初の assistant `message_start` から `agent_settled` まで開く `chat <モデル>` の root にマスク済み入力・最終回答・最終成否を記録し、各試行をその子にする。失敗した試行は子にエラーとして残し、使用量は試行だけに付けて二重計上しない。外部の親は root の親になる。root の種類は最初の `agent_start` で決め、再試行中に有効なツールが増減しても変えない。追加ツールの実行・結果や他スレッドからのリンクも同じ root につなぎ、次のターンで種類を選び直す。`agent_settled` で親の context を破棄する。
- `invoke_agent` には Pi のセッション ID（`session.id`。MLflow のセッションになる。Dahlia で同じスレッドを使い続けても、新しいセッションを開始すると ID は変わる）と、ハーネス（`agent.harness.name` は `pi`、`agent.harness.source` は Dahlia が入れた Pi なら `managed`、PATH の `pi` なら `path`。path そのものは送らない）を付ける。
- 内容は OpenTelemetry GenAI の `gen_ai.input.messages`・`gen_ai.output.messages`（root は実行中のユーザーのメッセージと最後の回答、各試行は前の呼び出しから増えたメッセージとその応答。単発推論の試行では先行するプロンプトも補い、未使用のユーザーメッセージとツール結果は Pi の到着順を保ち、ユーザーメッセージを重複させずに結合してから文字数を制限する）と、`gen_ai.tool.call.arguments`・`gen_ai.tool.call.result` で送る。どれを含めるかは Claude Code と同じ変数で決める。

  | 変数 | 含めるもの | オフのとき |
  | --- | --- | --- |
  | `OTEL_LOG_USER_PROMPTS` | ユーザーのメッセージの本文 | `<REDACTED>` |
  | `OTEL_LOG_ASSISTANT_RESPONSES` | 回答の本文。未設定なら `OTEL_LOG_USER_PROMPTS` に従う | `<REDACTED>` |
  | `OTEL_LOG_TOOL_DETAILS` | ツールの引数 | 送らない（ツール名と呼び出し ID は送る） |
  | `OTEL_LOG_TOOL_CONTENT` | ツールの結果 | 送らない |

  ツール起点の委任依頼や完了通知がユーザーメッセージに入る場合は、ユーザープロンプトに加え、対応するツールの引数・結果のスイッチがオンのときだけ本文を送る。画像は種類だけ、thinking とエラー文は送らない。本文と属性は 16,384 文字を目安に制限する。メッセージは有効な JSON を保ち、上限を超えたツールの引数は JSON の文字列として短いプレビューを送る。UTF-8 の本文を含む要求も collector の 1 MiB の転送上限に収めるため、一度に最大8個の span を送る。logs と metrics には内容を入れない。属性は許可リストで絞る。
- 起動と終了は span でなく log（`pi.otel.lifecycle`）にする。span にすると process ごとに空の trace が一覧に出るため。
- 同じ process の他の extension は `globalThis[Symbol.for("pi-otel-exporter")]` の `traceparent(toolCallId)` と `link(traceparent)` を使える。ツール呼び出しを実行前に確かめる extension は、Pi のイベントに出ないモデル呼び出しを `inference(toolCallId, …)` で、判定を `evaluation(toolCallId, …)` で、その呼び出しの span が開いている間に報告する。前者は開始・終了時刻を指定した `classify <モデル>`（分類器）か `review <モデル>`（審査するモデル）をその `execute_tool` の子にし、使用量を metrics にも数え、分類器の回答は `pi.classification.answers` に付ける。どちらも CLIENT で、OpenTelemetry GenAI にない独自の操作名である。後者は `execute_tool` に `gen_ai.evaluation.name`・`gen_ai.evaluation.score.label` と、`OTEL_LOG_ASSISTANT_RESPONSES` がオンのときだけ `gen_ai.evaluation.explanation` を付ける。

## Pi の起動

送信先があるとき、チャット（`mode` が `chat` の全 profile）と要約の Pi の process は `-e pi-otel-exporter/index.js` で読み込み、次を受け取る。引き継いだ環境と利用者の設定にある `OTEL_*`、`TRACEPARENT`、`TRACESTATE` は除く。

| 環境変数 | 値 |
| --- | --- |
| `OTEL_EXPORTER_OTLP_ENDPOINT` | `http://127.0.0.1:<collector のポート>` |
| `OTEL_EXPORTER_OTLP_PROTOCOL` | `http/protobuf` |
| `OTEL_EXPORTER_OTLP_HEADERS` | `authorization=Bearer <process ごとの合言葉>`。ツールが動かすコマンドからは隠す |
| `OTEL_SERVICE_NAME` | `dahlia-desktop-pi` |
| `OTEL_RESOURCE_ATTRIBUTES` | `dahlia.pi.mode`、`dahlia.pi.profile`、`agent.harness.source`、Databricks なら `user.id` |
| `OTEL_LOG_USER_PROMPTS`、`OTEL_LOG_ASSISTANT_RESPONSES`、`OTEL_LOG_TOOL_DETAILS`、`OTEL_LOG_TOOL_CONTENT` | 「データ → トレーシング」の4つのスイッチ（この Mac に保存、既定はオフ）を `1` か `0` で。要約とスクリーンショット解析・選択の `chat` span にも入力と応答のスイッチを適用し、ツールのスイッチは `0` |

合言葉は process を閉じると取り消す。送信先がないときは読み込まず、環境も変えない。スイッチをオフにすると、そのスイッチをオンにして起動した process の要求は以後 200 を返して捨て、受信済みでも未送信の分は転送しない。再びオンにしても古い process とその待機分には適用しない。開いているスレッドは、次のターンの開始時に新しい設定で process を開き直す。

## ワーカーの追跡

`thread_launch`、`delegate_task`、`thread_send` は、呼んだツールの span の `traceparent` を bridge の payload に足す。アプリは、それで queue に入れた実行には親として、実行中の実行への steer には link として、メモリにだけ持つ。対象の process の `dahlia.ts` は、実行の前（`before_agent_start`）に `otel_context`（`kind: start`）で親を聞いて `TRACEPARENT` を書き換え、実行中に届いた user のメッセージでは `kind: message` で link を聞いて exporter に渡す。アプリの再起動や送信先・認証の切替をまたぐ実行は新しい trace になる。親と link は、送信元と受信先の process が現在の collector の同じ世代に属するときだけ渡す。

## AI レビューの追跡

承認方法が「AIにより確認する」のとき、`mcp-review.ts` は `pi-auto-review` の `review()` が判定と一緒に返す記録（`trace.calls`）から、レビューしたツール呼び出しの `execute_tool` に次を足す。レビューへの入力（会話とツールの引数）は送らない。判定が返った時点で残っている分類器の要求はキャンセルし、終了理由を `aborted` とする。キャンセル時に得られていない使用量は記録しない。

| 記録 | 内容 |
| --- | --- |
| `classify <分類器のモデル>` | 分類器（triage）への要求ごと（1回のレビューで2つを同時に送る）。使用量と、分類器が返した回答から既知の質問・選択肢と 0〜1 の有限な数値確率だけを抽出した JSON を `pi.classification.answers` に付ける。未知の項目と自由文は捨て、内容のスイッチによらず送る。分類器は Dahlia が選ぶ Databricks の `system.ai.openjev-qwen35-4b` だけで、別の分類器や質問を足すときは許可するラベルも更新する |
| `review <reviewer のモデル>` | reviewer への要求ごと（再試行を含む）。使用量と終了理由を付ける |
| `gen_ai.evaluation.name` | `auto_review` |
| `gen_ai.evaluation.score.label` | `allow`、`deny`、レビューできず利用者に尋ねたときは `failed` |
| `gen_ai.evaluation.explanation` | 完了した判定の理由。「エージェントの回答」のスイッチがオンのときだけ。`failed` の失敗理由は送らない |

## OTel collector

- 受け口: `POST /v1/{traces,logs,metrics}`、`application/x-protobuf` だけ、`Content-Length` か chunked、本文は1要求 4 MiB まで、ヘッダーと chunk framing を含む受信バッファは 4 MiB + 64 KiB まで。合言葉がない・知らない要求は 401。送信先を替える前の合言葉、受けない signal、転送または待機の上限を超えた分は 200 を返して捨てる（エラーを返すと exporter が持ち続けるため）。
- 待機は Pi の分とアプリの分を合わせて 4 MiB まで。超えた分は捨てて件数を数える。5秒ごとに signal ごとに、1要求 1 MiB までまとめて送る（protobuf の連結は同じ要求の結合になる）。失敗は再送せず捨てる。401 のときだけ token を強制更新して1回やり直す。
- 送信先、その `catalog.schema`、接続の追加・削除が変わると、送信先を作り直す。前の送信先の待機と送信中の要求を捨て、前に起動した Pi の process の記録は以後どこにも送らない。
- 送信先の準備 Task は collector が所有する。設定画面を閉じても準備を続け、同じ設定で再表示してもやり直さない。送信先・認証・schema の変更と明示的な再試行は前の準備を取り消す。
- 状態（signal ごとの直近の送信、失敗、捨てた件数、Databricks のテーブル）を設定画面に出す。HTTP 成功でも OTLP の部分拒否があれば失敗を表示し、再送しない。応答本文は 64 KiB まで読み、送信先のエラー自由文は表示しない。

## アプリの logs と metrics

- logs: `AppLogger` の行（ファイルログと同じ）。`isLocalOnly` のカテゴリ（マイクの診断、音声プロセスの監視）は送らない。エラーは `domain` と `code` で書く（[ログの規則](../../desktop-logs.md)）。
- metrics: `UsageTelemetryEvent` を `dahlia.<component>.count`（属性は許可済みのパラメータと `outcome`）として、録音の完了は `dahlia.recording.duration`（分）として数える。`dahlia.otel.dropped`（signal 別）も送る。60秒ごとに、送信先を作ってからの累計を送る。MCP tool の件数は Pi 側の `pi.coding.tool.results` で数え、アプリでは数えない。
- resource: `service.name = dahlia-desktop`、アプリと OS のバージョン、起動ごとの `service.instance.id`、Databricks なら `user.id`。

## Databricks のテーブル

- テーブルは `<catalog>.<schema>.dahlia_v0_otel_{spans,logs,metrics}` で、同じ schema に送る利用者で共有する。すでにあればそのまま使う。
- ないときは MLflow の API で作る。experiment `/Shared/dahlia-traces-v0` を Dahlia の tag `dahlia.desktop.traceDestination` 付きで作り、`POST /api/5.0/mlflow/tracing/locations`（SQL warehouse の ID を渡す）でテーブルを作り、`POST /api/5.0/mlflow/experiments/<ID>/trace-location:link` で結び付ける。MLflow の tag `mlflow.experiment.databricksTraceDestinationPath` が今の保存先なら作成を省く。Dahlia の tag だけあれば、途中で止まった設定として続きから行う。どちらでもなければ止めて experiment の名前を出す。experiment は個人フォルダを避けて `/Shared` に置く。アクセス権は workspace の設定に従う。1つの場所にしか結び付けられないため、workspace ごとに送れる schema は1つになる。
- 同時作成で名前が競合した場合は experiment を再取得し、同じ送信先かを確認して再利用・再開する。テーブル作成・リンク中の失敗も、再取得した有効な experiment が同じ送信先にリンク済みなら成功として扱う。削除済み experiment は再利用・再開せず、管理者に復元を依頼する状態を表示する。送信先の競合は管理者に名前と送信先の確認を依頼し、バックアップの保存先も変わるアカウント既定の schema の変更を復旧手順として勧めない。
- SQL warehouse は実行中のもの、次に serverless を選び、止まっていれば起動して待つ。アプリは warehouse を作らない。
- 書き込みが 403 なら、テーブルの `SELECT` と `MODIFY` の付与が要ることを出す。テーブルと experiment は、送信先を外しても接続を削除しても消さない。

## 未適合・未検証

- AI レビューの span と判定は、実アプリからの送信と MLflow での表示を確認していない。

- 実アプリのチャット・要約・ワーカーの実行は Databricks への送信を確認した（2026-11-30）。要約の内容スイッチ変更後の実アプリでの送信は未確認。
- 共有テーブルを後から使う利用者（所有者でも catalog の `ALL PRIVILEGES` の持ち主でもない利用者）が、どの付与で設定と書き込みを通せるか。
- workspace の OTLP 受け口の logs と metrics は、AWS の1つの workspace でしか試していない。
- Databricks では、実アプリのワーカーの `invoke_agent` が親の `execute_tool delegate_task` の下に入り、MLflow で1つの trace として表示された（2026-11-30）。

## 却下した案

- 内容を送らない（メタデータだけ）: 入力に対する出力とツールの入出力を追えない。Claude Code と同じく、利用者が選んだものだけ送る。
- span 名を `pi.coding.*` にする: ハーネスを増やすと名前が変わる。
- AI レビューの判定を OpenTelemetry GenAI の `gen_ai.evaluation.result` イベントで送る: logs として届き、トレースの画面でツール呼び出しと並ばない。同じ属性名を `execute_tool` の span に付ける。
- AI レビュー全体を包む span: OpenTelemetry GenAI に該当する操作名がない。

- Pi に送信先の token を渡して直接送る: token の更新のために Dahlia 用の差し込み口が package に残り、送信先の切り替えも止められない。
- Zerobus: 利用者のサインインからテーブル単位の token を取れない（`all-apis` の scope での取り直しを含めて試した）。service principal を接続ごとに持たせる案は、利用者ごとの払い出しと付与が要る。
- 利用者ごとのテーブル: 組織で横断して見られず、テーブルが利用者の数だけ増える。
