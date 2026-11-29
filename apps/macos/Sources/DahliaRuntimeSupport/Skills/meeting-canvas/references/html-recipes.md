# html recipes

Use an `html` block only for a shape the declarative blocks cannot show: connected steps, a flow between steps, two
axes, or proportions. Everything else stays in `text`, `table`, `list`, `card`, and `stat`, which follow the user's text
size and are cheaper to update.

## Rules for every html block

- The block is a sandboxed frame: no scripts, no links that open, no network. Images must be `data:` URLs. Write the
  style in a `<style>` element in the block.
- Its height is fixed by `height` (40 to 1200 px, default 320) and does not grow with the content. The frame adds an 8 px
  margin on each side. Set `height` to the content's height plus 16, and keep the content to a fixed number of rows so
  the height stays right when the window is narrower.
- The frame does not inherit the page's colors or text size. Start with the palette below so the block follows light and
  dark mode and the same tone colors as the other blocks. Use 13 px for text inside the frame.
- Write only your own short words. Never copy transcript, summary, or meeting-name text into html, and escape `<` as
  `&lt;` and `&` as `&amp;` in anything you write.
- Keep one block under about 4 KB. Every update resends the whole block. Upsert it whenever a displayed value, label,
  state, or layout changes; skip reports that leave its visible content unchanged.
- Give it the same focal-point discipline as the rest of the page: one accent at most, the rest in the label,
  secondary, and separator colors.

## Palette

Paste at the top of each block and use the variables.

```html
<style>
:root{--fg:-apple-system-label;--sub:-apple-system-secondary-label;--line:-apple-system-separator;
--accent:-apple-system-control-accent;--positive:-apple-system-green;--caution:-apple-system-orange;
--critical:-apple-system-red;--surface:color-mix(in srgb,-apple-system-label 5%,transparent);font-size:13px;color:var(--fg)}
body{margin:8px}
</style>
```

## Timeline

Agenda progress, milestones, or an incident's ordered sequence with timestamp labels. Steps are equally spaced;
distance does not encode elapsed time. To compare durations, use a table with explicit start, end, and elapsed time.
Done steps are green, the current one is the accent, later ones are gray. Up to about 6 steps fit one row. `height: 104`.

```html
<style>
:root{--fg:-apple-system-label;--sub:-apple-system-secondary-label;--line:-apple-system-separator;
--accent:-apple-system-control-accent;--positive:-apple-system-green;font-size:13px;color:var(--fg)}
body{margin:8px}
ol{display:flex;margin:0;padding:4px 0 0;list-style:none}
li{flex:1;min-width:0;position:relative;padding:22px 8px 0 0;color:var(--sub);line-height:1.35}
li::before{content:"";position:absolute;top:0;left:0;width:12px;height:12px;border-radius:50%;background:var(--line)}
li::after{content:"";position:absolute;top:5px;left:18px;right:6px;height:2px;background:var(--line)}
li:last-child::after{display:none}
li b{display:block;color:var(--fg)}
.done::before,.done::after{background:var(--positive)}
.now{color:var(--fg)}
.now::before{background:var(--accent);box-shadow:0 0 0 4px color-mix(in srgb,var(--accent) 25%,transparent)}
</style>
<ol>
<li class="done"><b>10:00</b>前回の宿題</li>
<li class="done"><b>10:10</b>移行スケジュール</li>
<li class="now"><b>10:25</b>切り戻し手順</li>
<li><b>10:40</b>体制と連絡経路</li>
<li><b>10:50</b>次回まで</li>
</ol>
<small>順序のみ・時間の縮尺なし</small>
```

## Flow

A process, data flow, or hand-off, left to right. Mark only the step the page is about (the bottleneck, the new part)
with `class="key"`; the rest stay quiet. Up to about 5 steps fit one row; for more, number the steps in an ordered
`list` instead. `height: 76`.

```html
<style>
:root{--fg:-apple-system-label;--sub:-apple-system-secondary-label;--line:-apple-system-separator;
--accent:-apple-system-control-accent;font-size:13px;color:var(--fg)}
body{margin:8px}
.flow{display:flex;align-items:stretch}
.step{flex:1;min-width:0;padding:10px 12px;border:1px solid var(--line);border-radius:8px;line-height:1.35}
.step small{display:block;margin-top:2px;color:var(--sub)}
.key{border:2px solid var(--accent)}
.arrow{flex:none;align-self:center;padding:0 8px;color:var(--sub)}
.via{display:block;font-size:11px;text-align:center}
</style>
<div class="flow">
<div class="step"><b>Salesforce</b><small>商談と契約</small></div>
<div class="arrow"><span class="via">日次</span>→</div>
<div class="step key"><b>取り込み</b><small>手作業の CSV を置き換える</small></div>
<div class="arrow">→</div>
<div class="step"><b>分析基盤</b><small>売上ダッシュボード</small></div>
</div>
```

## Matrix

Positioning items on two axes, such as impact against effort. Name both axes with their direction, put each item in
its quadrant as a short chip, and tint only the quadrant the page is about. Keep it to about 3 chips per quadrant.
`height: 236`.

```html
<style>
:root{--fg:-apple-system-label;--sub:-apple-system-secondary-label;--line:-apple-system-separator;
--accent:-apple-system-control-accent;--surface:color-mix(in srgb,-apple-system-label 5%,transparent);font-size:13px;color:var(--fg)}
body{margin:8px}
.m{display:grid;grid-template-columns:4.5em 1fr 1fr;grid-template-rows:96px 96px 20px;gap:4px}
.y,.x{color:var(--sub)}
.y.lo{align-self:end}
.x{text-align:center}
.q{padding:8px;border-radius:8px;background:var(--surface);overflow:hidden}
.q b{display:block;margin-bottom:4px;color:var(--sub);font-weight:600}
.hot{background:color-mix(in srgb,var(--accent) 12%,transparent)}
.hot b{color:var(--accent)}
.q span{display:inline-block;margin:0 4px 4px 0;padding:1px 8px;border-radius:999px;border:1px solid var(--line)}
</style>
<div class="m">
<div class="y">効果 大</div>
<div class="q hot"><b>すぐやる</b><span>請求書の自動送付</span><span>重複チェック</span></div>
<div class="q"><b>計画して進める</b><span>基幹との連携</span></div>
<div class="y lo">効果 小</div>
<div class="q"><b>ついでに</b><span>画面の文言</span></div>
<div class="q"><b>見送り</b><span>独自の帳票</span></div>
<div></div><div class="x">工数 小</div><div class="x">工数 大</div>
</div>
```

## Bars

Proportions or progress against a total, with the value written beside each bar. Gray bars, one accent bar for the
item the page is about; set the scale so a full bar means the whole (100% for a rate). Keep a fixed number of rows:
each row is 26 px, so `height` is rows × 26 + 16. Here 4 rows, `height: 120`.

```html
<style>
:root{--fg:-apple-system-label;--sub:-apple-system-secondary-label;--line:-apple-system-separator;
--accent:-apple-system-control-accent;font-size:13px;color:var(--fg)}
body{margin:8px}
.r{display:grid;grid-template-columns:8em 1fr 3.5em;align-items:center;gap:8px;height:26px}
.r i{display:block;height:10px;border-radius:5px;background:color-mix(in srgb,var(--sub) 35%,transparent);width:var(--v)}
.r .t{background:color-mix(in srgb,var(--line) 60%,transparent);border-radius:5px}
.r em{font-style:normal;text-align:right;color:var(--sub)}
.r.hot i{background:var(--accent)} .r.hot em{color:var(--fg);font-weight:700}
</style>
<div class="r"><span>設計</span><div class="t"><i style="--v:100%"></i></div><em>100%</em></div>
<div class="r hot"><span>データ移行</span><div class="t"><i style="--v:45%"></i></div><em>45%</em></div>
<div class="r"><span>テスト</span><div class="t"><i style="--v:20%"></i></div><em>20%</em></div>
<div class="r"><span>研修</span><div class="t"><i style="--v:0%"></i></div><em>0%</em></div>
```

## Sending a recipe

Put the HTML in the block's `html` string, with quotes escaped as JSON requires:

```json
{"meeting_id": "mtg_...", "operations": [
  {"upsert": {"id": "agenda", "type": "html", "height": 104, "html": "<style>body{margin:8px}</style><ol>...</ol>"}}
]}
```
