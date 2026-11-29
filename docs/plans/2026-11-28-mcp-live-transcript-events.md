# dahlia-mcp の確定文字起こし配信（MCP Events `events/stream`）

対象: local MCP（stdio helper `dahlia-mcp`）。アプリ側（録音・認識・保存）、Server MCP、Private Web、Electron、内蔵 Pi の MCP client は対象外。
状態: 実装・自動検証済み（2026-11-29）。現在の契約は[ライブイベント](../spec/desktop/local-mcp-and-projects.md#ライブイベント)。
`./scripts/run-dev.sh` のアプリでの録音による確認（完了条件の 2 項目め）が残る。
準拠する規格: MCP Events extension `io.modelcontextprotocol/events`（SEP-3415、Beta、protocol `2026-07-28` 以降）。
正本は [`specification/beta/events/events.mdx`](https://github.com/modelcontextprotocol/ext-events/blob/main/specification/beta/events/events.mdx)（2026-11-28 に確認）。

## 決まったこと

2026-11-28 にユーザーが決めた。最初の案（追記専用の表 `mcp_events` と録音の開始・停止のイベント）は、side chat での見直しで次の形に置き換えた。

- 種別は `transcript.segment.finalized` の 1 つ。録音の開始・停止は配信しない。
- `arguments.meeting_id` は必須。
- 接続したら、その時点までの確定文をまとめて送り、以後は保存されるたびに 1 件ずつ送る。
- 順序は会議の中での保存順（commit 順）。
- 差分だけの再開は、各イベントの `cursor`（= segment ID）を `events/stream` の `cursor` に入れて開く。中断後に現在の全文を再構築する場合は、蓄積を捨てて cursor なしで開く。別の引数は足さない。
- 送信済みの位置は helper のメモリにだけ持つ。helper の再起動で失われてよい。
- stream は会議の現在の確定文字起こしを映す。置き換え（batch の結果、本文の編集・削除）を検出したら `truncated: true` を送り、全文を最初から送り直す。渡された segment ID がもうない再接続も同じ。このため、ライブ初版が OFF の録音でも、録音後の最終文字起こしが保存された時点で届く。

## 作り

- 新しい表、migration、アプリ側の変更はない。helper が既存の `transcript_segments` を読む。
- 読み取りは `TextContentAccess.transcriptRows` に並び順 `committed`（`rowid`）を足して使う。
- 置き換えの検出は `get_meeting_transcript` の `after` と同じ `TranscriptAfter.page`（既読 prefix の digest 検証）を、保存順の列に使う。世代は固定値にし、同じ会議で次の録音が始まって transcript の記録が新しくなっても、追記だけなら送り直さない。
- 再接続の位置は、渡された segment ID の保存順の位置の次から。開いた時点で segment が会議になければ、最初の `active` を `truncated: true` にして最初から送る。cursor の segment が残っていれば切断中の既読部分の変更は検出できないため、中断後の現在状態を再構築する利用側は、蓄積を捨てて cursor なしで再接続する。
- 配信は `MCPEventStreams` のスケジューラが 250ms 間隔で heartbeat と読み取りを開始する。読み取りは別の worker で最大4件を同時実行し、長い本文取得が他の購読の heartbeat を止めない。stdout への書き込みは lock で直列化する。会議が消えたら `notifications/events/terminated` を送って閉じる。
- 同梱 skill `meeting-live-follow`（ベータ、2026-11-29 にユーザーが追加を依頼）が、購読で会議を追う手順を案内する。Events 非対応の client 向けのフォールバックは持たない。内蔵チャットの Pi は、同梱の `pi-mcp-events` で購読する（2026-11-29）。
- `server/discover` での宣言、`events/list`、heartbeat、`notifications/cancelled`、`events/poll` / webhook の `-32026`、同時 stream の上限（32）は最初の実装のまま。

## 完了条件

- [x] `MCPEventsTests`、関連スイート、全体のテスト、`CI=true ./scripts/lint.sh` が通る（集計行で件数を確認）。
- [ ] `./scripts/run-dev.sh` のアプリで、ライブ初版を ON にして録音し、`dahlia-mcp` に手で `events/stream` を送る。発話の確定ごとに届くこと、停止後の最終文字起こしで `truncated: true` の後に全文が届くことを確かめる。

## 未解決事項

1. Events に対応した外部 client がまだ少ない。実 client での確認ができるまでは、手で送る JSON-RPC と test が検証の全部になる。
2. SEP-3415 は Beta で、error code の番号は SEP の採択時点の割り当てに依存する。
3. 各読み取りで会議の確定文全体を読み、既読 prefix の digest を計算する（`wait` と同じ O(n)）。長い会議で負荷が問題になれば、変更の記録を検討する。
4. 会議より上の単位やカレンダーのイベント、要約完了のイベントは、この計画の後に検討する。
