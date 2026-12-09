# スライド：Canvas とは別の、ページで区切った成果物（artifacts）

対象: macOS アプリ（`apps/macos`）、local MCP（`dahlia-mcp`）、同梱 skill。Server、Private Web、Electron、Canvas の記法と、ライブキャンバスの動きは変えない。
状態: 段階 1・2 を実装・自動検証済み（2026-12-02）。現在の契約は[スライド](../spec/desktop/slides.md)。スライドは独立ウィンドウに 1 ページずつ表示し、← / → で送り、ウィンドウに合わせて拡大縮小する。入口は Workspace のページ、アーティファクトのページ、会議の「アーティファクト」タブ（いずれも 2026-12-02 のユーザーの指示）。段階 3・4（画像の取り込み、書き出し）が残る。

## 目的

Canvas（`canvas/v1`）は録音中に AI が描き足していく、比較的ラフな成果物である。スライドはこれよりきちんとした成果物で、
ページで区切って見せ、desk-tools（`slides/v1`）でそのまま Google Slides に組めるようにする。保存、tool、表示は Canvas と分ける。

## 決めたこと

2026-12-02 にユーザーが決めた。

- **所有:** artifact は Workspace に属する。会議には属さず、同じ Workspace の複数の会議から紐づけられる。会議を消しても artifact は残り、
  紐づけだけが消える。画像は Workspace の `files` に置く。エージェントとチャットのスレッドは今どおり Workspace に属さず、
  どの Workspace の artifact も書ける（Canvas を書くのと同じ）。アカウントの区別は持たない。
- **入れる Workspace:** エージェントが、参照している会議などの情報から決める。手がかりがないときの既定値は持たず、エージェントが利用者に確かめる。
- **承認:** `update_slides` は、Canvas と同じく承認方式によらず、承認カードと Auto review の審査を挟まずに通す。
- **開く場所:** artifact のページを足す。会議に紐づかない artifact も、そこから開ける（「artifact のページ」を参照）。
- **画像の形式:** Dahlia ではすべて WebP にする。Google Slides 向けの変換は、その実装を考えるときに決める。
- **画像の参照:** ページの本文から `files` の ID を直接書いて参照する。artifact と画像を結ぶ表（`artifact_files`）は持たない。
  `meeting_attachments` は会議への所属を管理するために要るが、artifact はページの中から指すだけなので、結ぶ表を保つ手間が無駄になる。
- **ID:** artifact とページの ID は、ほかの表と同じく UUIDv7 にする。AI と利用者に見せるときは TypeID にする（「ID」を参照）。
- **記法:** desk-tools の `slides/v1` との互換を、Canvas との共通化より優先する。Canvas はまだベータで記法が決まっていないので、
  この計画では分けて考え、後で Canvas の側を `slides/v1` に寄せる。
- **`raw` と HTML:** スライドは Dahlia が HTML で描くので、Google Slides 向けの引数を書く `raw` は受け付けない。HTML を直接書ける部品
  （Canvas の `html` にあたるもの）も、alpha のリリースでは持たない。

2026-12-02 の会話で、次の方向まで詰めた（ユーザーのレビュー待ち）。

- 保存先は、Canvas の `meeting_canvases` ではなく、新しい `artifacts` と `artifact_pages` にする。`kind` を持たせ、
  スライドの後に別の種類も入れられるようにする。
- 種類は `apiVersion` ではなく `kind` で見分ける。`apiVersion` はキーの意味が変わったときに上げる記法の版で
  （slides/v1 の slides-pages-035）、種類の判定に使うと版を上げた時点で崩れる。
- tool は種類ごとに分ける。1 つの tool に 2 つの記法を載せると説明文が長くなり、AI がページの型と Canvas のブロックを取り違える。
  保存、操作の適用（1 transaction、`after`・`before` での場所の指定）、通知の作りは Canvas に揃える。
- `body` のカラムは 1 つにして、中身の形は `kind` で決める。SQLite に JSON の型はなく、JSON も Markdown も TEXT に入る。
  カラムを分けると、片方だけが NULL でないことを守る制約が増える。
- 画像はファイルに置き、ページには参照だけを書く。データ URL は使わない。
- 定義（ページの JSON）はファイルにせず、DB を正本にする。理由は「定義をファイルにしない理由」を参照。

## 記法（`slides/v1` との互換）

desk-tools のページのファイルから `apiVersion` と `kind` を外したものを 1 ページの本文とする。逆に、本文に `apiVersion` と `kind` を付ければ、
desk-tools のページのファイルに戻る。ページの ID は本文の外（`artifact_pages.id`）に持つ。

- **書けるもの:** `slides/v1` のページの型（`page`・`cover`・`divider`・`slide`）と、すべての部品とキーをそのまま受け付ける。
  大きさと位置（`size`・`w`・`h`・`x`・`y`・`gap` など）とテーマの色の名前（`fill`・`color`・`line`）も含む。
  `raw` は、schema にあっても場所を付けて拒否する。Canvas の `tone`、格子のセル（`col`・`row`）、`html` は受け付けない。
- **デッキの属性:** デッキのファイルの `name` は `artifacts.title` に、`theme` と `authorNotes` は `artifacts.header`（JSON）に持つ。
  `pages` は `artifact_pages` の並びで表すので、`header` には持たない。
- **検証:** desk-tools が出す JSON Schema（`build_slides.py schema`、約 68 KB）を同梱し、Swift で検証する。同梱した schema が使う
  キーワードを全部実装する。2026-12-02 に生成した schema では、検証のキーワードが `type`・`properties`・`required`・
  `additionalProperties`・`items`・`prefixItems`・`minItems`・`maxItems`・`uniqueItems`・`minLength`・`pattern`・`enum`・`const`・
  `minimum`・`maximum`・`exclusiveMinimum`・`$ref`・`allOf`・`anyOf`・`oneOf`、注記が `$schema`・`$id`・`$defs`・`title`・`description`
  である。検証器のテストは同梱した schema を走査し、このどちらにもないキーワードがあれば失敗する（schema を作り直して新しいキーワードが
  入ったとき、黙って検証を抜かさないため）。
- **schema の外の検証:** schema が許しても desk-tools の build が止まる構造の規則を、同じ意味で写す。書き出したデッキが組めなくなるからである。
  desk-tools の「止まるもの」（`build-slides/pages.md` の slides-pages-034）のうち、ページの中で決まるものが対象になる。
  - 部品の `id` の重複と、矢印の端の `id` がないこと。端の `id` はページ全体で引く（別の `frame` の部品も結べる）。
  - `frame` の外での `x`・`y`、`frame` の外に出る部品と矢印の端。
  - 表の行が列の数と合わないこと（`colspan`・`rowspan` の数え違い）と、表にない行・列への `fills`。
  - 高さの分からない画像（URL の画像）に `h` がないこと。
  - 箇条書きの段落と普通の段落が混ざった文字、塗った箱の中に文字だけを重ねること。
  - `"valign": "middle"` の `row` が、ページの本文の最後でないこと。
  一覧の正しさは、適合の見本で確かめる。desk-tools を実行して受け付けるページと止まるページを集め、desk-tools の判定と一緒に同梱する。
  Dahlia の検証は、その判定と一致しなければならない（`raw` を書いたページは、desk-tools が受け付けても Dahlia は拒否するので見本に入れない）。
  見本は schema と同じ desk-tools の版から作る。見た目の lint と build の警告は写さない。
- **版:** 同梱した schema は、生成した desk-tools の版（commit）を記録する。desk-tools に足されたキーは、schema を作り直すまで
  Dahlia が「知らないキー」として拒否する（desk-tools の古い plugin が新しいキーで止まるのと同じ）。
- **画像の `src`:** Dahlia の画像は、`files` の ID の TypeID（`file_<…>`）をそのまま書く。パスの形（`img/<…>.webp`）にはしない。
  Dahlia はスライドを HTML で描くので、画像はすべて WebP にする（スクリーンショットと同じ）。desk-tools が読めるローカルの画像は
  PNG・JPEG・GIF・SVG で、Google Slides の API も WebP を読めないので、desk-tools へ書き出すときは画像を変換し、`src` もそのとき
  相対パスに書き換える。どうせ書き換えるので、本文をパスの形にしておく利点はない。変換は、同じ定義を Google Slides に出す実装を
  考えるときに決める（「後回しにしたこと」）。URL と `asset:<path>`（desk-tools 同梱の画像）は
  受け付けて保存するが、Dahlia の表示では読み込まない（ネットからは読まず、desk-tools の画像は同梱しない）。書ける値と判定の順は
  「画像」の「`src` の判定」にまとめる。
- **ページへのリンク:** 文字のリンク先 `#page_<…>` は、ページの TypeID で指す。desk-tools ではページのファイル名（`page_<…>.json`）を指す
  書き方になり、並べ替えても壊れない。Dahlia の表示では、そのページへ送る。
- **部品の `id`:** 矢印の端などに使う部品の `id`（`frame` の中の `a`・`b` など）は、ページの中の名前で、DB の ID ではない。
  desk-tools と同じく、AI が自由に付ける。

## ID

- `artifacts.id` と `artifact_pages.id` は UUIDv7 で、Dahlia が発行する。AI は ID を作らない。
- MCP と画面では TypeID で見せる。既存の `TypeID.Kind`（`ws`・`mtg`・`file`・`att` など）に、artifact（案: `art`）とページ（案: `page`）を足す。
  変換は MCP の境界（`PublicIDWire`）で、ほかの ID と同じく行う。
- ページの本文の中に書く ID（画像の `src` の `file_<…>`、リンクの `#page_<…>`）は、TypeID のまま保存する。本文は AI が読み書きする文書で、
  リンクは文字の中にあるので、読み書きのたびに本文を走査して UUID と変換するより簡単である。DB の列は UUID で持つ。
- deep link も TypeID にする（`dahlia://artifacts/art_<…>`。会議の deep link が `mtg_…` を受け付けるのと同じ）。

## テーブル

```
artifacts
  id           UUID PK            -- UUIDv7。見せるときは art_<…>
  workspace_id UUID NOT NULL → workspaces ON DELETE CASCADE
  kind         TEXT NOT NULL      -- 'slides'
  apiVersion   TEXT NOT NULL      -- 'slides/v1'
  title        TEXT NOT NULL      -- デッキの name
  header       TEXT NOT NULL      -- 種類ごとの属性の JSON。slides では theme と authorNotes
  revision     INTEGER NOT NULL   -- 操作を 1 回適用するたびに上げる。MCP の応答で返す
  createdAt, updatedAt

artifact_pages
  id           UUID PK            -- UUIDv7。見せるときは page_<…>
  artifactId   UUID NOT NULL → artifacts ON DELETE CASCADE
  position     INTEGER NOT NULL   -- 表示の順。0 から詰める
  body         TEXT NOT NULL      -- ページ 1 枚の JSON（apiVersion と kind を除いた slides/v1 のページ）
  revision     INTEGER NOT NULL   -- 中身が変わったときだけ上げる
  updatedAt
  INDEX (artifactId, position)

meeting_artifacts                 -- 会議からの紐づけ。どちらを消しても紐づけだけが消える。同じ Workspace の会議だけ
  meetingId    UUID NOT NULL → meetings  ON DELETE CASCADE
  artifactId   UUID NOT NULL → artifacts ON DELETE CASCADE
  createdAt
  PRIMARY KEY (meetingId, artifactId)
  INDEX (artifactId)
```

- Project とアカウントの列は持たない。会議の削除と、Project の削除による会議の cascade では、`meeting_artifacts` の行だけが消える。
  Workspace を消すと、中の artifact も消える。それ以外で artifact を消すのは利用者だけである。
- 画像は `files` の行を本文から指すだけで、外部キーを持たない。`files` の行を消したり ID を差し替えたりする処理は、ページの本文の参照も
  見なければならない。今 `files` の行を消すのは、Workspace の削除と、スクリーンショットの形式変換（`meeting_attachments` が指す
  `source = screenshot` の行だけ）である。artifact の画像は `source = upload` で入れるので、形式変換の対象にならない（「画像」を参照）。

### バックアップと復元

Workspace のバックアップと復元に含める。後回しにはできない。上書き復元は、既存の Workspace の行を消してからコピーし直す
（`WorkspaceBackupTransfer.removeWorkspaceContent` と `copy`）ので、バックアップに含めないと、上書き復元のたびにその Workspace の
artifact が cascade で消え、上書き前の安全 backup にも残らない。

- `WorkspaceBackupTransfer` の明示した表に、`artifacts`（Workspace の表）と、`artifact_pages`・`meeting_artifacts` を足す。
  参照の対応に `artifactId` → `artifacts` を足す。画像の原本は、Workspace の `files` として今どおり全部入る。
- 別の Workspace として復元するときは、ページの本文の画像の `src`（`file_<…>`）とリンクの `#page_<…>` も、新しい `files` とページの ID の TypeID に
  書き換える。要約の中のスクリーンショットの参照を書き換えているのと同じやり方にする。

### ページの ID と書き出しのファイル名

- ページの ID は Dahlia が発行する UUIDv7 だけで、AI が付ける名前（`p1` など）や `pageKey` は持たない。
- desk-tools へ書き出すときは、ページの TypeID をファイル名にする（`page_<…>.json`）。並び順は `deck.json` の `pages` だけで表す。
  desk-tools のページへのリンクはファイル名を指すので、本文のリンク `#page_<…>` は書き換えずにそのまま組める。
- TypeID は小文字の英数字と `_` だけなので、大文字・小文字の違いや `deck.json` との衝突は起きない。

### 並び順は `artifact_pages.position` に持つ

並び順の持ち方は 2 通りある。

| | A：`artifact_pages.position`（推奨） | B：`artifacts` に id の配列（`pageOrder`）を持つ |
| --- | --- | --- |
| 整合 | 並び順は行そのものにあり、ずれようがない | 配列と行が食い違いうる（行のない id、配列にない行）。コードで守ることになる |
| 挿入 | 後ろのページの `position` を同じ transaction で振り直す。200 ページまでならすぐ終わる | 配列を書き直す 1 行で済む |
| 並べ替え | 動いたページの間の行を振り直す | 配列だけを書き直す |
| N ページ目を読む | `ORDER BY position LIMIT 1 OFFSET N` で読める | 配列を読んでから、id で引く |

A にする。B は並び順を 2 か所に持つので、両者を揃えるコードが要る。A の振り直しで重いのは行数だけで、上限が 200 ページなら問題にならない。

- `position` の振り直しでは、ページの `revision` を上げない。並び順が変わったことは `artifacts.revision` で分かるので、
  表示側はページを描き直さず、順番だけを入れ替える。
- `position` には UNIQUE を付けない。振り直しの途中で一時的に重なり、更新の順序に気を使うことになるためである。
  並び順は transaction の中で詰めて保ち、読むときは `ORDER BY position, id` にする（UUIDv7 は作った順に並ぶ）。
- `position` は表示の順番にだけ使い、AI には識別子として渡さない。挿入のたびに変わるからである。AI は `after` と `before` に
  ページの TypeID を書いて場所を指定する。

## 画像

画像は artifact と同じ Workspace の `files` に置き、ページの本文の `src` に `file_<…>` を書いて指す。結ぶ表は持たない。
ページに書くのは、AI が指定したパスではなく、この参照である。

- AI は未信頼の発話に誘導されることがある。パスをそのまま描画したり書き出したりすると、任意のファイルを読み込み、
  Google Slides への書き出しのときに外へ送る経路になる。CSP が止めるのはネットワークからの読み込みだけで、書き出しは止めない。
- 別の Mac へ移すと、絶対パスは切れる。

### `src` の判定

`image` の `src` と、`card`・`list` の項目の `image`（同じ書き方の印）を、上から順に判定する。

| 値 | 扱い |
| --- | --- |
| `file_<…>` で、同じ Workspace の `files` にある WebP の `upload` の行 | そのまま保つ。取り込み直さない（`get` で受け取ったページを直して書き戻すとき。同じ Workspace のほかの artifact の画像も使える） |
| `file_<…>` で、上に当たらない | 拒否する（ほかの Workspace の画像、スクリーンショットの行の `file_` を直接書いたものも含む） |
| `http://`・`https://` の URL、`asset:<path>` | そのまま保存する。Dahlia の表示では描かない |
| `att_…` | 下の「取り込める画像」の 2 として取り込む |
| 絶対パス | 下の「取り込める画像」の 1 として取り込む。範囲の外は拒否する |
| それ以外（相対パス、ほかの scheme） | 拒否する |

### 取り込める画像

helper（`dahlia-mcp`）はチャットの sandbox（Seatbelt）の外で動くので、helper が読めるファイルは、チャットが読めるファイルより広い。
WebP に書き直しても画素に写った内容は残るので、書き直しは読み取りの制限の代わりにならない。取り込めるのは次の 2 つだけにする。

1. **sandbox の一時フォルダ（`<一時フォルダ>/dahlia-chat`。sandbox の中の `TMPDIR` と `HOME`）の下のファイル。** ここへ書けるのは
   sandbox の中の操作だけで、ほかの場所のファイルをここへ写すときに、sandbox がその読み取りを許すかを判定する。作業フォルダや、
   セキュリティ設定で許可したフォルダにある画像は、AI が一時フォルダへ写してから渡す。helper はパスの symlink を解決した実体で判定し、
   一時フォルダの外を指すものは拒否する。
2. **同じ Workspace の会議のスクリーンショットの ID（`att_…`）。** ほかの Workspace のものは拒否する。

手順:

1. AI は `src` に、上のどちらかを書く。
2. helper は、画像として読めるかと大きさの上限を確かめ、WebP に書き直して、artifact の Workspace の `files` に新しい行（`source` は `upload`、
   ID は UUIDv7）として入れる。スクリーンショットも、形式によらず同じく新しい行に写す。`src` を `file_<…>` に書き換えてから保存する。
   書き直すので、EXIF や位置情報は残らない。範囲の外のパスや、画像として読めないファイルは、場所を付けて拒否する。応答と `get` は書き換えた `src` を返す。
3. スクリーンショットの行を直接指さずに写すのは、スクリーンショットの形式変換（`ScreenshotContentProvider+LocalConversion.swift`）が、
   古い形式（旧バックアップから戻した PNG など）や大きすぎる画像を WebP に変換するときに、新しい `files` の行を作って古い行を消すからである。
   直接指すと、変換の後に本文の `src` が消えた行を指す。`upload` の行は変換の対象にならない。写した分だけ容量は増える。
4. `files` の行と本体は、ページから画像を外しても、artifact を消しても消さない（スクリーンショットの扱いと同じ）。
5. 描画では `WKURLSchemeHandler` が `file_<…>` の画像を、その artifact の Workspace の `files` から返す。チャットの
   `dahlia-chat://image/<id>`（`ChatWebSurface.Resources`）と同じやり方にする。CSP の `img-src` にこの scheme を足す。外部からの読み込みは今どおり止める。

## 定義をファイルにしない理由

画像をファイルに置くのは、大きさのためである（BLOB にすると DB、WAL、バックアップが膨らむ）。ページの定義は小さく、
transaction の中で検証しながら書き換えるデータなので、DB に向いている。

- 検証: MCP の tool が書き込みのときに拒否し、AI に場所付きのエラーを返す。ファイルにすると、エージェントがファイルを
  直接書けるので検証を通らず、壊れたファイルを描画側で扱うことになる。
- 原子性: 複数の操作を 1 transaction で、全部適用するか何も適用しない。ファイルでは、途中で失敗すると半端な状態が残る。
- 通知: Canvas と同じ通知の仕組み（Darwin の通知）が使える。ファイルにすると FSEvents での監視を新しく作る。
- 削除とバックアップ: 紐づけは会議の削除に、artifact は Workspace の削除に cascade で従い、Workspace のバックアップに乗る。
- Dahlia の原則: DB を正本にして、ディレクトリは書き出し先として派生させる（用語集の Project の項）。

ファイルの形が要るのは、desk-tools で Google Slides を組むときである。そのときに `deck.json`、`page_<…>.json`、変換した画像を書き出す。

## tool

| tool | 動作 |
| --- | --- |
| `list_slides` | artifact を Workspace ごとに更新の新しい順に返す（id、題、ページ数、紐づいた会議、更新日時。既定 50 件、上限 100。cursor は持たない）。`meeting_id` を渡すと、その会議に紐づいたものだけを返す |
| `get_slides` | `artifact_id` の題、`header`、`revision`、ページの `id` の並び、紐づいた会議を返す。`page_ids` を渡したページの本文だけを返す |
| `update_slides` | 操作を順に適用する。`--write` のときだけ公開する |

- `update_slides` は `artifact_id` を省くと新しい artifact を作り、その id を返す。作るときは `workspace_id` か `meeting_id` が要る。
  `meeting_id` を添えると、その会議の Workspace に作って紐づける。両方を書いて Workspace が食い違えば拒否する。既定の Workspace は持たない。
- 入れる Workspace は、エージェントが参照している会議などから決める。手がかりがなければ、作る前に利用者に確かめる（tool の説明と同梱 skill に書く）。
  利用者に聞けない無人の run（エージェントのタイマーなど）では作らず、確かめたいことを応答に残す。
- 操作（ページの ID はすべて TypeID）:
  - `{"insert": [ページ, …], "after"|"before": "page_<…>"}`: ページを並べた順に足し、Dahlia が ID を発行する。場所を省くと末尾に足す。
    応答は、操作の順に発行した ID を返す。1 回の呼び出しで足したページを同じ呼び出しの中で指すことはできないので、新しいページへの
    リンクや場所の指定は、次の呼び出しで書く（そのあいだのリンクの不足は `broken_links` で分かる）。
  - `{"update": {"id": "page_<…>", …ページ}, "after"|"before": "page_<…>"}`: 本文を丸ごと置き換える。場所を書けば動かす。ない ID は拒否する。
  - `{"move": "page_<…>", "after"|"before": "page_<…>"}`: 本文を変えずに動かす。
  - `{"delete": "page_<…>"}`: ない ID は成功にする。
  - `{"title": 文字列}`、`{"header": {"theme": …, "authorNotes": […]}}`（丸ごと置き換える）。
  - `{"link_meeting": "mtg_…"}`、`{"unlink_meeting": "mtg_…"}`。ない会議と、ほかの Workspace の会議を紐づけようとしたときは拒否し、
    紐づいていない会議を外すのは成功にする。
  1 回の呼び出しは 1 transaction で、50 操作まで（`insert` の 1 ページを 1 操作と数える）。
- Workspace は、既存の tool と同じく MCP の範囲（`workspaceScope`・`list_workspaces` に出る Workspace）の中で解決する。
  `update_slides` は書き込みの経路（`workspaceWrite`）を通し、`artifact_id` か `meeting_id` から Workspace を引き、新しく作るときだけ
  `workspace_id` を受け取る。`list_slides`・`get_slides` は読み取りの経路を通す（書き込みの経路は書き込みの権限を求めるので、
  読み取り専用の MCP で使えなくなる）。`get_slides` は `artifact_id` から、`get_meeting_canvas` が `meeting_id` から引くのと同じく Workspace を引く。
- ページへのリンクの先がないとき（まだ書いていないページ、消したページ）は拒否せず、応答の `broken_links`（リンク元のページと先の `id`）で知らせる。
  ページは何回かに分けて書くので、書く途中ではリンク先がまだないことがある。desk-tools は組むときにリンク先がなければ止まる。
- AI は artifact そのものを消せない。消すのは利用者だけで、AI は `list_slides` に出なくなったことで削除に気づく。
- 1 ページの上限を決める（案: 64 KiB。根拠はまだない）。1 デッキに 200 ページまで。
- 通常のチャットとエージェント（`bot`）は、`update_slides` を承認なしで通す。Canvas と同じく、ネイティブの preflight
  （`approvalCheck`：このプロセスが現在のセッションを持ち、ターンが停止されていない）は省かない。取り込み（`intake`）は書けない。
  一致は server（`dahlia`）と tool 名の両方で見る。

## 表示

- `slides/v1` の大きさと位置をそのまま使って描く。ページは 13.333 × 7.5 in で、1 in を 72 px として 960 × 540 になる。
  矢印は、別の `frame` にある部品どうしも結ぶ（desk-tools と同じくページ全体で `id` を引く）。
  Canvas の描画（格子のセルと `tone`）とは別に作る。部品の描き方で同じものがあれば、`packages/ui` の Canvas の処理を使う。
- 色は `header.theme` のテーマで描く。desk-tools の組み込みのテーマ（`navy`・`blue`・`white`）の配色を同梱する。会社のテンプレートから
  作ったテーマなど、同梱していない名前は既定のテーマで描き、名前は書き出しのために残す。ライト／ダークには追従しない
  （Google Slides と同じ見た目にする）。
- スライドは Dahlia が HTML で描く。desk-tools で Google Slides に組むと、文字の折り返しなどで見た目が少し変わることがある。
  URL と `asset:` の画像は描かず、そこに枠だけを出す。はみ出しの検出と縮小はしない（縮小すると書き出した Google Slides と大きさが変わる）。
- 1 ページずつ送る（← / →）。ページの一覧は後回しにする。
- まず `artifacts` の行（`title`・`header`・`revision`）とページの `id` と `revision` の並びを読み、表示するページの本文だけを読む。
  描き直すのは、ページの `revision` が変わったページと、`header.theme` が変わったときの表示中の全ページである。テーマはページの本文に
  ないので、変えてもページの `revision` は上げない。
- 会議の詳細には、紐づいたスライドの一覧を出す。選ぶと artifact のページでそのスライドを開く。

## artifact のページ

2026-12-02 にユーザーが、サイドバーではなくメインエリアに出すと決めた。

- Workspace のページを新しく作り、メインエリア左上の Workspace 名から開く。更新の新しい会議・アーティファクト・Project を 5 件ずつ並べ、
  「すべて表示」でアーティファクトのページと Project のページへ進む。
- アーティファクトのページは Project のページと同じ形の一覧（題、ページ数、更新日時、検索）。行を押すと独立ウィンドウで開く。
- 会議のページに「アーティファクト」タブ（⌘6）を足し、その会議に紐づいたものを同じ形で並べる。
- Workspace のページとアーティファクトのページは、`MainWindowLocation` の `workspaceHome`・`artifacts` として Projects の区画に置く
  （履歴、チャットのコンテキスト、本文の切り替えは Project のページと同じ）。
- 削除は行の「…」から、確認のあとで行う。消すとページ、紐づけが消え、元に戻せない。画像は残す。
- 独立ウィンドウと deep link（`dahlia://artifacts/art_<…>`）は、Canvas の独立ウィンドウと同じ作りにする。
- 表示名は「アーティファクト」（英語は Artifacts）。
- 2026-12-02 にユーザーが、アーティファクトをベータ機能とし、設定のトグルが ON のときだけ画面に出すと決めた。出し分けは画面だけで、tool は分けない。

## 触る場所

- `apps/macos/Sources/Dahlia/Database/`: `artifacts`、`artifact_pages`、`meeting_artifacts` の migration と Record。出荷済みの migration は変えない。
- `apps/macos/Sources/DahliaMeetingAccess/`: `MeetingCanvasStore` と並ぶストア、画像の取り込み（`ScreenshotFileStore` の書き方で `files` に入れる）、
  `DahliaMCPServer.swift` の tool（定義、公開の条件、`--write`、読み取りと書き込みそれぞれの経路での Workspace の解決）。
- `apps/macos/Sources/DahliaFoundation/`: 同梱の schema（`Resources/`、生成した desk-tools の版を記録）と、その検証。
  構造の規則の検証と、適合の見本（テスト用。desk-tools の判定付き）。
- `apps/macos/Sources/Dahlia/PiExtension/dahlia.ts`（`canvasTool`）と `PiChatService.swift` の `approvalCheck`: 承認なしで通す tool に `update_slides` を足す。
  Pi の拡張のテスト（`apps/macos/pi-extension-tests`）を足す。
- `apps/macos/Sources/Dahlia/Services/WorkspaceBackupTransfer.swift`: 表と参照の対応の追加、別の Workspace への復元でのページの `src` の書き換え。
  `docs/spec/desktop/database-backup.md` の対象の一覧。
- `MainWindowNavigation.swift`（`workspaceHome`・`artifacts`）、`ContentView.swift`、`ProjectManagementView.swift`、パンくずの Workspace 名: Workspace のページとアーティファクトのページ。`DetailTab` と `ControlPanelView.swift`: 会議の「アーティファクト」タブ。
- deep link の処理（`dahlia://meetings/{meeting_id}/canvas` と同じ場所）: `dahlia://artifacts/art_<…>`。
- 描画: `packages/ui` に `slides/v1` のページを描く処理と、同梱するテーマの配色。
- `Localizable`、同梱 skill（`Skills/`。記法は desk-tools の `pages.md` に揃える）、`docs/spec/desktop/` の仕様、`dahlia-guide/references/`。

## 段階

1. テーブル、ストア、`list_slides`・`get_slides`・`update_slides`、schema による検証、承認なしで通す扱い（画像はまだ受け付けない）、
   バックアップと復元への追加。
2. 表示（`slides/v1` の描画、テーマ、ページ送り、独立ウィンドウと deep link）、Workspace のページ、アーティファクトのページ、会議の「アーティファクト」タブ、削除。
3. 画像の取り込み（スクリーンショットも写す）、scheme handler、別の Workspace への復元での `src` とリンクの書き換え。
4. desk-tools への書き出し（`deck.json`、`page_<…>.json`、画像）。画像の変換と `src` の書き換えは、Google Slides に出す実装を考えるときに決める。

## 完了条件

- desk-tools の見本（`build-slides/samples/json/` の各ページ）を、`apiVersion` と `kind` を外して `insert` すれば、`update_slides` がそのまま受け付ける。
- 書き出したデッキを desk-tools の `build_slides.py lint` に通すと、記法の誤り（「止まる」もの）が出ない。ページを並べ替えてから書き出しても、
  ページへのリンクがすべて元のページを指す。
- `get_slides` で受け取った画像付きのページを、文字だけ直して `update` すると、画像は取り込み直されずにそのまま残る。
- 古い形式のスクリーンショットを取り込んだ後に、スクリーンショットの形式変換が走っても、スライドの画像は表示される。
- テーマだけを変えると、開いているページが新しいテーマで描き直される。
- AI が `update_slides` でページを足し、挿入し、並べ替え、消せる。1 ページの更新で、ほかのページの `revision` と描画が変わらない。
- 1 つの artifact を同じ Workspace の 2 つの会議に紐づけられ、片方の会議を消しても artifact と、もう一方の紐づけが残る。ほかの Workspace の会議は紐づけられない。
- `workspace_id` も `meeting_id` もない新規作成は拒否される。
- Workspace を上書き復元しても、別の Workspace として復元しても、artifact がページ、紐づけ、画像ごと戻る。別の Workspace では `src` が新しい `files` の ID を指す。
- 会議に紐づかない artifact を、artifact のページ（⌃4）から開ける。一覧には選んでいる Workspace の artifact だけが出る。会議の詳細から、紐づいた artifact を開ける。
- 利用者が artifact を消すと、確認のあとで、ページと紐づけ（`meeting_artifacts`）が消える。
- artifact とページの ID は UUIDv7 で、MCP の応答と deep link には TypeID（`art_…`・`page_…`）で出る。別の `frame` の部品を結ぶ矢印は受け付けられ、描かれる。
- 同梱した schema に、検証器が知らないキーワードがあれば、検証器のテストが失敗する。
- 適合の見本のどのページでも、Dahlia の検証が desk-tools と同じ判定（受け付けるか止まるか）になる。`raw` は拒否される。
- 一時フォルダの外のパスと、外を指す symlink の画像は拒否される。元の会議を消しても、スクリーンショットから取り込んだ画像は表示される。
- `swift build`、対象のテスト、`CI=true ./scripts/lint.sh`、Pi の拡張のテストが通る。

## 後回しにしたこと

- **Google Slides 向けの画像の変換:** 2026-12-02 にユーザーが、Dahlia の画像はすべて WebP にし、変換は同じ定義を Google Slides に出す
  実装を考えるときに決めると決めた。それまでは、書き出したデッキの画像を desk-tools では組めない。

- **使われなくなった取り込みの画像:** artifact を消したり、ページから画像を外したりしても、`files` の行と本体は残る。
  今のスクリーンショットも会議を消して残るので、同じ扱いにした。容量が問題になったら、どこからも参照されない `upload` の `files` を消す。
- **Canvas を `slides/v1` に寄せること:** 2026-12-02 にユーザーが、後で Canvas の側を寄せると決めた。そのときに、`meeting_canvases` を
  `artifacts` に移すか（Canvas は会議に属し 1 会議に 1 つなので、所有の形が違う）も決める。移すなら、出荷済みのデータを新しい migration で写す。

## 未解決事項

1. **artifact のページから新しく作る入口。** 案は持たない（作るのはチャットから AI に頼む）。持つなら、Canvas の「キャンバスを作成」と同じく、
   右サイドパネルに新しいチャットを開いて依頼する。ページとタブの表示名（「スライド」か、種類をまとめた名前か）も決める。
2. **tool の説明に載せる記法の量。** Canvas は記法を tool の説明文と入力 schema に載せている。`slides/v1` の schema は約 68 KB あり、
   そのまま載せると毎ターンの入力が大きい。案は、説明文には部品の一覧と主なキーだけを載せ、全体は同梱 skill と、誤りの応答
   （場所と期待する形）で伝えること。
3. **schema・テーマ・適合の見本の同梱。** desk-tools（mats16/ai-desktools、MIT）から生成した schema、組み込みのテーマの配色、
   適合の見本を同梱してよいか。依存の追加にあたるかを確認する。同梱するなら、作り直す手順（desk-tools の版を指定して schema と見本の判定を
   生成する script）を `apps/macos/scripts/` に置く。
4. **ライブの更新。** 録音中の run にスライドを書かせるか。案は書かせない（録音中は Canvas、スライドは依頼して作る）。
5. **docs（Markdown）。** スキーマには入るが、Documents（Yjs）とは別に文書の置き場所を持つことになる。会議の Notes はすでに Document である。
   docs を入れる前に、Documents にしない理由を決める。
6. **helper の書き込みと一時フォルダ。** `dahlia-mcp` が `files` の原本を書けるかを確かめる（`ScreenshotFileStore` は
   `DahliaMeetingAccess` にあるので、書ける見込みは高い）。エージェント（`bot`）の sandbox でも、一時フォルダが `<一時フォルダ>/dahlia-chat`
   かを確かめる。
7. **TypeID の接頭辞。** 案は artifact が `art`、ページが `page`。既存の `TypeID.Kind` は `mtg`・`att` のような略と `file` のような語が混ざっている。
8. **名前。** `artifacts` は、廃止した Server の Artifact（[Server database 制約](../spec/server/database-and-identity.md#制約)）と同じ名前である。
   Desktop だけのテーブルなので実害はないが、廃止の理由が今回の作りに当てはまらないかを確かめる。
