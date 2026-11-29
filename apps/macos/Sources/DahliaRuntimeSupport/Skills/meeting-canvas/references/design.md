# Canvas design

How a Canvas should look, and why. The patterns in `patterns.md` and the recipes in `html-recipes.md` apply these
principles; when a page is not covered by them, decide from the principles here.

## How the page renders

Knowing what the app draws explains most of the rules below.

- Top-level blocks stack top to bottom, 12 px apart, in one column at most 880 px wide. The window may be narrower.
- `card`, `list`, `stat`, and `code` sit on a gray rounded surface. A `tone` tints that surface and colors the head.
  Every boxed block therefore reads as "a separate thing"; ten of them read as ten equal things.
- `text` has no surface: plain paragraphs, and plain bullets for lines starting with `- `. It is the quiet default.
- `table` has no surface either: full width, a bold header row, thin rules between rows.
- `label` is a small pill on its own line. `stat` shows its value at twice the body size, the only large text besides
  the title.
- `row` divides the width equally among up to 6 components; `grid` lays out up to 24 in 1 to 4 columns. Equal widths say
  "these are peers".
- `html` is a framed sandbox of the height you give it. It does not grow with its content and does not follow the user's
  text size setting, so use it only where the declarative blocks cannot show the shape.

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
| A plain set of points with no attributes | `text` with `- ` bullets, or one `list` with a head when it needs to stand apart |
| A sequence (agenda progress, milestones, incident timeline) | `list` with `ordered: true`, or the timeline recipe for connected, equally spaced steps with timestamp labels; compare durations in a table with explicit start, end, and elapsed time |
| A process, data flow, or who hands what to whom | the flow recipe |
| Positioning on two axes (impact vs. effort, urgency vs. importance) | the matrix recipe |
| Proportions or progress against a total | the bars recipe; a single ratio can be a `stat` with `unit: "%"` |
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
- Emoji, uppercase English headings ("KEY POINTS"), long dashes, and empty phrases ("seamless", "next-generation").
- Long paragraphs that retell the conversation. Write your own short summary; detail lives in the transcript.
- Blocks left behind with nothing current in them. Delete them.

## Keeping it readable as it grows

- Aim for about 4 to 10 top-level blocks. When a section grows past about 8 items, summarize or split it, and move
  settled items down or out.
- Keep the order stable during a meeting so the user's eye finds the same section in the same place. Move a block only
  when its importance changes, such as a closed topic moving below the open ones.
- When a block changes form (a list that now needs owners), upsert it with the same `id` and the new type.
- Write in the meeting's language. Keep names, products, and numbers exact; mark guesses as unconfirmed.
