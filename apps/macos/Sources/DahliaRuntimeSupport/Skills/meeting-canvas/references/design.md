# Canvas design

How a Canvas should look, and why. The patterns in `patterns.md` and the recipes in `html-recipes.md` apply these
principles; when a page is not covered by them, decide from the principles here.

## How the page renders

Knowing what the app draws explains most of the rules below.

- The page is always 960 px wide, the width of a 16:9 slide, with 36 px margins: the content is 888 px wide. Body text is
  11 px and small text (labels on arrows, chart numbers, gantt bars, notes) is 9 px, the same as slides/v1's 11 pt and
  9 pt, so what fits on a slide's width fits here. The height grows with the content.
- The app zooms the whole page to the Meeting's configured content width, shrinking as far as needed to fit a narrow
  tab. A separate window opens with a native 960 × 540 pt viewport (16:9, 1:1), excluding its header; the document
  still scrolls vertically. Resizing the window scales the page up to 1.5.
  Layout never depends on the window, and the user's text size setting does not apply.
- Top-level blocks stack top to bottom, 10 px apart.
- `card`, `stat`, and `code` sit on a gray rounded surface. A `tone` tints that surface and colors the head.
  Every boxed block therefore reads as "a separate thing"; ten of them read as ten equal things.
- `text` has no surface: plain paragraphs, and plain bullets for lines starting with `- `. It is the quiet default.
- `table` has no surface either: full width, a bold header row, thin rules between rows.
- `list` has no surface: each item has a mark (a number in a circle, counted from `start`, the list's `icon`, or the item's own `num`, `icon`, or `image`)
  beside its text, and an item with `head` shows the head in bold and its text in gray below. A `tone` colors the marks.
- `gantt` draws a schedule: month (or week) columns, one row per workstream with bars, milestones as red diamonds, a
  red line for today, and an optional note column. `bars` draws a bar chart with the number at each bar's end. See
  `charts.md`.
- `label` is a small pill on its own line. `stat` shows its value at twice the body size, the only large text besides
  the title.
- `row` divides the width equally among up to 6 components; `grid` lays out up to 24 in 1 to 4 columns. Equal widths say
  "these are peers".
- `row` with `"arrows": true` joins neighbors with arrows. `frame` places cards, labels, and `box` enclosures on a grid
  of up to 6 columns and joins them with `arrow`s that attach to the sides of the boxes (desk-tools `slides/v1`
  notation). The app sizes the items.
- `html` is a framed sandbox of the height you give it. It does not grow with its content, so use it only where the
  declarative blocks cannot show the shape.

## Principles

1. **Start from what the reader must get, then pick the form.** For each part of the page, write the one sentence it says
   ("we chose plan B because of cost", "two of five workstreams are late"). Then choose the form a first-time reader gets
   fastest: one number, a table, a timeline, a flow, plain text. A box is the right form only when the content really is a
   separate unit. Do not start from a fixed set of cards and fill them.
2. **One focal point.** Decide what the user should see first and give emphasis only to that: put it first, give it the
   only `accent` tone, or make it a `stat`. Emphasis is relative; every additional tone, card, or bold word weakens it.
   Quiet what competes before making the focal point louder.
3. **Same role, same look; different role, clearly different.** Peers (three options, four KPIs) get the same component
   side by side. Things with different roles must not be laid out as identical boxes in a grid just to fill the width.
4. **Group by order and space before boxes.** Related lines belong in one block, not one card each. A section of plain
   bullets in `text` groups as well as a `list` does, without adding another box.
5. **Use the smallest difference that works.** Prefer bold in text over a tone, a tone over a new block, one marked cell
   over a colored table. Most blocks need no tone.
6. **The point survives a glance.** The user glances at the Canvas while listening. In about three seconds they should get
   where the meeting is and what was decided. Put the conclusion or current focus at the top, details below.

## Choosing the form

| What you want to show | Form |
| --- | --- |
| The current topic, the question on the table, or the conclusion | one `card` with `tone: accent` at the top, or `text` when it is a single sentence |
| A few real numbers (counts, amounts, dates left) | `stat`, two to four in a `row` |
| Items with two or more attributes (action items with owner and due date, risks with impact, terms with meaning) | `table` |
| A comparison of options against criteria | `table`, options as columns, criteria as rows; bold the chosen option or the deciding cell |
| A plain set of points with no attributes | `text` with `- ` bullets, or a `card` with a head and bullets when it needs to stand apart |
| A sequence (agenda progress, steps, incident timeline) | `list` (numbered marks), or the timeline recipe for connected, equally spaced steps with timestamp labels; compare durations in a table with explicit start, end, and elapsed time |
| A schedule over weeks or months (plan, migration, who does what when) | `gantt` (`charts.md`) |
| Numbers to compare (per month, per team, plan against actual) | `bars` (`charts.md`); a single ratio can be a `stat` with `unit: "%"` |
| A system architecture, data flow, request path, or who hands what to whom | a `row` with `arrows` for a straight sequence of up to about 5 steps, otherwise a `frame` (`diagrams.md`) |
| Positioning on two axes (impact vs. effort, urgency vs. importance) | the matrix recipe |
| Proportions or progress against a total | `bars` with `"max": 100` and `"horizontal": true` |
| Status of the whole meeting or a section ("合意済み", "要確認") | one `label` |
| Commands, queries, or configuration that came up | `code` |

## Habits that make a Canvas a pile of boxes

When you find one of these, ask whether it helps this page; remove it if it does not.

- Every point in its own `card`, each with a one-line text. Merge them into one `text`, `list`, or `table`.
- A `grid` of cards with different roles (decisions, risks, next steps) side by side. Stack them, in the order the reader
  needs them, or turn them into one table.
- A `tone` on every block, or a category color legend (risks always orange, decisions always green). Color then means
  nothing, and nothing stands out. Keep `positive`, `caution`, and `critical` for states that changed or need attention.
- `stat` for something that is not a number ("Status: OK", "Owner: Sato"). Use `label` or a table cell.
- A head that restates what the content already shows ("Summary", "Details", "Information").
- The same fact in two blocks, such as a decision both in `now` and in `decisions`. Move it when it is settled.
- Boxes and `→` characters drawn in `html`, or a `row` of cards without `arrows`, to show a flow. Use `arrows` or a
  `frame`, whose arrows attach to the boxes.
- Emoji, uppercase English headings ("KEY POINTS"), long dashes, and empty phrases ("seamless", "next-generation").
- Long paragraphs that retell the conversation. Write your own short summary; detail lives in the transcript.
- Blocks left behind with nothing current in them. Delete them.

## Keeping it readable as it grows

- Keep each top-level block to the height of one slide: about 460 px, the 540 px of a 16:9 slide less its title. A
  taller block (a long table, a frame of many rows) is split into two blocks. Export to slides, PDF, and print will
  break pages between top-level blocks.
- Aim for about 4 to 10 top-level blocks. When a section grows past about 8 items, summarize or split it, and move
  settled items down or out.
- Keep the order stable during a meeting so the user's eye finds the same section in the same place. Move a block only
  when its importance changes, such as a closed topic moving below the open ones.
- When a block changes form (a list that now needs owners), upsert it with the same `id` and the new type.
- Write in the meeting's language. Keep names, products, and numbers exact; mark guesses as unconfirmed.
