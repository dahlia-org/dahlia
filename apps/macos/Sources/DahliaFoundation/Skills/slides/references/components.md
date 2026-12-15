# Page types and components

Every page type and component of the kumu 0.8.1 notation (`slides/v1`) that Dahlia accepts, with the keys it takes and a short example. Each example compiles as a page of its own. Images are not drawn yet, so those parts are left out: do not write `image`, `background`, `pageLayout`, `areas`, or image URLs. Icons are Tabler icons only (`tabler:<name>`). `code` takes `code` or `json` only; `src` (reading a file) does not work here.

The allowed values of each key are in the notation that the tool validates against. A refused key is reported with the keys that place accepts. How to choose between components is in [authoring.md](authoring.md).

## Contents

- Keys every component takes
- Page types: `page`, `cover`, `divider`, `blank`
- Text: `text`, `tag`
- Cards and numbers: `card`, `stat`
- Lists and marks: `list`, `num`, `icon`
- Tables and code: `table`, `code`
- Charts and schedules: `bars`, `gantt`
- Layout: `row`, `stack`, `grid`, `frame`
- Diagrams: `flow`, `box`, `arrow`

## Keys every component takes

- `id`: a name that `arrow` `from`/`to` point at.
- `w`: width in inches. Usually leave it out; components size themselves. Inside a `frame`, write `w` except on `num` (its size comes from `size`). `tag` also takes `"fit"` (as wide as its text).
- `h`: height in inches. Never on `row`, `stack`, `grid`, `gantt`, `list`, `flow`, `num`, `arrow`; required on `frame`.
- `x`, `y`: position in inches from the top left of the enclosing `frame`. Only inside a `frame`.

Units: text sizes and line widths are in pt (`fontSize`, `titleFontSize`, `paragraphSpacing`, `borderWidth`, `lineWidth`); lengths are in inches (`w`, `h`, `x`, `y`, `gap`, `padding`, `itemPitch`, `offset`, `depth`); `lineSpacing` is a percentage (100 is single spacing). Color keys take a role name (`backgroundColor`, `color`, `borderColor`, `markFill`, `markColor`).

## Page types

### `page`

A body page: kicker, title, lead, body, takeaway band, citation. `type` may be left out. Most body pages are this kind.

```json
{"kicker": "効果", "title": "集計を待つ時間が半分になった", "lead": "4 月と 7 月の月の平均を比べた",
 "body": [{"type": "stat", "value": "52", "unit": "%", "caption": "待ち時間の削減"}],
 "takeaway": {"text": "人の手を通るのは、最後の確かめだけ", "subtitle": "夜間の呼び出しもなくなった"},
 "citation": "出典: [運用記録](https://example.com/ops)"}
```

Keys: `title` (required), `kicker`, `lead`, `body`, `takeaway` (string or `{"text", "subtitle"}`), `citation`, `speakerNotes`, `authorNotes`.

### `cover`

The first page.

```json
{"type": "cover", "kicker": "社内勉強会", "title": "データ基盤の\n見直し", "subtitle": "取り込みから集計までを 1 つにする", "speaker": {"name": "データ基盤チーム"}}
```

Keys: `title` (required; `\n` breaks the line, put it between phrases), `kicker`, `subtitle`, `speaker` (object), `speakerNotes`, `authorNotes`.

### `divider`

A chapter divider.

```json
{"type": "divider", "num": "01", "title": "部品と並べ方", "subtitle": "文字・カード・数字・表・図"}
```

Keys: `num` (required, a string such as `"01"`), `title` (required), `subtitle`, `speakerNotes`, `authorNotes`.

### `blank`

A free page without a title, for a full-page diagram or statement.

```json
{"type": "blank", "backgroundColor": "INVERSE", "footer": false,
 "body": [{"type": "text", "text": "{28:**濃い地の型のないページ**}"}]}
```

Keys: `backgroundColor` (ground color), `footer` (`false` drops the footer and page number), `body`, `citation`, `speakerNotes`, `authorNotes`. On a dark `backgroundColor`, text without a fill turns white on its own.

## Text

### `text`

Paragraphs, bullets and boxed text.

```json
{"type": "text", "text": "- 型をそろえる\n- 重複を外す", "backgroundColor": "PANEL", "padding": 0.2}
{"type": "text", "text": "**定着**", "shape": "chevron", "backgroundColor": "INVERSE", "align": "center"}
```

Keys: `text` (required, markup), `fontSize` (pt), `color`, `bold`, `align` (`left`/`center`/`right`), `valign` (`top`/`middle`/`bottom`), `mono`, `lineSpacing` (%), `paragraphSpacing` (pt between paragraphs), `backgroundColor`, `borderColor`, `dash`, `borderWidth` (pt), `padding` (in), `shape` (`rectangle`, `round-rectangle`, `ellipse`, `chevron`, `home-plate`, `folded-corner`, `can`, `pill`; a box with a fill is `round-rectangle` when left out).

Markup works in `text`, table cells, `citation` and list item text (titles and `takeaway` are plain strings): `**bold**`, `***accent bold***`, `{32:text}` (32pt), `[name](https://…)`, a Markdown link with target `#page_<id>` (another page by its id), `<br>` (break inside a paragraph), `\n` (new paragraph; paragraphs all starting with `- ` become bullets).

### `tag`

A small tag or pill: release stage, a command name, a node in a diagram.

```json
{"type": "tag", "text": "GA", "w": "fit", "backgroundColor": "STAGE_GA"}
```

Keys: `text` (required), `fontSize`, `color`, `bold`, `align`, `mono`, `padding`, `backgroundColor`, `shape` (`round-rectangle` default, `rectangle`, `pill`).

## Cards and numbers

### `card`

A heading with text, optionally led by a number. The default building block.

```json
{"type": "card", "num": 1, "title": "取り込む", "text": "届いたままの形で残す"}
{"type": "card", "num": 2, "title": "整える", "text": "- 型をそろえる\n- 重複を外す"}
{"type": "card", "icon": "tabler:database", "title": "ためる", "text": "毎晩の取り込みを残す"}
{"type": "card", "title": "今", "backgroundColor": "CARD", "itemPitch": 0.5,
 "items": [{"title": "取り込み", "text": "手で回す"}, {"title": "確かめ", "text": "目で見る"}]}
{"type": "card", "title": "地の色で区切ったカード", "text": "左の帯は内側に描く", "accentBar": {"side": "left", "color": "ACCENT"}}
```

Keys: `title`, `text` (markup), `items` (`[{"title", "text"}, …]` instead of `text`), `backgroundColor`, `borderColor`, `itemPitch` (in from the top of one of the `items` to the next; needs `items` with plain text and a light fill such as `CARD` or `PANEL`; it is not the `gap` between components), `fontSize` (body pt, default 11), `titleFontSize` (pt), `num` (a string or an integer), `icon` (a Tabler icon instead of a number), `numShape` (`ellipse`/`round-rectangle`, for the number), `align` (`left`/`center`), `valign` (`top`/`middle`), `shape` (`round-rectangle` default, `rectangle`, `pill`), `accentBar` (`{"side": "left" or "top", "color": role}`, a bar inside that side; the card becomes `rectangle`).

Cards side by side keep the same size; set `fontSize`/`titleFontSize` on all of them. `align` and `valign` work on cards with a `num` or a dark fill such as `INVERSE`. Do not combine `align: "center"` and `valign: "middle"`.

### `stat`

One big number with its unit and what it counts.

```json
{"type": "row", "items": [
  {"type": "stat", "value": "40", "unit": "%", "caption": "減った作業の時間"},
  {"type": "stat", "value": "3", "unit": "部署", "caption": "使っている部署", "backgroundColor": "PANEL"}]}
```

Keys: `value` (required, a string or a number), `unit` (half the size of the number), `caption` (what it counts), `subtitle` (small text under the caption), `fontSize` (pt of the number), `color`, `backgroundColor`, `borderColor`, `align` (`left`/`center`).

## Lists and marks

### `list`

A vertical list led by numbers.

```json
{"type": "list", "items": ["利用者数を数える", {"title": "見出しのある項目", "text": "本文は灰色の補足になる"}, {"num": "3", "text": "番号を付けた項目"}]}
{"type": "list", "icon": "tabler:circle-check", "items": ["同じアイコンは list に 1 回だけ書く", {"icon": "tabler:alert-triangle", "text": "項目ごとにも替えられる"}]}
```

Keys: `items` (required; markup strings or `{"text", "title", "num", "icon"}`), `icon` (one Tabler icon for every item instead of numbers), `start` (first number, default 1), `digits` (zero-pad, `2` gives `09`), `size` (`xsmall`/`small`/`medium`/`large`), `shape` (`ellipse`/`round-rectangle`), `gap` (in), `markColor` (number color), `markFill` (number circle color, default `ACCENT`).

### `num`

A number mark on its own, for marking places in a diagram or a step.

```json
{"type": "num", "num": "01", "size": "large", "shape": "round-rectangle"}
```

Keys: `num` (required), `size` (`xsmall` legend of arrow numbers, `small` mark in a diagram, `medium` default, `large`), `backgroundColor`, `shape` (`ellipse`/`round-rectangle`).

### `icon`

A Tabler icon on its own, for a diagram or a mark beside text.

```json
{"type": "icon", "icon": "tabler:cloud", "size": 0.4, "color": "ACCENT"}
```

Keys: `icon` (required, `tabler:<name>`), `size` (in), `color`.

## Tables and code

### `table`

A comparison table.

```json
{"type": "table", "columnRatios": [1, 2, 2], "headerColumn": true,
 "rows": [["", "今", "これから"],
          ["取り込み", "手で回す", {"text": "**毎朝の定時に回す**", "backgroundColor": "ACCENT_SOFT"}],
          ["確かめ", {"text": "目で見る。ページの画像で確かめる", "colspan": 2}]]}
```

Keys: `rows` (required; cells are markup strings or `{"text", "colspan", "rowspan", "backgroundColor", "color", "align", "valign"}`; leave out the cells a span covers, as in HTML), `columnRatios` (column ratios), `headerRows` (how many top rows are headers; `0` for none, default 1), `headerColumn` (column 1 as a header, default `true`), `zebra`, `columnAlign` (per column, `["left", "right", …]`), `valign` (`top`/`middle`/`bottom`), `borders` (`rows` default, `grid`, `none`), `monoColumns` (1-based), `fontSize`, `rowHeight` (in, one value or one per row), `fills` (`[[row, col, color], …]`, `"all"` for a whole row or column; the header row is row 1, the first column is column 1).

### `code`

Code or a terminal session. Write the code inline, or give a JSON value to show.

```json
{"type": "code", "code": "SELECT region, SUM(amount)\nFROM sales\nGROUP BY region", "highlightLines": [2]}
{"type": "code", "title": "ターミナル", "code": "$ npm test\n3 passed"}
{"type": "code", "json": {"type": "row", "arrows": true, "items": [{"type": "card", "text": "- 型をそろえる"}]}}
```

Keys: exactly one of `code` (the code as is, no markup) or `json` (any JSON value, shown with 2-space indent); `highlightLines` (1-based lines in accent bold), `fontSize`, `title` (draws a terminal window; lines starting with `$ ` are commands, others output).

## Charts and schedules

### `bars`

Bar charts. Vertical for time, `horizontal` for rankings and long names.

```json
{"type": "bars", "items": [{"name": "2024", "value": 180}, {"name": "2025", "value": 120}, {"name": "2026", "value": 60, "highlight": true}], "unit": "分"}
{"type": "bars", "series": ["前年", "計画", "実績"], "unit": "千ドル",
 "items": [{"name": "Q1", "values": [237.9, 252.5, 258.1]}, {"name": "Q2", "values": [281.7, 289.4, 297.6]}]}
{"type": "bars", "horizontal": true, "max": 100, "unit": "%",
 "items": [{"name": "取り込み", "value": 92}, {"name": "整形", "value": 74, "tentative": true}, {"name": "集計", "value": 38}]}
```

Keys: `items` (required; each `{"name", "value"}`, or `{"name", "values": [number per series]}` with `series`; an item may add `"highlight": true` (the rest turn gray) or `"tentative": true` (an estimate, drawn dashed; with `series`, a list of 1-based series numbers marks only those)), `unit` (after each number), `caption` (what the numbers are; leave out when the title says it), `max` (top of the scale, `100` for percentages), `ticks` (`true` draws the scale lines and numbers), `horizontal`, `lineChart` (`{"values", "unit", "caption"}`, a line on its own scale above the bars, vertical bars only), `threshold` (`{"value", "label"}`, a target line on the bar scale), `series` (2–4 names; not with an item's `highlight`, `lineChart`, or `horizontal`), `stacked` (stack the series instead of placing them side by side).

### `gantt`

A schedule by month or quarter.

```json
{"type": "gantt", "periods": ["10 月", "11 月", "12 月", "1 月"], "today": 2.5,
 "rows": [{"name": "データ基盤", "bars": [{"from": 1, "to": 2, "text": "設計", "status": "done"}, {"from": 3, "to": 3, "text": "移行", "status": "critical"}], "note": "権限は 11 月に決める"},
          {"name": "使い始め", "marks": [{"at": 4, "text": "開始"}]}]}
```

Keys: `periods` (required, column names), `rows` (required; each `{"name", "bars", "marks", "note"}`), `today` (position of today's line; `1` is the left edge of column 1, `1.5` its middle). Bars: `from`, `to` (columns, required; `to` includes the whole final period), `text`, `status` (`plan` default, `tbd`, `done`, `critical`). Marks: `at`, `text` (both required).

## Layout

### `row`

Components side by side. `arrows: true` puts arrows between them (steps); `itemRatios` sets the ratios; `valign: "middle"` centers the last row in the space left below it.

```json
{"type": "row", "arrows": true, "itemRatios": [1, 1, 2], "items": [{"type": "card", "title": "1"}, {"type": "card", "title": "2"}, {"type": "card", "title": "3"}]}
```

Keys: `items` (required), `gap` (in), `itemRatios`, `arrows`, `valign` (`top`/`middle`).

### `stack`

Components top to bottom. Keys: `items` (required), `gap` (in).

```json
{"type": "stack", "gap": 0.2, "items": [{"type": "text", "text": "上の段", "backgroundColor": "PANEL"}, {"type": "text", "text": "下の段", "backgroundColor": "PANEL"}]}
```

### `grid`

Components in `columns` columns, wrapping to new rows. Keys: `items` (required), `columns` (required), `gap` (in).

```json
{"type": "grid", "columns": 2, "gap": 0.2, "items": [
  {"type": "card", "title": "左上"}, {"type": "card", "title": "右上"},
  {"type": "card", "title": "左下"}, {"type": "card", "title": "右下"}]}
```

### `frame`

Components placed by `x`/`y` for diagrams that `row`, `stack` and `grid` cannot express. Only inside a frame: `box`, `tag`, and `arrow`, which connects the `id`s of the components in the frame.

```json
{"type": "frame", "h": 2.4, "items": [
  {"type": "box", "x": 0, "y": 0, "w": 3, "h": 2.4, "backgroundColor": "PANEL"},
  {"type": "tag", "id": "db", "text": "業務のデータベース", "x": 0.4, "y": 0.9, "w": 2.2, "h": 0.6, "backgroundColor": "CARD"},
  {"type": "tag", "id": "lake", "text": "データレイク", "x": 4.6, "y": 0.9, "w": 2.2, "h": 0.6, "backgroundColor": "INVERSE"},
  {"type": "tag", "id": "bi", "text": "画面と報告", "x": 8.6, "y": 0.2, "w": 2.2, "h": 0.6},
  {"type": "tag", "id": "ml", "text": "予測のモデル", "x": 8.6, "y": 1.6, "w": 2.2, "h": 0.6},
  {"type": "arrow", "from": "db", "to": "lake", "label": "毎晩", "color": "ACCENT"},
  {"type": "arrow", "from": "lake", "to": "bi", "route": "bent"},
  {"type": "arrow", "from": "lake", "to": "ml", "route": "bent", "dash": true},
  {"type": "arrow", "from": "bi", "to": "ml", "offset": -0.2, "num": 1, "color": "INVERSE"},
  {"type": "arrow", "from": "db.bottom", "to": "lake.bottom", "label": "前提が変わる", "depth": 0.6}]}
```

Keys: `items` (required), `h` (required). Every child except `arrow` requires `x` and `y`, in inches from the frame's top left. Write `w` too, except on `num`, whose size comes from `size`.

## Diagrams

### `flow`

Boxes and arrows placed without coordinates. Write the boxes (`nodes`) and the arrows between them (`edges`); the columns follow the arrow directions, from left to right. Use it for a flow that branches, merges or loops back. A straight chain is a `row` with `arrows: true`.

```json
{"type": "flow",
 "nodes": [
  {"id": "src", "text": "業務のデータベース<br>毎晩の書き出し"},
  {"id": "k", "text": "データレイク", "backgroundColor": "INVERSE"},
  {"id": "g", "text": "集計", "backgroundColor": "ACCENT_SOFT"},
  {"id": "w", "text": "報告", "backgroundColor": "ACCENT_SOFT"}],
 "edges": [
  {"from": "src", "to": "k"},
  {"from": "k", "to": "g"},
  {"from": "k", "to": "w", "label": "毎朝"},
  {"from": "w", "to": "src", "label": "直す"}]}
```

- Each line of a node (lines are split with `<br>`) must fit on one line in its column. Otherwise the page stops with the node's name. Shorten the text, break it with `<br>`, or split the diagram.
- Node ids share the page's id space. `edges` connect only the nodes of their own `flow`; an `arrow` outside the flow can point at a node.
- The layout decides the routes, so `route`, `offset` and `depth` are not accepted here. To choose the sides yourself, write `"id.side"` on both ends (`"w.right"`, `"src.left"`).

Keys: `nodes` (required; each takes `id` and `text` (both required) and `fontSize`, `color`, `bold`, `align`, `mono`, `padding`, `backgroundColor`, `shape` (`rectangle`, `round-rectangle`, `pill`)), `edges` (required; each takes `from` and `to` (both required; a node `id` or `"id.side"`) and `color`, `arrowhead`, `dash`, `lineWidth`, `label`, `labelSide`, `num`).

### `box`

A plain shape: a group outline, a zone behind other parts. Inside a `frame` (see the example there).

Keys: `backgroundColor`, `borderColor`, `dash`, `borderWidth` (pt), `shape` (`rectangle`, `round-rectangle`, `ellipse`, `chevron`, `home-plate`, `folded-corner`, `can`, `pill`).

### `arrow`

A line between two components with an `id`, or between points `[x, y]` in a `frame`. Put arrows in a `frame` (see the example there) or after a `row` whose items have ids.

```json
{"type": "frame", "h": 2.4, "items": [
  {"type": "tag", "id": "plan", "text": "構成案", "x": 0.4, "y": 0.4, "w": 1.8, "h": 0.6},
  {"type": "tag", "id": "back", "text": "前提の確認", "x": 4.4, "y": 0.4, "w": 1.8, "h": 0.6},
  {"type": "arrow", "from": "back.bottom", "to": "plan.bottom", "label": "前提が変わる → 構成案から", "depth": 0.6, "color": "ACCENT"}]}
```

Keys: `from`, `to` (required; `"id"`, `"id.side"` with side `top`/`bottom`/`left`/`right`, or `[x, y]`), `color`, `arrowhead` (default `true`), `dash`, `lineWidth` (pt), `route` (`straight`/`bent`), `label` (markup), `labelSide` (`top`/`bottom`/`left`/`right`), `offset` (shift from the box center in inches, for two lines between the same boxes; the line is then not attached to the boxes), `num` (1–99; a number circle on the line; explain it in a `list` below with `size: "xsmall"` and the same `markFill`), `depth` (in, for U-shaped arrows whose ends are on the same-facing sides).
