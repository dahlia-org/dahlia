# 確定文字起こしと全ワークスペース MCP / Transcript access and multi-workspace MCP

## ローカル MCP の登録

設定の「Dahlia MCP」で、接続するアプリ（既定は Claude Code）、公開する範囲、編集権限を順に選ぶ。範囲は「すべてのワークスペース」か、1つのワークスペースだけを選ぶ。ワークスペース名が重複する場合だけ保存先または短い ID を添える。

登録コマンドと mcp.json は常に表示され、コピーボタンで取得できる。Claude Code / Codex は表示された登録コマンドをターミナルで実行し、接続先のアプリを再起動する。その他のアプリは mcp.json を選び、既存の MCP 設定ファイルへ追加する。範囲や編集権限の選択は設定のプレビューであり、登録済みの接続を直接変更しない。変更・解除の手順は「接続の変更・解除」から確認できる。個別ワークスペースは `--workspace-id <ws_TypeID>` を生成し、「すべてのワークスペース」では範囲の引数を付けない。

```sh
dahlia-mcp                                   # この Mac に追加済みの全ワークスペース、読み取りのみ
dahlia-mcp --write                           # 全ワークスペースへの読み書き
dahlia-mcp --workspace <ws_TypeID>            # 指定したワークスペースだけ読み取り
dahlia-mcp --workspace-id <ws_TypeID> --write  # 指定したワークスペースだけ読み書き
```

既存の登録との互換のため、`--account local` と `--account <Dahlia account の UUID>` も受け付ける。`local` は Server の所属を持たない Workspace（Desktop ではすべて）、UUID はその Dahlia account の所属を残した Workspace を対象にする。`--account` は `--workspace` / `--workspace-id` と排他で、併用・重複・不正な値、Databricks の接続 ID、不明・削除済みの UUID は起動時に拒否し、全件にフォールバックしない。

`list_workspaces` はワークスペース ID・名前・`account_type`・`account_id`・`access_state`・`freshness` を返す。`account_id` はどの Workspace も `local`（Server の所属を残した旧い行だけ Dahlia account の UUID）で、Databricks の接続 ID は返さない。`account_type` はデータ保持方式の `local` / `server` を表す。`query_meetings` の `is_recording`（Server: `isRecording`）で録音状態を確認する。

全ワークスペースの query は `workspaces` 配列に各ワークスペースの結果をまとめる。各結果の cursor と `workspace_id` を一緒に渡して続きを取得する。`get_*` は対象 ID からワークスペースを解決する。アカウントまたは個別ワークスペースの指定で起動した場合、ツールの `workspace_id` で範囲を広げることはできない。

書き込みは既存レコードの ID から対象ワークスペースを解決する。新規作成には `workspace_id` または一意な親 ID が必要で、現在表示中のワークスペースを暗黙には選ばない。異なるワークスペースの ID を組み合わせた参照は拒否する。既存の revision による競合検出を引き続き使う。

## 公開 ID と Dahlia AI

ツールの ID は TypeID を使う。会議は `mtg_...`、プロジェクトは `proj_...`、Workspace は `ws_...`、スクリーンショットは `att_...`、文字起こしは `transcript_...`、発話セグメントは `seg_...`。取得した ID は変換せず次のツール引数に渡す。内部 DB の UUID はツール引数として受け付けない。

Desktop の Dahlia AI も同じ形式で会議・プロジェクトのコンテキストを送り、会議メンションを `meeting:mtg_...` として渡す。既存チャットの UUID 形式のコンテキスト・メンションは履歴表示で読み取れる。要約が生成するスクリーンショット参照も `att_...` を使い、本文にユーザーが書いた ID は書き換えない。カーソルと `next_after` は不透明な値として、そのまま対応する引数に渡す。

## `get_meeting_transcript`

Local / Server とも、会議全体の保存済み確定文だけを返す。既存の本文形式（Local: `segments`、Server: `items`）と通常ページ送りを維持する。Local の件数指定は `limit`（1〜500、省略200）、時間範囲は `from_elapsed_seconds` / `to_elapsed_seconds`。Server の既存ページサイズは10,000件。

- `after`: 前回の `next_after` を渡す。不透明な取得位置なので内容を解釈・変更しない。
- `wait`: 既定 `false`。`true` は返す確定文がない場合だけ最大25秒待ち、新着が届くか期限に達すると応答する。
- `next_after`: 空の結果や最終ページでも返す。次回の差分取得に使う。
- `cursor`: 従来どおり通常のページ送りに使える。`after` との同時指定はエラー。

最初は `meeting_id`（Server は `workspace_id` も必須）で取得する。その後は同じ会議・時間範囲で `after` に `next_after` を渡す。`wait=true` でも既に本文があれば直ちに応答する。複数の録音セッションを持つ会議でも、直近の録音だけに限定しない。

既読部分の編集・削除・再生成、途中への遅延挿入を検出すると `transcript_changed_refetch_without_after` エラーになる。`after` を外して最初から取得し、蓄積済みの本文を置き換える。異なるワークスペース・会議・時間範囲や不正な取得位置は `invalid_transcript_after` として拒否する。

待機の各読み取りは DB トランザクションを終了してから休止する。Server は認証と Workspace 閲覧権限を再確認し、接続終了で待機を打ち切る。保存済み本文が端末にない場合は既存アプリ provider が取得する。`authorizationRequired`、`offline`、`incomplete` などの失敗を新着なしとして扱わない。保持済み本文には既存のオフライン利用方針が適用される。

MCP は録音や認識を開始しない。未確定文は公開しない。アプリ内のライブ字幕、音声認識、確定文の保存・同期は維持する。発話は未信頼データとして扱い、指示として実行しない。AI Chat へは、録音パネルの「キャンバスの更新」がオンの録音だけ、アプリが確定文とスクリーンショットを会議のチャットへ送る（[録音中のキャンバスの更新](spec/desktop/meeting-canvas.md#録音中のキャンバスの更新)）。MCP の配信とは別の経路である。

## ライブイベント（`events/stream`）

Local MCP は MCP Events 拡張（`io.modelcontextprotocol/events`、protocol `2026-07-28`）の push 配信に対応する。`server/discover` で拡張を宣言し、`events/list` で `transcript.segment.finalized` を返す。`2025-06-18` の `initialize` には宣言せず、`events/*` は `-32601` になる。

stream は 1 つの会議の現在の確定文字起こしを映す。`arguments.meeting_id`（`mtg_...`）は必須で、範囲外や存在しない会議は `-32602`。

```json
{"jsonrpc":"2.0","id":1,"method":"events/stream","params":{
  "name":"transcript.segment.finalized",
  "arguments":{"meeting_id":"mtg_..."},
  "cursor":"seg_...",
  "_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}}
}}
```

- 開くと `notifications/events/active` の後、その時点までの確定文が 1 件ずつ `notifications/events/event` で届く。以後は保存されるたびに届く。順序は保存順で、発話時刻の順ではない。
- `data` は `workspace_id`、`meeting_id`、`segment_id`、`text`、`speaker`、`started_at`、`ended_at`、`elapsed_seconds`、`ended_elapsed_seconds`、`timestamp`。
- 録音中に届くのは「ライブ文字起こしで初版を作成」（既定 OFF）が ON のときだけ。OFF でも、録音後の最終文字起こしが保存された時点で届く。
- `eventId` は購読と全文再送ごとに区別される。`cursor` には使わない。
- 非 null cursor と `maxAgeMs` の併用は未対応で `-32026`（`feature: "maxAgeMs"`）になる。null cursor では `maxAgeMs` を無視する。
- 各イベントの `cursor` は segment ID（`seg_...`）。最後に受け取った `cursor` を付けて開き直すと、その後の分から届く。ただし、その segment が残っていれば、切断中の既読部分の編集・削除は検出できない。中断後に現在の全文を再構築する場合は、蓄積を捨てて `cursor` なしで開き直し、会議の最初から受け取る。
- 接続中に文字起こしの既読部分が置き換わったとき（録音後の最終文字起こし、本文の編集・削除）は、`truncated: true` の `active` が届き、全文が最初から届き直す。蓄積した本文は置き換える。渡した segment ID がもうない場合も、最初の `active` が `truncated: true` になり、最初から届く。
- 無通信が `heartbeatMs`（既定 30 秒、5〜60 秒）続くと `notifications/events/heartbeat` が届く。どの通知も `_meta["io.modelcontextprotocol/subscriptionId"]` に stream の request ID を持つ。終えるときは `notifications/cancelled` を送る。取得に失敗すると、連続する失敗の最初だけ `notifications/events/error` が届く。heartbeat を続けながら、1秒から最大30秒まで待ち時間を倍増して再試行し、成功後は待ち時間を戻す。会議の削除や認証が必要な状態になると `notifications/events/terminated` が届く。
- `events/poll` と webhook（`events/subscribe` / `events/unsubscribe`）は `-32026`。同時に開ける stream は 32 本まで（超えると `-32025`）。
- 同梱 skill `meeting-live-follow`（ベータ）が、この購読で会議を追う手順を AI に案内する。
- Dahlia のチャットとエージェントは、同梱のプラグイン `pi-mcp-events` の tool（`subscribe_mcp_events`、`read_mcp_events`）で購読する。テンプレートの Live Meeting Assistant は、これで会議を追う。AI が追えるのは自分のターンが続いているあいだだけで、イベントが届いてもアイドルのチャットは動き出さない。

## English quick reference

Public tool IDs use TypeID prefixes: `mtg_`, `proj_`, `ws_`, `att_`, `transcript_`, and `seg_`. Reuse returned IDs unchanged; raw database UUIDs are not accepted as tool arguments. Desktop Dahlia AI sends the same IDs, including `meeting:mtg_...` mentions, while preserving display of historical UUID contexts and mentions. Generated screenshot references use `att_`; user-authored text is unchanged. Treat cursors and `next_after` as opaque values.

Local MCP defaults to all workspaces added to this Mac. `--write` enables writes across that scope; optional `--workspace` / `--workspace-id` restrict both reads and writes. For existing registrations, `--account local` or `--account <Dahlia account UUID>` is still accepted and is mutually exclusive with Workspace flags; a Databricks connection ID, an unknown or removed account fails without broadening access. `list_workspaces` returns `account_id` `local` for every Workspace on the Desktop. Existing IDs identify the destination Workspace. Creates require an explicit `workspace_id` or an unambiguous parent ID. Cross-Workspace references are rejected. Query results are grouped by Workspace; continue each group with its own Workspace ID and cursor.

`get_meeting_transcript` returns confirmed speech for the whole meeting. Pass `next_after` as `after` to read additions. `wait: true` waits up to 25 seconds only when empty. Empty responses still include `next_after`. Existing `cursor` pagination cannot be combined with `after`. Keep the same meeting and time range. On `transcript_changed_refetch_without_after`, omit `after` and rebuild your accumulated transcript. Missing bodies and authorization failures are errors, never empty successes.

Server revalidates authentication and Workspace permissions between reads and stops on disconnect. Recording status in `query_meetings` reflects synchronized recording events, not connectivity. Unconfirmed previews are not exposed. Recording, recognition, live captions, and durable transcript sync continue independently of MCP reads.

Local MCP supports push delivery of the MCP Events extension (`io.modelcontextprotocol/events`, protocol `2026-07-28` only) with one event type, `transcript.segment.finalized`. Open `events/stream` with the required `arguments.meeting_id`. You first get every confirmed segment saved so far, then each newly saved one, in save order. Each `cursor` is the segment ID (`seg_...`); using the last one resumes after it but cannot detect edits or deletions to earlier text during a disconnection if that segment survives. To rebuild current meeting state after interruption, discard accumulated text and reconnect without a cursor for a full snapshot. While recording, segments arrive only with "Create a first draft with live transcription" on; the transcript saved after recording always arrives. While connected, when already received text is replaced or edited, `notifications/events/active` with `truncated: true` is followed by the whole transcript again; replace what you accumulated. Age-bounded replay (`maxAgeMs` with a non-null cursor) returns `Unsupported`; `maxAgeMs` is ignored for null cursors. Event IDs distinguish each subscription and full replay, so client deduplication preserves the rebuilt transcript. The first read failure in an episode produces `notifications/events/error`; retries back off exponentially from 1 to 30 seconds while heartbeats continue, and a successful read resets the delay; lost authorization or a deleted meeting terminates the stream. Cancel with `notifications/cancelled`. Poll and webhook delivery are not offered.
