# Page patterns

Common Canvas pages, each with a complete `update_meeting_canvas` call. They are examples of applying `design.md`, not
templates to fill: choose the form from what this meeting says, and drop any section that has nothing in it. Each
example is the first call; later calls upsert only the blocks that changed.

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
to. The same content as a page: the open point first, one table for the work, the settled decision as plain text.

```json
{"meeting_id": "mtg_...", "operations": [
  {"title": "データ基盤移行 定例"},
  {"upsert": {"id": "now", "type": "card", "head": "残っている論点", "text": "切り戻し手順がまだ決まっていない。12/8 までに決めないと 12/15 の切り替えに間に合わない。", "tone": "caution"}},
  {"upsert": {"id": "decisions", "type": "text", "text": "**決まったこと**\n- 12/15 に本番を切り替える"}},
  {"upsert": {"id": "actions", "type": "table", "rows": [["やること", "担当", "期限"], ["切り戻し手順の案を出す", "佐藤", "12/8"], ["切り替え当日の連絡網を作る", "田中", "12/10"]]}}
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
  {"upsert": {"id": "agenda", "type": "list", "items": ["前回の宿題（済）", "売上見込み（済）", "**採用計画**（いまここ）", "来期の重点", "次回まで"]}},
  {"upsert": {"id": "decisions", "type": "text", "text": "**決まったこと**\n- 売上見込みは **4.2 億円** で据え置く"}},
  {"upsert": {"id": "actions", "type": "table", "rows": [["やること", "担当", "期限"], ["採用費の内訳を出す", "山本", "来週月曜"]]}},
  {"upsert": {"id": "open", "type": "text", "text": "**未決**\n- 来期の重点を 2 つに絞るか 3 つにするか", "tone": "muted"}}
]}
```

Text has no strikethrough or colors inside a line, so write the state of each agenda item in words. When a topic closes, move
its result into `decisions` or `actions`, and upsert `now` with the next topic. When the meeting ends, replace `now`
with the conclusion, without the accent if nothing is open.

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

When it is decided, upsert `question` without the tone and with the result ("B に決定。連携は情シスが 12 月中に作る"),
and upsert `status` with `positive` ("決定") or delete it.

## A status meeting

Numbers first, in a row of stats, because they answer "how are we doing" at a glance. Then one table with a status
column in words; only the late item gets attention, as the risk card.

```json
{"meeting_id": "mtg_...", "operations": [
  {"title": "導入プロジェクト 週次"},
  {"upsert": {"id": "kpi", "type": "row", "items": [
    {"type": "stat", "value": "3", "unit": "/ 5", "label": "予定どおりの作業"},
    {"type": "stat", "value": "18", "unit": "日", "label": "本番まで"},
    {"type": "stat", "value": "2", "unit": "件", "label": "未解決の課題"}]}},
  {"upsert": {"id": "streams", "type": "table", "rows": [["作業", "状況", "メモ"], ["設計", "完了", ""], ["データ移行", "**遅れ 1 週**", "旧システムの文字コード"], ["権限設定", "予定どおり", ""], ["テスト", "予定どおり", "移行待ちで開始できない部分あり"], ["研修", "未着手", "1 月から"]]}},
  {"upsert": {"id": "risk", "type": "card", "head": "データ移行の遅れ", "text": "文字コードの変換を外部に頼むかを金曜までに決める。遅れが 2 週になると本番日がずれる。", "tone": "caution"}}
]}
```

For progress against a total per workstream, horizontal `bars` with `"max": 100` replace the table; keep the table when
the notes matter. When the dates are the point, a `gantt` shows each workstream's plan against today (`charts.md`).

## A customer conversation

Their situation in plain text, their issues in a table so each issue keeps its impact, and a `frame` when the
current data flow or hand-off is the point (`diagrams.md`). Next steps carry an owner on each side.

```json
{"meeting_id": "mtg_...", "operations": [
  {"title": "株式会社サンプル 現状ヒアリング"},
  {"upsert": {"id": "situation", "type": "text", "text": "営業 40 名の商談データを、月末に経理が手作業で集計している。集計に毎月 **3 日** かかる。"}},
  {"upsert": {"id": "issues", "type": "table", "rows": [["課題", "影響", "いまの対応"], ["月末の手集計", "経理 2 名が 3 日拘束", "Excel のマクロ"], ["商談データの重複", "売上見込みが合わない", "目視で確認"]]}},
  {"upsert": {"id": "next", "type": "table", "rows": [["次にやること", "担当", "期限"], ["集計表のサンプルを共有", "先方 鈴木様", "来週"], ["連携案をまとめる", "当社 高橋", "再来週"]]}},
  {"upsert": {"id": "unknown", "type": "text", "text": "**確認できていないこと**\n- 基幹システムの API の有無", "tone": "muted"}}
]}
```

## Ideas and brainstorming

Themes really are peers here, so a grid of cards, one per theme, fits. Use the matrix recipe once the group starts to
rank the ideas.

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
