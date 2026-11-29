# ミーティング Canvas

対象: macOS アプリ（`apps/macos`）と local MCP（`dahlia-mcp`）。Server、Private Web、Electron、書き出しは対象外。
状態: 段階 1〜3 を実装・自動検証済み（2026-11-30）。現在の契約は[ミーティング Canvas](../spec/desktop/meeting-canvas.md)。
実アプリでの確認（完了条件の最後の 2 項目）が残る。

AI エージェントが会議の内容を整理して描く画面。エージェントは JSON のブロックを MCP tool で書き、アプリが同梱の HTML/JS で描画する。
録音中も更新され、利用者はミーティング詳細の Canvas タブで見る。

## 決まったこと

2026-11-29 にユーザーが決めた。

- 1 ミーティングに 1 Canvas。
- 記法は JSON の宣言的なブロック（`canvas/v1`）。HTML の直書きは `html` ブロックに限る。
- `html` ブロックのスクリプトは止める。外部への通信も止める。
- Canvas の更新は、承認方式によらず毎回の承認なしで通す。書き先は Dahlia 内の Canvas だけで、利用者が削除できる。
- アプリ内で描画できればよい。書き出しは後回し。
- 過度に防御的な実装はしない。競合の検出、削除の記録（墓標や世代）、再送の仕組み、Canvas 専用の排他は持たない。

## 記法（`canvas/v1`）

desk-tools の `slides/v1` から、配置と意味だけを書く考え方を借りる。座標、スライド固有のキー、6 桁の色は持たない。

```json
{"apiVersion": "canvas/v1", "title": "週次定例",
 "blocks": [
  {"id": "now", "type": "card", "head": "いまの論点", "text": "- 移行の期日\n- 担当の決め直し"},
  {"id": "dec", "type": "list", "head": "決定事項", "items": ["期日は 12/15", "担当は A チーム"]},
  {"id": "kpi", "type": "row", "items": [
    {"type": "stat", "value": "3", "label": "未決の論点"},
    {"type": "stat", "value": "5", "label": "アクション"}]},
  {"id": "terms", "type": "table", "rows": [["用語", "意味"], ["UC", "Unity Catalog"]]}
 ]}
```

- 最上位のブロックは `id` が必須で、Canvas の中で一意にする。`row` / `grid` の中の部品は `id` を持たない。
- 部品は `text`、`list`、`card`、`table`、`stat`、`label`、`code`、`row`、`grid`、`html` の 10 種類。
- 文字の装飾は `**太字**`、リンク（HTTP / HTTPS）、`- ` の箇条書きだけ。
- 色は役割名だけを書く。値はアプリのテーマ（ライト／ダーク）が決める。
- 未知の `apiVersion`・`type`・キー、必須キーの欠落、型の違い、`id` の重複は、場所（`blocks[2].items[0]（stat）` の形）を付けて拒否する。
- 上限は 200 ブロック、JSON 全体 1 MiB。超える書き込みは拒否する。
- 1 回の更新は 50 操作、引数全体 1 MiB まで。入力 schema に書き、超過は DB transaction に入る前に拒否する。
  同じブロックを大量に置き換える更新を止め、録音中の書き込み transaction を短く保つため。

検証は `DahliaRuntimeSupport` に置き、helper とアプリが同じものを使う。

## 書き込み（local MCP）

| tool | 動作 |
| --- | --- |
| `get_meeting_canvas` | `meeting_id` の Canvas と `revision` を返す。ないときは空の Canvas |
| `update_meeting_canvas` | `operations` を順に適用する。`--write` のときだけ公開する |

`operations` の要素は次の 3 つ。

- `{"upsert": <ブロック>, "after": "<id>"}`（または `"before"`）: 同じ `id` があれば置き換え、なければ追加する。省くと、置き換えは元の位置、追加は末尾。
  先頭に置く手段がないため、実装で `before` を足した。
- `{"delete": "<id>"}`: ない `id` は成功として扱う。
- `{"title": "…"}`

- 最初の `update_meeting_canvas` が Canvas を作る。作成専用の tool は持たない。
- 1 回の呼び出しは 1 つの DB transaction で、全部適用するか何も適用しないかのどちらか。
- 同じ `id` の upsert は後勝ちで、競合の検出はしない（書き手はエージェントだけのため）。
- 応答は `revision` と、適用後のブロックの `id` の並び（`block_ids`）を返す。
  利用者が Canvas を削除した後の更新は、新しい Canvas を作る。エージェントは `block_ids` に自分の描いたブロックがないことで削除に気づき、
  全体を描き直すか、利用者に尋ねる。この読み方を tool の説明文に書く。削除を記録して再作成を拒否する仕組みは持たない。
- helper は書き込み後に、会議ごとの通知（`com.dahlia.canvas.changed.<meetingID>`）を `DistributedNotificationCenter` で送る。
  既存の `DahliaWorkspaceChangeNotification` はサイドバーの observation を全部張り直すので、数秒ごとの更新には使わない。

## 実行プロファイルと承認

`PiExtension/dahlia.ts` の MCP の判定は、実行プロファイルの制限、承認（`approve`）の順に行う。両方に例外が要る。
一致は server（`dahlia`）と tool 名（`update_meeting_canvas`）の両方で見る。

- エージェント（`bot` プロファイル）は、Dahlia の MCP の読み取り以外を承認判定の手前で拒否している。ここで `update_meeting_canvas` だけを通す。
  `get_meeting_canvas` は、既存の読み取り tool の判定（`get_` で始まる名前）でそのまま通る。
- `intake` と `scheduled` は変えない。どちらも Canvas を書けない。
- 通常チャットと `bot` では、`approve` の中の `approvalCheck` を通った後でこの tool を通す。省くのは承認カードと Auto review の審査だけで、
  承認方式（常に確認、Auto review、Full access）によらない。
  `approvalCheck` は、このプロセスが現在のセッションを持ち、ターンが停止されていないことを確かめる。これは省かないので、
  利用者が停止した後の更新は従来どおり拒否される。
- 他の書き込み tool と、他の server の同名 tool は従来どおり。

[チャットの書き込みと承認](../spec/desktop/chat-approval.md)と [Always-on エージェント](../spec/desktop/always-on-agent.md)にこの例外を書く。

## 保存

- 新しい表 `meeting_canvases`: `meetingId`（主キー、`meetings` の削除に従う）、`body`（JSON 本体）、`revision`、`createdAt`、`updatedAt`。
- forward migration を 1 本足す。配布済みの migration は変えない（[Database guide](../../apps/macos/Sources/Dahlia/Database/AGENTS.md)）。
- バックアップと復元の対象に足す。`WorkspaceBackupTransfer.meetingTables` は表を明示して列挙しており、足さなければ復元後に Canvas が消える。
  別の Workspace への復元では `meetingId` が付け替わる（既存の `references` の対応を使う）。
- Documents（Yjs）は使わない。共同編集と復元の仕組みが載っており、MCP の対象外でもある。人が Canvas を編集する段階で見直す。
- 検索、要約の入力、保存メモリーには取り込まない。

## 表示

- `DetailTab` に `canvas` を足す。Canvas がある会議だけにタブを出す。キーボードショートカットは ⌘5。
- 描画は `TranscriptWebSurface` と同じ作りの `WKWebView`（`websiteDataStore = .nonPersistent()`）。同梱の HTML/JS/CSS を読み、
  前回送った内容との差分（変わったブロックと順序）だけを送る。描画は WebContent プロセスで行い、MainActor を止めない。
- 会議を開いたら、その会議の通知を購読してから Canvas を MainActor の外で読む。以後は通知のたびに読み直す。
  アプリを閉じている間や、別の会議を見ている間に作られた Canvas も、開いた時点でタブに出る。
- 連続する通知は最新だけを反映する（置き換えられる projection）。別の会議に切り替えた後に届いた読み込み結果は、会議の ID を見て捨てる。
- 更新で利用者のスクロール位置を動かさない。
- 人の操作は閲覧と削除だけ。削除は会議の操作メニューから、会議やスクリーンショットの削除と同じ確認ダイアログ（`confirmationDialog`）を通して行う。
- `html` ブロックは `sandbox`（`allow-scripts` なし）の iframe に `srcdoc` で入れ、
  CSP は `default-src 'none'; style-src 'unsafe-inline'; img-src data:` にする。高さは上限付きの固定にし、中でスクロールさせる。
  発話は未信頼データなので、誘導された HTML が内容を外へ送る経路を塞ぐ。
- 本体のページも CSP で外部への通信を止める。
- 画面遷移は `WKNavigationDelegate` で止める。CSP は読み込みを止めるが、リンクによる遷移は止めないため。
  - 同梱のページ（file URL）の読み込みと iframe の `srcdoc` だけを許し、子フレームを含むそれ以外の遷移はすべて拒否する。
  - 通常ブロックの リンク（HTTP / HTTPS） は、メインフレームで利用者がクリックした `http` / `https` だけを既定のブラウザで開く。
    WebView の中では開かない。ほかの scheme は何もしない。
  - `html` ブロックの中のリンクは開かない。

## エージェント側

- 記法は `update_meeting_canvas` の説明文と入力 schema に載せる。エージェント（`bot`）は同梱 skill を読み込まないので、
  tool の定義が、通常チャット・エージェント・外部 client のすべてに届く唯一の経路になる。拒否の応答が場所を示すので、書き直しもこれで足りる。
- 同梱 skill `meeting-canvas` は、全部品を使うサンプルと更新の手順（変えたブロックだけを upsert する）を載せる補足とする。
  通常チャットと外部 client が読む。read-only の helper では一覧・取得から除く（`summary-editor` と同じ）。エージェントに skill を渡す変更はしない。
- Live Meeting Assistant の SOUL に、チャットの報告に加えて Canvas を更新することを足す。
- `dahlia-guide`、[Local MCP と Project 階層](../spec/desktop/local-mcp-and-projects.md)、承認とエージェントの仕様を更新し、
  現在の契約を `docs/spec/desktop/meeting-canvas.md` に書く。`docs/live-mcp.md` は文字起こしの配信の文書なので変えない。

## 段階

1. 記法の検証、表と migration、バックアップと復元、MCP の 2 tool、実行プロファイルと承認の例外。
2. Canvas タブ、描画面、削除。
3. skill とテンプレートの更新。
4. 後回し: 書き出し、発話時刻へのリンク、スクリーンショット（`att_...`）の埋め込み、人による編集、Server／Web、tool 呼び出しの途中（トークン単位）の表示。

## 完了条件

- [x] 記法の検証のテスト: 全部品のサンプルが通り、未知の `type`・キー、`id` の重複、上限超過が場所付きで拒否される。
- [x] MCP のテスト: upsert の置き換えと追加、`after`、delete、transaction の全部か無し、read-only での非公開、範囲外の会議の拒否、
  50 操作と 1 MiB を超える更新の拒否、応答の `block_ids`（削除後の更新では送ったブロックだけになること）。
- [x] migration のテスト: 配布済みの schema からの更新と、会議の削除で Canvas が消えること。
- [x] バックアップのテスト: 上書き復元と別の Workspace への復元で Canvas が残り、後者では付け替わった `meetingId` に付くこと。
- [x] Pi 拡張のテスト（`apps/macos/scripts/test-pi-extension.py`）: 通常チャットと `bot` の両方で `update_meeting_canvas` が承認なしで通ること。
  `bot` の他の書き込み tool、他の server の同名 tool、`intake` と `scheduled` からの呼び出しは従来どおり止まること。
  停止したターンからの `update_meeting_canvas` が拒否されること。
- [x] 表示のテスト: Canvas が先にある会議を開くとタブが出ること、会議を切り替えた後に届いた前の会議の読み込み結果が表示されないこと。
- [x] 描画面のテスト: 差分だけが送られること、`html` ブロックのスクリプトと外部への画像の読み込みが動かないこと。
- [x] 画面遷移のテスト: `html` ブロックのリンクと子フレームの外部への遷移が拒否されること。
  通常ブロックのリンクは、クリックした `http` / `https` だけがブラウザへ渡り、ほかの scheme とクリックによらない遷移は渡らないこと。
- [x] `swift build`、全体のテスト（集計行で件数を確認）、`CI=true ./scripts/lint.sh`、`apps/macos/scripts/test-responsiveness.sh` が通る。
- [ ] `./scripts/run-dev.sh` のアプリで、手で送る JSON-RPC の更新が Canvas タブに出ること。ライト／ダーク、空、削除を確かめる。
- [ ] 録音中のアプリで Live Meeting Assistant に会議を追わせ、Canvas が更新され続けること、録音と文字起こしが欠けないこと。

## 未解決事項

1. JSON 記法が HTML の直書きより少ないトークンで済むかは測っていない。段階 3 で同じ内容を両方で書かせて比べる。
2. 録音中の Canvas の書き込みは、確定文の保存と同じ SQLite に入る。transaction は短いが、録音中の実アプリでの確認が要る。
3. 部品の 10 種類で足りるかは、実際の会議で使って決める。足すときは `apiVersion` を保ったままキーを足し、サンプルにも足す。
