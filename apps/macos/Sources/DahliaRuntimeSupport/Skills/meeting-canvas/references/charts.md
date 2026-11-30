# Schedules and charts

`gantt` and `bars` are the desk-tools `slides/v1` components with the same keys and meanings. The Canvas decides sizes
and colors, so `h`, `size`, and color names are not written; the meaning keys (`status`, `hot`, `tentative`) choose
the look.

## Schedules: `gantt`

A schedule by month or week, one row per workstream. Use it when the dates are the point: a migration plan, who does
what when, what slipped.

- `cols` names the columns (`["10 月", "11 月", …]`). Column n runs from position n to n + 1.
  Up to 24 columns share the content width with the row headings and notes; use short column names and split dense schedules.
- Each row has `head`, and optionally `bars`, `marks`, and `note`. A bar runs from column `from` to column `to`, both
  included (`"from": 1, "to": 2` is all of the first two columns), so a bar is in whole columns. Overlapping bars in one
  row move to a lower lane.
- `status` gives a bar's meaning, and the color follows it: `plan` (decided; the default, the accent color), `tbd`
  (not decided; a dashed outline), `done` (finished; light gray), `hot` (cannot slip; red text on a light red ground).
  Keep `hot` to one or two bars, and say in a nearby `text` what the colors mean when it is not obvious.
- `marks` are milestones: a red diamond at position `at` with a short phrase (`"at": 4` is the start of column 4,
  `4.5` its middle). Do not draw a one-day event as a one-column bar.
- `today` is the red line for today, as a position.
- `note` on any row adds a note column on the right.
- Bar text is short: about 5 characters per line and up to 2 lines, broken with `\n`.

```json
{"meeting_id": "mtg_...", "operations": [
  {"upsert": {"id": "plan", "type": "gantt", "cols": ["10 月", "11 月", "12 月", "1 月", "2 月", "3 月"], "today": 2.5, "rows": [
    {"head": "データ基盤", "bars": [{"from": 1, "to": 1, "text": "聞き取り", "status": "done"}, {"from": 2, "to": 2, "text": "設計"}, {"from": 3, "to": 3, "text": "移行", "status": "hot"}], "note": "権限は 11 月に決める"},
    {"head": "取り込み", "bars": [{"from": 2, "to": 4, "text": "毎日の取り込み"}, {"from": 3, "to": 5, "text": "確かめ"}]},
    {"head": "予測のモデル", "bars": [{"from": 4, "to": 6, "text": "試す\n（未定）", "status": "tbd"}], "note": "1 月の定例で決める"},
    {"head": "使い始め", "marks": [{"at": 4, "text": "開始"}, {"at": 5.5, "text": "振り返り"}]}]}},
  {"upsert": {"id": "plan-note", "type": "text", "text": "淡い灰色は終わったもの、点線は未定、赤は遅らせられないもの", "tone": "muted"}, "after": "plan"}
]}
```

When a date moves, upsert the whole `gantt` with the same `id`; it is one block.

## Charts: `bars`

Numbers to compare: per month, per team, plan against actual. The number is written at each bar's end, so there is
no grid and usually no axis.

- `items` is `[["name", number], …]`, `unit` follows each number, and `label` names what the numbers are, above the
  chart. Leave `label` out when the heading above already says it.
- Vertical bars by default (time sequences); `"horizontal": true` for long names or rankings.
- `max` fixes the full length for a number with a fixed scale (`"max": 100` for a rate, so 91 % does not look like
  all of it). Without it the largest value fills the length.
- `"ticks": true` draws an axis with round steps. Write it only when the reader needs the scale itself.
- `hot` names the one bar the page is about (`[3]`); it gets the accent and the others turn light gray. Use it for
  the focal bar only.
- `tentative` marks numbers that are not final (a month in progress, an estimate) with a dashed outline. Say which in
  the name or label (「10 月（見込み）」). A bar cannot be both `hot` and `tentative`.
- `threshold` is one comparison line on the same scale (`{"value": 80, "label": "目標"}`), drawn as a red dashed line.
- `line` lays a second number with a different unit over vertical bars (`{"values": [6.5, 8, 10.5], "unit": "%",
  "label": "利益率"}`, one value per bar), on its own scale in a band above.
- `series` (2 to 4 names) gives each name 2 or more numbers: `"items": [["Q1", [237.9, 252.5]], …]`, grouped side by
  side, or stacked with `"stack": true` (each segment's number inside, the total above). A legend shows the series and
  the unit. `hot`, `line`, and `horizontal` cannot be written with `series`; `tentative` takes a bar number (all its
  series) or `[bar, series]` (one bar).
- Numbers share the decimal places of the value with the most (4 and 4.3 show as 4.0 and 4.3), so write values as
  numbers without padding.

```json
{"meeting_id": "mtg_...", "operations": [
  {"upsert": {"id": "rates", "type": "row", "items": [
    {"type": "bars", "label": "通ったタスクの割合", "unit": "%", "max": 100, "hot": [3], "items": [["7 月", 62], ["8 月", 71.5], ["9 月", 91], ["10 月", 88]], "threshold": {"value": 80, "label": "目標"}, "tentative": [4]},
    {"type": "bars", "label": "四半期の売上", "unit": "千ドル", "series": ["計画", "実績"], "items": [["Q1", [252.5, 258.1]], ["Q2", [260, 270.4]], ["Q3", [270, 268]]]}]}}
]}
```

Two charts side by side go in a `row`, each with its `label`. A single ratio is a `stat`, not a chart.
