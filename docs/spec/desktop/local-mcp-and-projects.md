# Local MCP と Project 階層

対象: Desktop・local MCP。採択: 2026-07。詳細な操作は [Project workspaces](../../project-workspaces.md)。

## Workspace 境界

署名済み stdio helper `dahlia-mcp` は `--workspace <ws_TypeID>`（互換名 `--workspace-id`）指定時に参照範囲を固定する。`--account local` はアプリの単一アカウントを指定し、Workspace 指定とは排他にする。アカウント UUID は受け付けず、全件参照へ fallback しない。未指定時と `--account local` はアプリに追加済みの全 Workspace を対象にする。Provider account は Workspace を所有しない。`list_workspaces` は名前・ローカル種別・`account_id: local`・保持状態を返す。query は任意の `workspace_id` で絞り込み、省略時は Workspace ごとの結果・cursor・取得失敗を返す。詳細 ID の実所属と cursor の Workspace、meeting、ordering identity を検証し、明示 scope を広げない。

既定は SQLite read-only、明示 `--write` が公開 write tool を有効にする。`--write` 単独も許可する。任意の `--workspace` / `--workspace-id` は読み書きの範囲を制限する。更新・削除先は対象 ID、新規作成先は明示的な `workspace_id` または一意の親 ID で解決する。ワークスペースをまたぐ参照と曖昧な作成先は拒否する。helper は migration や permission 変更をせず、初期化時の schema 検証でアプリ更新後の初回起動を必要とする。

発見は compact metadata と [summary 本文の検索](search.md)、詳細は保存済み summary と Calendar 参加者のスナップショット（`get_meetings` の `attendees`。予定がなければ省略し、一覧には含めない）、原文 transcript のページング、保存済み screenshot（クロップ座標があれば透過的に適用）を返す。保存済み取得では音声、note、翻訳、未確定 transcript と transcript 全文検索は対象外。未確定文を MCP へ公開しない。Notes（Documents）は MCP の対象外とする。会議の Canvas は `get_meeting_canvas`・`get_meeting_canvas_image`（描いた画像）と、`--write` のときの `update_meeting_canvas` で読み書きする（[ミーティング Canvas](meeting-canvas.md)）。内蔵 AI 専用のスライド機能は `list_slides`・`get_slides`・`get_slides_image`（描いた画像）と、`--write` のときの `update_slides` で読み書きする（[スライド](slides.md)）。外部 MCP クライアントにはスライドの tool・専用 skill・関連 resource を公開せず、直接指定も拒否する。summary schema v3 の description と meeting metadata の更新は [サマリー](summary.md) に従う。

スクリーンショットの `file_path` は切り抜き前の原本、`crop_rect` は左上原点の正規化座標を示す。画像応答は切り抜き済みであり、座標を再適用しない。`mime_type` は `query_screenshots` と `get_screenshots(include_images: false)` では原本の形式、既定の画像付き応答では返却画像の形式を示す。原本のデコーダー選択には query または画像なしの metadata を使う。保存契約は [画像](../shared/sync.md#画像の-variant-と保存形式) に従う。

## 同梱 skill

`dahlia-mcp` は MCP Skills extension（`io.modelcontextprotocol/skills`、SEP-2640）を MCP `2026-07-28` の `server/discover` の capabilities に宣言し、`skills/list`・`skills/get`・`resources/list`・`resources/read` で skill を配布する。正本は `DahliaFoundation` の `Skills/` で、skill directory 内の全ファイルを `skill://dahlia/<name>/<path>` として公開し、manifest に SHA-256 digest と byte 長を載せる。アプリ内チャットの Pi は同じファイルを `--skill` で preset として読む（Pi 1.5.2 の MCP client は Skills extension に対応しないため）。modern request は毎回 `params._meta` の protocolVersion と clientCapabilities を検証し、初期化 handshake なしで処理する。discovery・一覧・resource read は cache field を返す。従来の `2025-06-18` initialize と resource 応答も維持するが、そちらには beta extension を宣言しない。extension 非対応の client 向けに、instructions にも `SKILL.md` の URI を列挙する。read-only では書き込みで完結する skill（`meeting-canvas`・`summary-editor`）を一覧・取得から除く。`projects-optimizer` は read-only では調査と提案までとし、適用済みと報告しない。skill は公開 tool の使い方だけを書き、新しいデータ経路を持たない。

| Skill | 担当 |
| --- | --- |
| dahlia-guide | 要約の入力・スクリーンショット選別・プロンプトの仕組みと、アプリの使い方・設定の案内 |
| meeting-canvas | 会議の Canvas の目的（議事録は要約が持ち、Canvas は文字ではなく構成で説明する）と原則、部分更新と作り直しの使い分け、録音中に届く `<transcript>` での更新、図と表の記法、原則を当てはめた例（型ではない）、`html` ブロックの実装例（タイムライン・フロー・2 軸・棒）。read-only では一覧・取得から除く |
| meeting-live-follow（ベータ） | 1件の会議の確定文字起こしを `transcript.segment.finalized` の購読で、保存されるたびに追う。置き換えを受けたら蓄積を作り直す。購読できない client では、使えないことを伝える |
| meeting-reviewer | 1件の会議を目的に照らして振り返り、タイムスタンプ付きで改善点を示す |
| meeting-search | 検索パラメーター（`ical_uid`・`attendee`・Project・期間）の使い分けと検索シナリオ |
| projects-optimizer | Project 構成、meeting assignment、description の改善と Project の分け方 |
| slides | スライド（artifact）の書き方。kumu の skill を Dahlia の tool 向けに直したもので、ページの順と 1 ページ 1 メッセージ、部品と記法（kumu の `slides/v1`）、`get_slides_image` での見直し。内蔵 AI の書き込み可能な接続だけに配る |
| summary-editor | 指示による訂正と、文字起こし・スクリーンショットを確認した見直し。証拠の判断基準を含む |

Thread は Workspace・Project に属さず、開いている Meeting／Project は送信時の context としてだけ渡す。Workspace 切替では会話を維持する。
chat の Dahlia helper は `--account` を付けずに起動し、すべての Workspace を参照する。
start / resume とも Dahlia helper を使い、要約は全 MCP を無効にする。外部 client の登録範囲は chat の選択と独立する。

## Project の正本

`projects.id` を安定 identity、parent ID + name を階層の正本とする。path は読込・操作計画時に導出し、別の正準 path を保存しない。sibling の一意性は Unicode 正規化・case fold による nameKey で判定し、app / migration / MCP の共通処理で強制する。

root + 1 subproject の2段階に限定し、parent は同一 Workspace の root、子は children を持てない。root だけが明示 projectType を持ち、子は継承する。revision、Workspace 所有の不変性、同一 Workspace meeting membership を DB と各 writer で検証する。直接 SQL は supported mutation interface ではない。

## Export directory

directory は派生 Summary 出力先。Project 作成では作らず、rename / reparent で旧 derived path に沿う tracked Summary だけを移し、必要な directory を遅延作成する。無関係な file や directory 全体は動かさない。filesystem event は tracked export path を保守できるが、Project の作成・同定・rename・reparent・削除をしない。

file と DB の変更は shared Workspace lock、完全な事前検証、単一 DB transaction、失敗時の file compensation を使う。[summary 訂正](summary.md#訂正と-export) も同じ境界を共有する。

## 制約

既存の旧 path からの移行は UUID、description、日時、membership を保ち、深い階層を元 root の直下へ平坦化し、名前衝突を決定的 suffix で解消する。既存 Summary は動かさず、legacy path を保持する。

local MCP は Project の削除・統合を公開しない（復旧契約が未定のため）。Server の domain transaction による削除は [同期契約](../shared/sync.md) の別経路として扱う。

## 部分保持本文の読み取り

helper は SQLite の完全性と保持 revision を検査し、不足する本文の取得をアプリ側の本文アクセスサービスに同梱 helper 用 IPC で依頼する。helper へ token を渡さず、アプリ側も要求の Workspace / meeting を検査する。保持済み本文はオフラインでも読み、利用日時の更新は best-effort の通知にする。transcript cursor に保持 revision を含め、異なる版をページ間で混ぜない。本文状態を `text_content` に返す。

本文 IPC は provider のページごとの通信期限で失敗を判定し、全ページ取得に画像用の合計30秒期限を適用しない。helper は本文取得完了の応答まで待つ。要求の書き込みと broker 側の応答書き込みには既存の期限を保ち、応答サイズ上限も維持する。broker 停止時は処理中の取得をキャンセルし socket を閉じる。

検索は Mac に保持したデータを対象とし、`meetings` または `screenshots`、`next_cursor`、`search_scope` を返す。Server 検索と `server_cursor` は提供しない。本文・要約を書き出す処理では、未保持の本文を空として成功させない。

## 確定文字起こしの差分取得

採択: 2026-09-10。Local / Server の `get_meeting_transcript` は `after` と `wait` を受け付ける。`after` はワークスペース・会議・時間範囲に結び付いた不透明な取得位置で、空の結果でも `next_after` を返す。既読 prefix と世代の検証で編集・削除・再生成・途中への遅延挿入を検出し、利用側へ `after` を外した再取得を要求する。対象は会議全体で、既存の `cursor` と本文フィールドは維持する。`after` と `cursor` は同時指定しない。

`wait=true` は確定文がない場合だけ最大25秒待つ。待機中に DB トランザクションやロックを保持せず、Server は各読み取りで認証・共有権限を再確認し、切断で待機を終了する。本文未保持や認証失敗を新着なしとして扱わない。未確定文の MCP 公開、専用ライブツール、ライブ HTTP、プレビューストアは持たない。確定文の push 配信は次節のライブイベントで行う。アプリのライブ字幕・音声認識・確定文同期は既存経路を維持する。操作例は [MCP の差分取得とワークスペース](../../live-mcp.md) を参照。

## ライブイベント

採択: 2026-11-28（同日の見直しで、種別を確定文の 1 つにし、新しい表を使わない形にした）。Local MCP は MCP Events 拡張（`io.modelcontextprotocol/events`、SEP-3415、Beta）を `2026-07-28` の `server/discover` だけで宣言し、`events/list` と push 配信の `events/stream` を提供する。種別は `transcript.segment.finalized` の 1 つ。`events/poll` と webhook は `Unsupported`（`-32026`）、`2025-06-18` では `events/*` を `-32601` にする。

stream は 1 つの会議の現在の確定文字起こしを映す。

- `arguments.meeting_id` は必須。範囲外と存在しない会議は区別せず `-32602`。
- 開いたら、その時点までの確定文を 1 件ずつ `notifications/events/event` で送り、以後は保存されるたびに送る。順序は会議の中での保存順（commit 順、`rowid`）で、発話時刻の順にはしない。後から確定した少し前の発話を、再接続で飛ばさないため。
- 各イベントの `cursor` は segment の ID（`seg_...`）。`eventId` は購読と全文再送ごとの識別子を含み、置換後も残る segment が client の重複除去で捨てられないようにする。非 null cursor と `maxAgeMs` の併用は未対応のため `Unsupported`（`-32026`、`feature: "maxAgeMs"`）で拒否し、再送期間を黙って無視しない。null cursor では規格どおり `maxAgeMs` を無視する。client は最後に受け取った `cursor` を `events/stream` の `cursor` に入れて開き直すと、その後の分から受け取る。`cursor` を省くと会議の最初から送る（規格の「null は今から」とは異なる）。
- 送信済みの位置と既読 prefix の digest は helper のメモリにだけ持つ。再接続時は client が送る segment ID から位置を復元するが、その segment が残っていれば切断中の既読部分の編集・削除は検出できない。中断後に現在の全文を再構築する利用側は、蓄積を捨てて cursor なしで再接続する。新しい表も、アプリ側の記録も持たない。
- 接続中の置き換えの検出は `get_meeting_transcript` の `after` と同じ既読 prefix の検証（`TranscriptAfter`）を、保存順の列に使う。世代は固定し、同じ会議で次の録音が始まって transcript の記録が新しくなっても、追記だけなら送り直さない。batch 文字起こしによる置換や既読部分の編集・削除を検出したら、`truncated: true` の `notifications/events/active` を送り、全文を最初から送り直す。渡された segment ID が会議にもうない再接続も、最初の `active` を `truncated: true` にして最初から送る。
- このため、ライブ初版が OFF の録音でも、録音後の最終文字起こしが保存された時点で届く。録音中に届くのは初版が ON のときだけ。
- payload は `workspace_id`、`meeting_id`、`segment_id`、`text`、`speaker`、`started_at`、`ended_at`、`elapsed_seconds`、`ended_elapsed_seconds`、`timestamp`（`get_meeting_transcript` の segment と同じ値）。`timestamp`（イベントの日時）は発話の終了時刻、なければ開始時刻。
- helper は開いた stream の会議の確定文を定期的に読み直す。読み取りの同時実行を制限し、長い本文取得中も heartbeat と他の購読の配信を続ける。本文が端末にない Server Workspace の会議は、`get_meeting_transcript` と同じくアプリに取得を依頼する。取得失敗は連続する失敗の最初だけ `notifications/events/error` で通知し、1秒から最大30秒まで待ち時間を倍増させて再試行する。待機中も heartbeat は続け、取得に成功したら待ち時間を戻す。認証が必要になったり指定したアカウントが削除されたら、`notifications/events/terminated`（`Forbidden`）で閉じる。会議が削除されたり範囲から外れたりしたら、`notifications/events/terminated`（`NotFound`）を送って stream を閉じる。
- heartbeat は既定 30 秒（5〜60 秒）で、最後に送った segment ID を `cursor` に載せる。同時 stream は 32 本まで（`-32025`）。`notifications/cancelled` の処理後は、その stream へ書かない。
- 配信の telemetry は持たない。

## 未適合・未検証

- 未確定: 文書取得・書き込みツールは次段階に置く。安定したブロック ID を備えることが前提だが、ツールの仕様と時期は未確定。
- 未検証: ライブイベントを Events 対応の実 client で受けた確認。内蔵チャットは同梱の `pi-mcp-events`（[Pi runtime](pi-runtime.md)）で購読できるが、録音中のアプリでの確認はまだない。検証は test と手で送る JSON-RPC に限られる。SEP-3415 は Beta で、error code の番号は採択時点の割り当てに依存する。
- 未確定: 会議より上の単位やカレンダーのイベント、要約完了のイベント。
- 既知の制約: 各読み取りで会議の確定文全体を読み、既読 prefix の digest を計算する（`get_meeting_transcript` の `wait` と同じ O(n)）。長い会議で負荷が問題になれば、変更の記録を検討する。

## 却下した案

- slash 区切りの path を identity にする: rename の fan-out と offline の曖昧性を増やすため。
- 親 ID と path の二重正本: rename の fan-out と offline の曖昧性を増やすため。
- Finder との双方向の階層同期: rename の fan-out と offline の曖昧性を増やすため。
- 任意の階層と子への type 複製: 製品に必要な範囲を超えるため。
- 録音の開始・停止のイベント: 不要と判断したため（2026-11-28）。
- イベントを追記専用の表（`mcp_events`）にアプリが記録する: 録音の開始・停止を配信しないなら、既存の `transcript_segments` と helper のメモリ上の位置で足り、schema とアプリ側の変更が要らないため。
- `meeting_id` を任意にする: 省略すると、範囲内の全会議の文字起こしをまとめて送ることになるため。
- 発話時刻の順に送る: 2 系統の音源で少し前の発話が後から確定すると、再接続で飛ばされるため。
- ライブの確定文だけに限る（置換後の本文は送らない）: client が会議の現在の文字起こしを stream だけで追えるようにするため。
