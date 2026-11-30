# Diagrams

Boxes joined by arrows: a system architecture, a data flow, a request path, who hands what to whom, or a process with
branches. The notation is that of desk-tools `slides/v1` (`row` with `arrows`, `frame`, `box`, `arrow`, marked cards),
so a diagram written for slides carries over; only placement differs (below). Do not draw these in `html` with `→`
characters: arrows here attach to the boxes and follow the page's colors and text.

## A straight flow: `row` with `arrows`

A flow that neither branches nor merges, up to about 5 steps, is a `row` with `"arrows": true`. Each pair of neighbors
gets an arrow at their vertical middle, and the steps share the width. Mark only the step the page is about.

```json
{"meeting_id": "mtg_...", "operations": [
  {"upsert": {"id": "flow", "type": "row", "arrows": true, "items": [
    {"type": "card", "head": "Salesforce", "text": "商談と契約"},
    {"type": "card", "head": "取り込み", "text": "手作業の CSV を置き換える", "tone": "accent"},
    {"type": "card", "head": "分析基盤", "text": "売上ダッシュボード"}]}}
]}
```

## Anything else: `frame`

Everything a `row` cannot show (branches, enclosures, two tiers, a line back to an earlier step) is a `frame`. Its
`items` are components with an optional `id` (`card`, `label`, `text`, `stat`, `list`, `code`, `table`), `box`
enclosures, and `arrow`s.

- **Placement (the Canvas difference).** slides/v1 places frame items by `x`, `y`, `w`, `h` in inches. The Canvas width
  cannot check positions for overlaps, so its frames place each item on grid cells instead: `col` (1–6) and `row` (1–12), and
  `colspan` / `rowspan` to span. The app sizes the items: columns share the width, every item in a row is as tall as
  the tallest one, and no two items may share a cell. An empty cell stays empty, which is how you leave room or offset a
  branch. The frame is 888 px wide: with 6 columns each is about 118 px (10 characters of Japanese per line), with 4
  about 190 px.
- **Boxes.** A `box` encloses the cells it covers: a cloud region, a VPC, a workspace, a team. Write its heading in
  `head` (a Canvas addition: there is no free position for a separate heading `text`), `dash: true` for something
  external or not decided, and `tone` only when the enclosure itself is the point. Boxes nest (a VPC inside a region)
  or stay apart; a box never cuts through an item or another box. Give a box an `id` only when an arrow points at it.
- **Cards and labels as boxes.** A `card` shows `head` in bold and `text` below. A card takes one mark beside its head:
  `icon` (a Lucide icon, `lucide:<name>`: `lucide:server`, `lucide:database`, `lucide:cloud`), `num` (a number in a
  circle, for steps), or `image` (a `data:image/` URL; the Canvas loads nothing from the network). An icon on each box
  of an architecture lets the reader tell services from storage at a glance; keep one icon per kind of thing.
  `"valign": "middle"` centers a card's content when its row is taller, and `"align": "center"` centers it. A `label`
  is a one-line box with its text centered.

## Arrows

`{"type": "arrow", "from": "a", "to": "b"}` joins two ids in the same frame, as in slides/v1.

- Ends apart in columns join the facing left and right sides; ends in the same column join top and bottom.
- Without `route`, the line is straight, at the middle of where the two boxes overlap; when they do not overlap it runs
  diagonally between the side centers. Put the boxes of a single flow in the same row or column so the line is
  straight.
- `"route": "bent"` bends at right angles from the side centers. Use it for branches and merges: every branch from one
  box `bent`, so they leave from one point.
- To choose the sides, write both ends as `id.top`, `id.right`, `id.bottom`, or `id.left`, and no `route`. Facing sides
  bend twice when the boxes are not aligned; perpendicular sides (`s3.right` to `serving.bottom`) bend once; the same
  side on both ends (`back.top` to `app.top`) draws a U outside both boxes and the boxes enclosing them, for a line
  that returns to an earlier step. Its legs cross the heads of those enclosures, so keep U lines few.
- Two straight arrows between the same boxes (a request and its response) run side by side. Arrows with sides that
  share a side spread along it in the order of where they go.
- `label` names the line in small text above its longest horizontal part, or beside a vertical line. A labeled arrow
  between neighboring columns or rows widens that gap so the label fits; long labels wrap to leave room for the columns. A label displaced away from its arrow has a dotted leader that avoids cards and labels, and a dot on its owning connector. `dash: true` for asynchronous, optional, or
  planned paths; `tone` only for the line the page is about; `"head": false` drops the arrowhead.
- Not in the Canvas: `[x, y]` ends, `offset`, `depth`, `num` on arrows, `label_side`, `weight`, and `color` (use `tone`).
  For numbered steps, put `num` on the cards instead.

## Planning the grid

1. Pick the main path the reader should follow, and put it in one row from left to right (or one column from top to
   bottom). Lines on the main path are then straight.
2. Put what hangs off a step (its storage, its logs, a side service) in the next row, under that step, so its line is a
   short vertical one.
3. Draw the boxes last, around the cells they own. Neighboring boxes need a column or row of their own each; a component
   that belongs to two places goes in neither, and the arrow says how it connects.
4. Check every arrow: a line from column 1 to column 3 in the same row runs through the item in column 2. Route it with
   sides (`a.top` to `c.top` for a U above) or move an item.

Keep a frame to about 12 boxes and 5 columns. Split a bigger system into two frames (overview and detail) rather than
one dense one. Give `tone: accent` to the one item the meeting is about (the new component, the bottleneck, the part
under discussion) and, if needed, to its line; use `caution` or `critical` only for a part at risk or broken.

## Example: a recommended architecture

The main request path runs along row 1; storage and logs hang below the step that uses them; the fallback returns to
the start as a U above the row.

```json
{"meeting_id": "mtg_...", "operations": [
  {"upsert": {"id": "arch", "type": "frame", "items": [
    {"type": "box", "head": "AWS 東京リージョン", "col": 1, "row": 1, "colspan": 2, "rowspan": 2},
    {"type": "box", "head": "Databricks", "col": 3, "row": 1, "colspan": 2, "rowspan": 2},
    {"type": "box", "head": "Google Cloud", "col": 5, "row": 1, "dash": true},
    {"type": "card", "id": "app", "icon": "lucide:server", "head": "App Server", "text": "署名付き URL を発行", "col": 1, "row": 1},
    {"type": "card", "id": "proxy", "head": "Proxy", "text": "PrivateLink", "col": 2, "row": 1},
    {"type": "card", "id": "serving", "icon": "lucide:brain", "head": "Model Serving", "text": "専用 SP", "col": 3, "row": 1, "tone": "accent"},
    {"type": "card", "id": "gateway", "head": "AI Gateway", "text": "認証・トレース", "col": 4, "row": 1},
    {"type": "label", "id": "vertex", "text": "Vertex AI", "col": 5, "row": 1},
    {"type": "card", "id": "s3", "icon": "lucide:hard-drive", "head": "S3", "text": "画像", "col": 1, "row": 2},
    {"type": "card", "id": "logs", "head": "推論ログ", "text": "未確定", "col": 4, "row": 2, "tone": "muted"},
    {"type": "arrow", "from": "app", "to": "proxy"},
    {"type": "arrow", "from": "proxy", "to": "serving", "label": "推論"},
    {"type": "arrow", "from": "serving", "to": "gateway"},
    {"type": "arrow", "from": "gateway", "to": "vertex", "label": "呼び出し"},
    {"type": "arrow", "from": "app", "to": "s3", "label": "画像を置く"},
    {"type": "arrow", "from": "s3.right", "to": "serving.bottom", "label": "URL で取得", "dash": true},
    {"type": "arrow", "from": "gateway", "to": "logs"},
    {"type": "arrow", "from": "vertex.top", "to": "app.top", "label": "障害時はフォールバック", "dash": true}]}},
  {"upsert": {"id": "why", "type": "text", "text": "- 画像は Files API を使わず、署名付き URL で渡す\n- Vertex AI の認証情報は AI Gateway に集める"}, "after": "arch"}
]}
```

## Example: a hand-off with a branch

Each team is a box in its own row, the step under discussion is the accent, the check branches with `bent` arrows, and
the rejected case returns to the start.

```json
{"meeting_id": "mtg_...", "operations": [
  {"upsert": {"id": "handoff", "type": "frame", "items": [
    {"type": "box", "head": "営業", "col": 1, "row": 1, "colspan": 4},
    {"type": "box", "head": "経理", "col": 1, "row": 2, "colspan": 4, "rowspan": 2},
    {"type": "card", "id": "deal", "num": 1, "head": "受注", "text": "Salesforce", "col": 1, "row": 1},
    {"type": "card", "id": "request", "num": 2, "head": "請求依頼", "text": "手作業の CSV", "col": 2, "row": 1, "tone": "accent"},
    {"type": "card", "id": "check", "num": 3, "head": "内容の確認", "col": 2, "row": 2},
    {"type": "label", "id": "invoice", "text": "請求書の送付", "col": 3, "row": 2},
    {"type": "label", "id": "hold", "text": "保留して確認", "col": 3, "row": 3},
    {"type": "arrow", "from": "deal", "to": "request"},
    {"type": "arrow", "from": "request", "to": "check", "label": "メール"},
    {"type": "arrow", "from": "check", "to": "invoice", "route": "bent", "label": "問題なし"},
    {"type": "arrow", "from": "check", "to": "hold", "route": "bent", "dash": true},
    {"type": "arrow", "from": "check.left", "to": "deal.bottom", "label": "差し戻し", "dash": true}]}}
]}
```
