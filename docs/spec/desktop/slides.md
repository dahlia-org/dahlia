# スライド（artifacts）

対象: Desktop（macOS アプリ）と local MCP（`dahlia-mcp`）。採択: 2026-12-02（ユーザーと詰めた[計画](../../plans/2026-12-02-artifacts-slides.md)）。
Server、Private Web、Electron は対象外。

AI がページで区切って書く成果物。記法は desk-tools の `slides/v1` に揃え、Dahlia は HTML で描く。録音中に描き足す
[ミーティング Canvas](meeting-canvas.md) とは、保存・tool・表示を分ける。

## 所有と ID

- artifact は Workspace に属し、会議には属さない。同じ Workspace の複数の会議から紐づけられる。会議を消すと紐づけだけが消え、
  Workspace を消すと artifact も消える。エージェントとチャットのスレッドは Workspace に属さず、どの Workspace の artifact も書ける。
- 新しく作るときの Workspace は、エージェントが参照している会議などから決める。既定値は持たず、手がかりがなければ作る前に利用者に確かめる。
- artifact とページの ID は UUIDv7。MCP では TypeID（`art_…`・`page_…`）で見せる。ページの本文の中のリンク（`#page_…`）は TypeID のまま保存する。

## 記法

- 1 ページは、desk-tools のページのファイルから `apiVersion` と `kind` を外したもの。ページの ID は本文の外に持つ。
- 検証は desk-tools が生成する JSON Schema（`DahliaRuntimeSupport/Resources/SlidesSchema.json`、生成した版を同じ場所に記録）と、
  schema の外で desk-tools の build が止まる、ページの中で決まる構造の規則。規則の一致は、desk-tools の判定付きの適合の見本で確かめる。
  schema と見本は `apps/macos/scripts/generate-slides-schema.py` で作り直す。見た目の lint は写さない。
- `raw`（Google Slides 向けの引数）と、HTML を直接書ける部品は受け付けない。
- 画像は当面 http / https の URL と `asset:` のパスだけを受け付ける。
- 部品の `id`（矢印の端など）はページの中の名前で、ページ全体で引く。

## MCP

| tool | 動作 |
| --- | --- |
| `list_slides` | Workspace の artifact を更新の新しい順に返す（既定 50 件、上限 100）。`meeting_id` でその会議に紐づいたものに絞る |
| `get_slides` | 題、header、revision、ページの ID と revision の並び、紐づいた会議。`page_ids` のページだけ本文を返す |
| `update_slides` | 操作を 1 transaction で順に適用する。`--write` のときだけ公開する |

- 読み取りの tool は読み取り専用の `dahlia-mcp` でも使える。Workspace は `artifact_id` か `meeting_id` から引き、MCP の範囲の外は not_found。
- `update_slides` は `artifact_id` を省くと作る。作るときは `workspace_id` か `meeting_id` が要り、`meeting_id` ならその会議に紐づける。
- 操作は `insert`（ページの配列。ID は Dahlia が発行して `inserted_page_ids` で返す）、`update`（本文を丸ごと置き換え）、`move`、
  `delete`、`title`、`header`（`theme` と `authorNotes`）、`link_meeting`、`unlink_meeting`。`after` / `before` でページの場所を指す。
  同じ呼び出しで足したページは、その呼び出しの中では指せない。
- 上限は 1 回 50 操作（足すページを 1 つずつ数える）・引数 1 MiB、1 artifact に 200 ページ、1 ページ 64 KiB。
- リンク先のないページへのリンクは拒否せず、応答の `broken_links` で知らせる。
- ページの本文を変えたときだけページの revision を上げる。並べ替えでは上げない。artifact の revision は呼び出しごとに上げる。
- 通常のチャットとエージェント（`bot`）は、`update_slides` を承認方式によらず承認カードと Auto review の審査なしで通す。
  ネイティブの preflight は省かない（[チャットの書き込みと承認](chat-approval.md)）。AI は artifact そのものを消せない。

## 表示

- アーティファクトの画面はベータ機能で、設定の「一般 → ベータ機能 → アーティファクト」（`artifactsBetaEnabled`、既定 OFF、AI も変えられる）が
  ON のときだけ出す（2026-12-02 ユーザー決定）。OFF では、アーティファクトのページ、Workspace のページの「最近のアーティファクト」、
  会議の「アーティファクト」タブを出さない。出し分けるのは画面だけで、MCP の tool、保存、独立ウィンドウ、deep link は OFF でも動く。

- スライドは独立ウィンドウで開く。既定の大きさは Canvas の独立ウィンドウと同じ（ページの表示領域 1440 × 810 pt、小さい画面では収まる
  大きさ）。ヘッダーは `Dahlia Slides - {題}`、ページ番号、リンクのコピー。
- 1 ページずつ表示し、→ で次、← で前のページへ送る（端で止まる）。ページへのリンクを押すとそのページへ送る。
- ページは 960 × 540 px（13.333 × 7.5 in、1 in = 72 px）で、ウィンドウに収まるよう縦横の小さい方の倍率で拡大縮小する
  （`WKWebView.pageZoom`）。余白は中央に寄せる。ページはテーマの色で描き、ライト／ダークに追従しない。
- 開いている間は helper の通知とローカル DB の変更で読み直し、revision の変わったページとテーマの変更だけを描き直す。表示中のページは
  ID で保ち、消えたら同じ位置に、最後のページを見ていて末尾にページが足されたら新しい最後のページへ進む。
- 描画は WebContent プロセスの `WKWebView`（`websiteDataStore = .nonPersistent()`）。外部からは読み込まず、http / https のリンクを
  押したときだけ既定のブラウザで開く。URL と `asset:` の画像は描かず、枠を出す。
- 高さを指定した縦棒グラフは、見出し・凡例・折れ線・ラベルを含めて枠内に収める。必要な高さが指定を超える場合は、グラフ全体を同じ比率で縮小する。
- 入口: メインエリアの左上の Workspace 名から、Workspace のページを開く。Workspace のページは、更新の新しい会議・アーティファクト・
  Project を 5 件ずつ並べ、「すべて表示」でアーティファクトのページと Project のページへ進む。アーティファクトのページは Workspace の
  スライドを更新の新しい順に並べ（題、ページ数、更新日時、検索）、行を押すとウィンドウを開く。行の「…」に「開く」「スライドのリンクを
  コピー」「スライドを削除…」。会議のページの「アーティファクト」タブ（⌘6）は、その会議に紐づいたスライドを同じ形で並べる。
  作成のボタンはなく、作るのはチャットから頼む。表示名は「アーティファクト」（英語は Artifacts）。
- 削除は確認のあとで、artifact、ページ、会議との紐づけを消す。元に戻せない。画像（`files`）は残す。
- deep link は `dahlia://artifacts/{artifact_id}`（`art_…`、UUID も受け付ける）。MCP の応答の `slides_url` で、チャットのリンクから開く。

## 保存

- 表 `artifacts`（`workspace_id`、`kind`、`apiVersion`、`title`、`header`、`revision`）、`artifact_pages`（`artifactId`、`position`、`body`、
  `revision`）、`meeting_artifacts`（`v74_artifacts`）。
- Workspace のバックアップと復元に含める。別の Workspace として復元するときは、本文の Markdown の内部ページリンク先を新しいページの ID に書き換える。
  外部 URL、通常の本文、コードは変えない。
- Workspace の中身を別の Workspace に移してから削除するときは、artifact とページの ID、本文、会議との紐づけを保って移す。
- 検索、要約の入力、保存メモリーには取り込まない。

## 未適合・未検証

- 未実装: ファイルとスクリーンショットからの画像の取り込み、desk-tools への書き出し、同梱 skill。計画の段階 3・4。
- 未検証: 実アプリでの表示（各テーマ、ページ送り、拡大縮小、録音中の更新）と、desk-tools で組んだ Google Slides との見た目の差。
- 未適合: desk-tools の build が止まる規則のうち、`gantt` と `bars` の中身の検査と、文字の高さや幅の見積もりに頼るもの
  （`frame` からのはみ出し、矢印の端の形と重なり、`bent` のつながり、狭すぎる `row`）は写していない。これらは desk-tools で組むときに止まる。
- 未検証: 実モデルが tool の説明だけで slides/v1 のページを書けるか。

## 却下した案

- Canvas の表と tool を広げて両方を持つ: Canvas は会議に属し録音中に描き足す成果物で、所有と書き方が違うため（2026-12-02）。
- `apiVersion` で種類を見分ける: 記法の版を上げると判定が崩れるため。
- 定義をファイルに置く: 書き込みの検証と transaction を通らず、DB を正本にする原則に反するため。
- AI が付けるページの ID（`p1` など）: ID は Dahlia が UUIDv7 で発行する（2026-12-02 ユーザー決定）。
