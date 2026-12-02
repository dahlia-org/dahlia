# Examples

How the principles in `SKILL.md` and `design.md` played out on a few meetings, each as a first `update_meeting_canvas`
call with the reasoning from what the meeting said to the form chosen. They are illustrations, not templates: a real
meeting has its own shape, so never reuse a section, block id, or form because it appears here. Read the reasoning,
then decide from the meeting in front of you.

## From a pile of boxes to a page

A typical first draft: every point in its own card, laid out in a grid, each with a tone.

```json
{"meeting_id": "mtg_...", "operations": [
  {"upsert": {"id": "cards", "type": "grid", "cols": 3, "items": [
    {"type": "card", "head": "概要", "text": "移行の定例", "tone": "accent"},
    {"type": "card", "head": "決定", "text": "12/15 に切り替え", "tone": "positive"},
    {"type": "card", "head": "リスク", "text": "切り戻し手順が未確定", "tone": "caution"},
    {"type": "card", "head": "担当", "text": "佐藤さん", "tone": "muted"},
    {"type": "card", "head": "期限", "text": "12/8"},
    {"type": "card", "head": "状況", "text": "順調"}]}}
]}
```

Nothing stands out, the card heads only name categories, and the owner and due date are cut off from what they belong
to. The same content as a page: the open point first, then the path to the cut-over as a picture, each step with its
owner and state. The decision and the action items are steps on that path, so they need no block of their own.

```json
{"meeting_id": "mtg_...", "operations": [
  {"title": "データ基盤移行 定例"},
  {"upsert": {"id": "now", "type": "card", "head": "残っている論点", "text": "切り戻し手順がまだ決まっていない。12/8 までに決めないと 12/15 の切り替えに間に合わない。", "tone": "caution"}},
  {"upsert": {"id": "path", "type": "row", "arrows": true, "items": [
    {"type": "card", "head": "12/8 切り戻し手順", "text": "佐藤・**未確定**", "tone": "caution"},
    {"type": "card", "head": "12/10 当日の連絡網", "text": "田中"},
    {"type": "card", "head": "12/15 本番切り替え", "text": "決定", "tone": "positive"}]}}
]}
```

## Following a meeting live

The user glances at it while listening. The current topic is the focal point; agenda progress shows where the meeting
is; decisions and action items accumulate below. Use the timeline recipe for connected steps with timestamp labels;
its equal spacing shows order, not elapsed time.

```json
{"meeting_id": "mtg_...", "operations": [
  {"title": "四半期計画レビュー"},
  {"upsert": {"id": "now", "type": "card", "head": "いまの論点", "text": "採用計画を 2 名から 4 名に増やすか。予算の上限が論点。", "tone": "accent"}},
  {"upsert": {"id": "agenda", "type": "row", "arrows": true, "items": [
    {"type": "label", "text": "前回の宿題 済", "tone": "muted"},
    {"type": "label", "text": "売上見込み 済", "tone": "muted"},
    {"type": "label", "text": "採用計画", "tone": "accent"},
    {"type": "label", "text": "来期の重点"},
    {"type": "label", "text": "次回まで"}]}},
  {"upsert": {"id": "decisions", "type": "text", "text": "**決まったこと**\n- 売上見込みは **4.2 億円** で据え置く"}},
  {"upsert": {"id": "actions", "type": "table", "rows": [["やること", "担当", "期限"], ["採用費の内訳を出す", "山本", "来週月曜"]]}},
  {"upsert": {"id": "open", "type": "text", "text": "**未決**\n- 来期の重点を 2 つに絞るか 3 つにするか", "tone": "muted"}}
]}
```

This agenda had an order, so it became steps joined by arrows, and where the meeting is reads as a position, not a
word. Its topics were plain; a topic with a shape of its own (a proposed setup, a hand-off between teams, a question
with several points) would have earned a picture of its own. As topics closed, their results moved into decisions or
actions and the focal point moved on; when the talk changed direction, the page was rebuilt rather than extended.

## A decision between options

The question is the focal point; the options are peers, so they share one table, options as columns and criteria as
rows. Bold only the cell that decided it.

```json
{"meeting_id": "mtg_...", "operations": [
  {"title": "問い合わせ窓口のツール選定"},
  {"upsert": {"id": "question", "type": "card", "head": "決めること", "text": "来月から使う問い合わせ管理ツールを A と B のどちらにするか", "tone": "accent"}},
  {"upsert": {"id": "compare", "type": "table", "rows": [["", "A", "B"], ["月額", "12 万円", "**8 万円**"], ["既存の CRM との連携", "標準", "API で自作"], ["導入までの期間", "2 週間", "1 か月"]]}},
  {"upsert": {"id": "status", "type": "label", "text": "結論待ち", "tone": "caution"}},
  {"upsert": {"id": "notes", "type": "text", "text": "- B の API 連携は情シスの工数次第\n- A は年契約のみ"}}
]}
```

Once it was decided, the question became the result ("B に決定。連携は情シスが 12 月中に作る") without the accent, and
the status label went away.

## A status meeting

Numbers first, in a row of stats, because they answer "how are we doing" at a glance. Then a status board: one `box`
per state, one short card per workstream, and an arrow where one waits on another. Each workstream appears once, in
the box of its state, so the page does not need separate tables of open points and progress; only the late item gets
a tone and a card of its own.

```json
{"meeting_id": "mtg_...", "operations": [
  {"title": "導入プロジェクト 週次"},
  {"upsert": {"id": "kpi", "type": "row", "items": [
    {"type": "stat", "value": "3", "unit": "/ 5", "label": "予定どおりの作業"},
    {"type": "stat", "value": "18", "unit": "日", "label": "本番まで"},
    {"type": "stat", "value": "2", "unit": "件", "label": "未解決の課題"}]}},
  {"upsert": {"id": "board", "type": "frame", "items": [
    {"type": "box", "head": "完了", "col": 1, "row": 1, "rowspan": 2},
    {"type": "box", "head": "進行中", "col": 2, "row": 1, "rowspan": 2},
    {"type": "box", "head": "待ち・未着手", "col": 3, "row": 1, "rowspan": 2},
    {"type": "box", "head": "今回の新規", "col": 4, "row": 1, "rowspan": 2, "dash": true},
    {"type": "card", "id": "design", "head": "設計", "text": "11/20 完了", "col": 1, "row": 1},
    {"type": "card", "id": "migration", "head": "データ移行", "text": "**遅れ 1 週**", "col": 2, "row": 1, "tone": "caution"},
    {"type": "card", "id": "roles", "head": "権限設定", "text": "予定どおり", "col": 2, "row": 2},
    {"type": "card", "id": "test", "head": "テスト", "text": "一部は移行待ち", "col": 3, "row": 1},
    {"type": "card", "id": "training", "head": "研修", "text": "1 月から", "col": 3, "row": 2},
    {"type": "card", "id": "vendor", "head": "変換の外部委託", "text": "金曜までに判断", "col": 4, "row": 1},
    {"type": "arrow", "from": "migration", "to": "test", "label": "待ち", "dash": true}]}},
  {"upsert": {"id": "risk", "type": "card", "head": "データ移行の遅れ", "text": "旧システムの文字コードの変換に時間がかかっている。遅れが 2 週になると本番日がずれる。", "tone": "caution"}}
]}
```

As states changed, cards moved between boxes that kept their order. Had the dates been the point, the same
workstreams would have read better against today on a `gantt`; had progress been the point, as `bars`. With many more
workstreams, the detail would go only to those that changed or need a decision, and the rest stay in the summary.

## An issue under discussion

When the meeting spends its time on one question ("can we show these logs to that team?"), the points it breaks into
are the picture: the question on top, the angles it splits into below, and each concrete point under its angle with
its state. A `table` of points with a column of sentences says the same thing and shows none of the structure.

```json
{"meeting_id": "mtg_...", "operations": [
  {"title": "AI ツールの利用ログの閲覧ルール"},
  {"upsert": {"id": "issue", "type": "frame", "items": [
    {"type": "card", "id": "q", "head": "決めること", "text": "利用ログを、誰がどこまで見てよいか", "col": 1, "row": 1, "colspan": 4, "align": "center", "tone": "accent"},
    {"type": "card", "id": "work", "head": "業務の軸", "text": "業務の記録として扱えるか", "col": 1, "row": 2, "colspan": 2},
    {"type": "card", "id": "person", "head": "個人の軸", "text": "本人は見られると思っていない", "col": 3, "row": 2, "colspan": 2},
    {"type": "card", "id": "secret", "head": "通信の秘密", "text": "該当するか法務に確認", "col": 1, "row": 3, "tone": "caution"},
    {"type": "card", "id": "viewer", "head": "見られる人", "text": "まず管理者だけ（案）", "col": 2, "row": 3},
    {"type": "card", "id": "consent", "head": "同意", "text": "取るか、周知で足りるか", "col": 3, "row": 3, "tone": "caution"},
    {"type": "card", "id": "use", "head": "用途", "text": "監査ログと同じ申請制（案）", "col": 4, "row": 3},
    {"type": "arrow", "from": "q", "to": "work", "route": "bent"},
    {"type": "arrow", "from": "q", "to": "person", "route": "bent"},
    {"type": "arrow", "from": "work", "to": "secret", "route": "bent"},
    {"type": "arrow", "from": "work", "to": "viewer", "route": "bent"},
    {"type": "arrow", "from": "person", "to": "consent", "route": "bent"},
    {"type": "arrow", "from": "person", "to": "use", "route": "bent"}]}},
  {"upsert": {"id": "next", "type": "text", "text": "**次の一手**　ログの中身を確かめてから、Slack で再相談する。"}}
]}
```

`caution` marks the points still open; a point that became agreed lost its tone and said so in its text.

## A customer conversation

Their current way of working was the picture: who does what, through which system, and where it hurts. The pain
points sit on the steps where they happen, so they needed no separate table. The next steps really had owners and
dates, so they stayed a table. A flow that branched or crossed teams would have needed a `frame` (`diagrams.md`).

```json
{"meeting_id": "mtg_...", "operations": [
  {"title": "株式会社サンプル 現状ヒアリング"},
  {"upsert": {"id": "today", "type": "row", "arrows": true, "items": [
    {"type": "card", "icon": "lucide:users", "head": "営業 40 名", "text": "商談を入力"},
    {"type": "card", "icon": "lucide:database", "head": "Salesforce", "text": "商談が重複する", "tone": "caution"},
    {"type": "card", "icon": "lucide:sheet", "head": "経理 2 名", "text": "手集計に **毎月 3 日**", "tone": "caution"},
    {"type": "card", "icon": "lucide:chart-line", "head": "売上見込み", "text": "数字が合わない"}]}},
  {"upsert": {"id": "next", "type": "table", "rows": [["次にやること", "担当", "期限"], ["集計表のサンプルを共有", "先方 鈴木様", "来週"], ["連携案をまとめる", "当社 高橋", "再来週"]]}},
  {"upsert": {"id": "unknown", "type": "text", "text": "**確認できていないこと**\n- 基幹システムの API の有無", "tone": "muted"}}
]}
```

## Ideas and brainstorming

Themes really were peers here, so a grid of cards, one per theme, fit. Once the group started to rank the ideas, two
axes would have said more (the matrix recipe).

```json
{"meeting_id": "mtg_...", "operations": [
  {"title": "問い合わせを減らすアイデア"},
  {"upsert": {"id": "themes", "type": "grid", "cols": 3, "items": [
    {"type": "card", "head": "画面", "text": "- エラー文に次の手順を書く\n- よくある質問を入力欄の横に"},
    {"type": "card", "head": "案内", "text": "- 導入時の動画\n- 月 1 回の説明会"},
    {"type": "card", "head": "仕組み", "text": "- 請求書の自動送付\n- 重複登録のチェック"}]}},
  {"upsert": {"id": "count", "type": "text", "text": "6 件のアイデア。次は効果と工数で並べる。", "tone": "muted"}}
]}
```

## A review or retrospective

The timeline recipe shows event order with timestamp labels at equal spacing, not a time scale. Use a table with
explicit start, end, and elapsed time when comparing durations. The cause is one short paragraph, because it is an
explanation, not a list; the actions are a table.

```json
{"meeting_id": "mtg_...", "operations": [
  {"title": "11/28 決済停止の振り返り"},
  {"upsert": {"id": "impact", "type": "row", "items": [
    {"type": "stat", "value": "47", "unit": "分", "label": "決済が止まった時間", "tone": "critical"},
    {"type": "stat", "value": "312", "unit": "件", "label": "失敗した決済"}]}},
  {"upsert": {"id": "timeline", "type": "html", "height": 92, "html": "<style>:root{--fg:-apple-system-label;--sub:-apple-system-secondary-label;--line:-apple-system-separator;--accent:-apple-system-control-accent;--positive:-apple-system-green;font-size:11px;color:var(--fg)}body{margin:8px}ol{display:flex;margin:0;padding:4px 0 0;list-style:none}li{flex:1;min-width:0;position:relative;padding:22px 8px 0 0;color:var(--sub);line-height:1.35}li::before{content:\"\";position:absolute;top:0;left:0;width:12px;height:12px;border-radius:50%;background:var(--line)}li::after{content:\"\";position:absolute;top:5px;left:18px;right:6px;height:2px;background:var(--line)}li:last-child::after{display:none}li b{display:block;color:var(--fg)}.now{color:var(--fg)}.now::before{background:var(--accent)}</style><ol><li><b>14:02</b>証明書の期限切れ</li><li><b>14:05</b>決済が失敗し始める</li><li class=\"now\"><b>14:31</b>原因を特定</li><li><b>14:49</b>証明書を更新し復旧</li></ol><small>順序のみ・時間の縮尺なし</small>"}},
  {"upsert": {"id": "cause", "type": "text", "text": "**原因**　証明書の更新が手作業で、期限の通知が退職者のメールに届いていた。"}},
  {"upsert": {"id": "actions", "type": "table", "rows": [["再発防止", "担当", "期限"], ["証明書の自動更新", "インフラ 中村", "12/6"], ["期限の通知先をチームのアドレスに", "インフラ 中村", "今日"]]}}
]}
```
