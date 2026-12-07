# スライド（artifacts）

対象: Desktop（macOS アプリ）と内蔵 AI 用の local MCP（`dahlia-mcp`）。採択: 2026-12-02（ユーザーと詰めた[計画](../../plans/2026-12-02-artifacts-slides.md)）。
Server、Private Web、Electron は対象外。

AI がページで区切って書く成果物。記法と描画は [kumu](https://github.com/mats16/kumu) に揃える。録音中に描き足す
[ミーティング Canvas](meeting-canvas.md) とは、保存・tool・表示を分ける。

## 所有と ID

- artifact は Workspace に属し、会議には属さない。同じ Workspace の複数の会議から紐づけられる。会議を消すと紐づけだけが消え、
  Workspace を消すと artifact も消える。エージェントとチャットのスレッドは Workspace に属さず、どの Workspace の artifact も書ける。
- 新しく作るときの Workspace は、エージェントが参照している会議などから決める。既定値は持たず、手がかりがなければ作る前に利用者に確かめる。
- artifact とページの ID は UUIDv7。MCP では TypeID（`art_…`・`page_…`）で見せる。ページの本文の中のリンク（`#page_…`）は TypeID のまま保存する。

## 記法

- 1 ページは、kumu の `slides/v1` のページのファイルから `apiVersion` と `kind` を外したもの。色は使い方の名前で書く。
  ページの ID は本文の外に持つ。`artifacts.apiVersion` はいつも `slides/v1`。
- Dahlia 2.0.3 が保存したページ（旧い色名とキー）は変換しない。組めないページとして kumu の指摘（新しいキーの名前）を出し、
  AI が `update` で書き直す（2026-12-07 ユーザー決定: 後方互換は要らない）。
- 検証は kumu の組み立てそのもの。`packages/ui` が kumu から作る `DahliaRuntimeSupport/Resources/slides-check.global.js` を
  JavaScriptCore で動かし、ページを header（テーマと `authorNotes`）と一緒に 1 枚のデッキとして組む。組めなければ kumu の
  指摘を場所付きで返す。ほかのページへのリンクは文字に戻してから組む。見た目の lint は行わない。
- 1 ページずつ検査するので、ほかのページを読む部品（`spotlight` の `base`、`code` の `src`）は組めない。
- `raw`（Google Slides 向けの引数）と、HTML を直接書ける部品は受け付けない。
- 画像は当面 http / https の URL と `asset:` のパスだけを受け付ける。
- アイコンは同梱の Tabler（Iconify の `tabler:` のセット）の名前だけを受け付ける。ほかのセットと知らない名前は場所付きで拒否する。
- 部品の `id`（矢印の端など）はページの中の名前で、ページ全体で引く。

## MCP

スライドの tool と専用 skill は内蔵チャット・エージェントだけに公開する。内蔵 AI の起動にだけ `--app-internal` を渡す。
外部の Claude などに登録する通常の接続では、`--write` の有無によらず tool・skill・関連 resource を一覧から除き、名前や URI を直接指定しても拒否する。

| tool | 動作 |
| --- | --- |
| `list_slides` | Workspace の artifact を更新の新しい順に返す（既定 50 件、上限 100）。`meeting_id` でその会議に紐づいたものに絞る |
| `get_slides` | 題、header、revision、ページの ID と revision の並び、紐づいた会議。`page_ids` のページだけ本文を返す |
| `get_slides_image` | 1 ページを、スライドのウィンドウと同じ描画で画像（既定 WebP、960 × 540 px の 2 倍）にする |
| `update_slides` | 操作を 1 transaction で順に適用する。`--write` のときだけ公開する |

- 書き方は同梱 skill の `slides` が持つ（kumu の `kumu-slides` skill を Dahlia の tool 向けに直したもの）。
- 読み取りの tool は読み取り専用の `dahlia-mcp` でも使える。Workspace は `artifact_id` か `meeting_id` から引き、MCP の範囲の外は not_found。
- ページの組み立て検証は DB の書き込みトランザクションの外で行う。保存時に読み取った状態と照合し、同時編集や削除があれば競合として拒否する。会議への紐づけも保存時に再確認する。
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
- 表示は kumu のビューアー（`mountViewer`）。1 ページずつ表示し、→・Space・PageDown で次、←・PageUp で前のページへ送る（端で止まる）。
  ページの左右 30% のクリック、横の払いでも送る。ページへのリンクを押すとそのページへ送る。左下の操作パネル（ページ番号、前後、ノート、
  レーザー・ペン、全画面）はマウスを重ねたときとキーボードで来たときだけ出す。N でスピーカーノートを出し、F でページだけを全画面に
  する（WKWebView の要素の全画面を有効にしている）。
- ページは 960 × 540 px（13.333 × 7.5 in、1 in = 72 px）で、ビューアーがウィンドウに収まる大きさに縮めて中央に置く。地は暗い灰色。
  ページはテーマの色で描き、ライト／ダークに追従しない。
- 開いている間は helper の通知とローカル DB の変更で読み直し、revision の変わったページとテーマの変更だけを描き直す。表示中のページは
  ID で保ち、消えたら同じ位置に、最後のページを見ていて末尾にページが足されたら新しい最後のページへ進む。
- 描画は WebContent プロセスの `WKWebView`（`websiteDataStore = .nonPersistent()`）で、kumu の `compileDeck` と `createRenderer` が
  ページを SVG にする。kumu は読み込んだ書体の字幅を測って行を決める。書体は同梱の Noto Sans JP・Cascadia Mono の 400・700（OFL、
  Google Fonts の TTF を WOFF2 にしたもの、`Resources/Documents`）を `dahlia-slides://file/…` から `FontFace` で渡し、Google Fonts には
  繋がない（`webFonts: false`）。アイコンは同梱の Tabler（`slides-icons.json`）から SVG にして描き、Iconify には繋がない。
  http / https のリンクを押したときだけ既定のブラウザで開く。URL と `asset:` の画像は描かず、枠を出す。
- 組めないページは kumu の指摘を出し、ほかのページは描く。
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

- 未実装: ファイルとスクリーンショットからの画像の取り込み、Google Slides への書き出し。計画の段階 3・4。
- 未検証: 実アプリでの表示（各テーマ、ページ送り、拡大縮小、録音中の更新）と、実モデルが skill と tool の説明で kumu のページを書けるか。

## 却下した案

- Canvas の表と tool を広げて両方を持つ: Canvas は会議に属し録音中に描き足す成果物で、所有と書き方が違うため（2026-12-02）。
- `apiVersion` で種類を見分ける: 記法の版を上げると判定が崩れるため。
- 定義をファイルに置く: 書き込みの検証と transaction を通らず、DB を正本にする原則に反するため。
- AI が付けるページの ID（`p1` など）: ID は Dahlia が UUIDv7 で発行する（2026-12-02 ユーザー決定）。
- kumu の JavaScript と書体を CDN（esm.sh・Google Fonts）から読む: CSP を開き、版の固定・改ざん・オフラインの扱いが増える。
  JavaScript は約 280 KB、書体は WOFF2 で約 4.8 MB、Tabler のアイコンは約 2.3 MB で、同梱で足りる（2026-12-04、2026-12-07 ユーザー決定）。
- Iconify のほかのセットも描く: アイコンを外から読むか、セットごとに数 MB を同梱することになる。kumu の勧める Tabler の 1 セットに絞る。
- desk-tools の JSON Schema と build の規則を Swift に写す: kumu の版を上げるたびに写し直しがずれる。kumu を JavaScriptCore で動かせば同じ判定になる。
- 2.0.3 のページを kumu の形に変換する: 変わったキーが多く（`head`→`title`、`band`→`takeaway`、bars の `hot` を items へ など）、
  ベータ機能の旧データのために変換器を持つ価値がない（2026-12-07 ユーザー決定）。
