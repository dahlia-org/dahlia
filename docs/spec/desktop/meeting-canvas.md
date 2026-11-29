# ミーティング Canvas

対象: Desktop（macOS アプリ）と local MCP（`dahlia-mcp`）。採択: 2026-11-29（ユーザー承認の実装計画）。Server、Private Web、Electron、書き出しは対象外。

AI が会議の内容を整理して描く画面。AI は宣言的な JSON のブロック（`canvas/v1`）を MCP tool で書き、アプリが同梱の HTML/JS で描く。
利用者は会議の「キャンバス」タブで、録音中も更新を見る。

## 記法（`canvas/v1`）

- 配置と意味だけを書き、座標・色の値・レイアウトはアプリが決める（desk-tools の `slides/v1` の考え方を借りた）。
- 部品は `text`・`label`・`card`・`list`・`stat`・`table`・`code`・`row`・`grid`・`html`。最上位のブロックは Canvas の中で一意の `id`（英数字・`-`・`_`、64 文字まで）を持つ。`row`（6 個まで）と `grid`（24 個まで、`cols` 1〜4）の中の部品は `id` を持たず、`row`・`grid`・`html` を入れられない。
- 色は役割名の `tone`（`accent`・`positive`・`caution`・`critical`・`muted`）だけで、値はシステムの色に従いライト／ダークに追従する。
- 文字の装飾は `**太字**`、リンク（HTTP / HTTPS）、行頭の `- ` の箇条書きだけ。
- 未知の `type`・キー・tone、必須キーの欠落、型の違い、`id` の重複は、場所（`operations[1].upsert.items[0] (stat)` の形）を付けて拒否する。
- 上限は Canvas 1 つに 200 ブロックと 1 MiB。
- 記法の正本は `MeetingCanvas`（`DahliaRuntimeSupport`）で、helper とアプリが同じ検証を使う。

## MCP

| tool | 動作 |
| --- | --- |
| `get_meeting_canvas` | Canvas・`revision`・`block_ids` を返す。Canvas がなければ空で `revision` 0 |
| `update_meeting_canvas` | `operations` を順に適用する。`--write` のときだけ公開する |

- 操作は `{"upsert": ブロック}`（同じ `id` を元の位置で置き換えるか末尾に足す。`after` / `before` で置く場所を決める）、`{"delete": id}`（ない `id` は成功）、`{"title": 文字列}`（200 文字まで）。
- 最初の更新が Canvas を作る。1 回の呼び出しは 1 つの transaction で、全部適用するか何も適用しない。
- 1 回の呼び出しは 50 操作・引数 1 MiB まで。超過は書き込み transaction の前に拒否し、録音と同じ SQLite を長く握らない。
- 同じ `id` の更新は後勝ちで、競合は検出しない。書き手は AI だけである。
- 応答は `revision`、適用後の `block_ids`、独立ウィンドウを開く `canvas_url`。利用者が Canvas を削除した後の更新は新しい Canvas を作るので、AI は自分の描いたブロックが `block_ids` にないことで削除に気づく。削除を記録して再作成を拒否する仕組みは持たない。
- 記法は tool の説明文と入力 schema に載せる。skill を読まないエージェントにも届く唯一の経路だからである。同梱 skill `meeting-canvas` は使い方とデザインの補足（原則、ページ例、`html` の実装例を `references/` に持つ）で、read-only の helper では一覧から外す。
- 書き込み後、helper は会議ごとの通知（`com.dahlia.canvas.changed.<会議 ID>`）を送る。Workspace の通知はサイドバーの監視を全部張り直すので使わない。

## 実行プロファイルと承認

- 通常のチャットとエージェント（`bot`）は、`update_meeting_canvas` を承認方式によらず承認カードと Auto review の審査なしで通す。書き先は Dahlia 内の Canvas だけで、利用者が削除できる。
- ネイティブの preflight（`approvalCheck`: このプロセスが現在のセッションを持ち、ターンが停止されていない）は省かない。停止後の更新は拒否される。
- エージェントが書ける Dahlia の tool はこれだけで、他の書き込み tool は従来どおり拒否する。取り込み（`intake`）と定期実行（`scheduled`）は Canvas を書けない。
- 一致は server（`dahlia`）と tool 名の両方で見る。他の server の同名 tool は従来どおり承認を通す。

## 保存

- 表 `meeting_canvases`（`v71_meetingCanvases`）: `meetingId`（主キー、会議の削除に従う）、`body`（`canvas/v1` の JSON）、`revision`、`createdAt`、`updatedAt`。
- バックアップと復元に含める。別の Workspace への復元では付け替わった会議 ID に付く。
- 検索、要約の入力、保存メモリーには取り込まない。Documents（Yjs）は使わない。

## 表示

- 会議の詳細の「キャンバス」タブ（⌘5）。Canvas の有無によらず常に出す。Canvas がない会議では空状態と「キャンバスを作成」ボタンを出す。ボタンは右サイドパネルに新しいチャットを開き（既存のチャットを開いていても新規にする）、その会議をコンテキストに図解を依頼する。保存前の下書きの会議と編集できない Workspace では押せない。
- 元のチャットに未送信の文章・参照・画像（準備中も含む）、キュー内の入力、準備中や実行中の依頼があれば、そのチャットを別ウィンドウに残す。作成依頼の再試行は操作時点の会議と Workspace を使い、選択が変わっても別の会議へ向けない。会議が削除済みなどで参照できなければエラーを表示する。
- Canvas タブの内容領域の右上にある、枠線なしの「別ウィンドウで開く」アイコンで、その会議に固定した独立ウィンドウを開く。同じ会議は既存のウィンドウを前面に出す。メイン画面で別の会議を選んでも独立ウィンドウは元の会議を表示し、更新と削除を追従する。閉じる操作は Canvas を削除しない。アイコンはホバーで背景をハイライトし、黒背景のヘルプを出す。
- deep link は `dahlia://meetings/{meeting_id}/canvas`。`meeting_id` は MCP と同じ `mtg_…` 形式で、UUID も受け付ける。チャットのリンクと外部 URL の両方から独立ウィンドウを開く。未作成・削除済みの Canvas は空状態を表示し、後から作られれば表示する。
- 会議の操作メニューと独立ウィンドウのリンクボタンで「キャンバスのリンクをコピー」できる。リンクはローカルの会議を開くもので、内容を共有・公開しない。
- 会議を開くと、その会議の通知を購読してから Canvas を MainActor の外で読む。以後は helper の会議通知とローカル DB の Canvas・会議名の変更で読み直す。Project／Workspace の削除による cascade も反映する。文字起こしだけの変更では読み直さない。アプリを閉じている間に作られた Canvas も、開いた時点で出る。読み直しは最新だけを反映し、別の会議に切り替えた後に届いた結果は捨てる。
- 描画は WebContent プロセスの `WKWebView`（`websiteDataStore = .nonPersistent()`）。前回から変わったブロックと順序だけを送り、変わらないブロックは作り直さない。送信に失敗したり WebContent が落ちたら、読み込み直して全部を送り直す。
- 利用者の操作は閲覧、チャットへの作成依頼、削除。削除は会議の操作メニューの「キャンバスを削除…」から確認のあとで行う。
- `html` ブロックは `sandbox`（`allow-scripts` なし）の iframe に `srcdoc` で入れ、`default-src 'none'; style-src 'unsafe-inline'; img-src data:` の CSP を付ける。本体のページも同じく外部への読み込みを止める。発話は未信頼データなので、誘導された HTML が内容を外へ送る経路を塞ぐ。
- 画面遷移は同梱のページと iframe の `srcdoc` だけを許す。本体のページで利用者がクリックした `http` / `https` のリンクだけを既定のブラウザで開き、WebView の中では開かない。`html` ブロックの中のリンク、クリックによらない遷移、他の scheme は何もしない。

## 未適合・未検証

- 未検証: 実アプリでの表示（ライト／ダーク、空、削除）と、録音中に AI が描き続けるときの録音と文字起こしへの影響。
- 未検証: JSON の記法が HTML の直書きより少ないトークンで済むか。
- 未確定: 部品の種類が足りるか。足すときは `apiVersion` を保ってキーを足す。
- 未実装: 書き出し、発話時刻へのリンク、スクリーンショットの埋め込み、人による編集、Server／Web、tool 呼び出しの途中の表示。

## 却下した案

- Canvas を Documents（Yjs）にする: 共同編集と復元の仕組みが要らず、Documents は MCP の対象外のため。人が編集する段階で見直す。
- 毎回の承認を求める: 承認を挟むとリアルタイムに描けないため（2026-11-29 ユーザー決定）。
- 削除の記録（墓標や世代）で再作成を拒否する: 過度に防御的なため。応答の `block_ids` で AI が気づく形にした（2026-11-29 ユーザー決定）。
- 1 会議に複数の Canvas: 一覧と選択の UI、tool の引数が増えるため（2026-11-29 ユーザー決定）。
- `html` ブロックでスクリプトを許す: 外部送信の経路を塞げないため（2026-11-29 ユーザー決定）。
