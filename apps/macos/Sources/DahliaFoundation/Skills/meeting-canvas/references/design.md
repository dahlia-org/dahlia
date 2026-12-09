# Canvas design

How a Canvas renders, and what follows from that for how it should look. The examples in `patterns.md` and the
recipes in `html-recipes.md` apply these principles; decide every page from the principles, not from the examples.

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

The purpose principles are in `SKILL.md`: explain with structure, not text; find the shape of the content; one focal
point; each fact once. These follow from them for how a page looks.

1. **For each part, know the one thing it says before picking its form.** "We chose plan B because of cost", "two of
   five workstreams are late", "the logs go through the gateway". Then choose the form a first-time reader gets
   fastest. A box is right only when the content really is a separate unit.
2. **Emphasis is relative.** Give it to the focal point only: put it first, give it the only `accent` tone, or make it a
   `stat`. Every additional tone, card, or bold word weakens it; quiet what competes before making the focal point louder.
3. **Same role, same look; different role, clearly different.** Peers (three options, four KPIs) get the same component
   side by side. Things with different roles must not be laid out as identical boxes in a grid just to fill the width.
4. **Group by position and space before boxes.** Related things belong together in one block; nearness, alignment, and
   order group them without adding another box.
5. **Use the smallest difference that works.** Prefer bold in text over a tone, a tone over a new block, one marked cell
   over a colored table. Most blocks need no tone.

## What each form conveys

A vocabulary, not a mapping: combine forms, and choose by what the reader must get from that part of the page.

| Form | What it conveys |
| --- | --- |
| `frame` (cards, labels, `box`, `arrow`; `diagrams.md`) | Parts and how they connect or group: who hands what to whom, a system, a question and its branches, items gathered by state |
| `row` with `"arrows": true` | A straight sequence of a few steps, and where in it we are |
| `gantt` (`charts.md`) | When things happen, against today |
| `bars` (`charts.md`) | Amounts compared; with `"max": 100` and `"horizontal": true`, progress against a total |
| the matrix recipe (`html-recipes.md`) | Position on two axes |
| the timeline recipe (`html-recipes.md`) | Events in order with timestamp labels, equally spaced (order, not elapsed time) |
| `stat` | One real number that matters (a count, an amount, days left) |
| `table` | Rows that truly share columns: an owner and a due date per task, criteria per option, a meaning per term |
| `list` | Points with a mark or number beside each |
| `text` | A sentence or a few plain points, with no surface |
| `card` | One separate unit that must stand apart |
| `label` | A state word ("合意済み", "要確認") |
| `code` | Commands, queries, or configuration that came up |

## Signs a page tells instead of explains

When you find one of these, ask whether it helps this page; change it if it does not.

- A page of tables and paragraphs, one under another, often holding the same items again from another side (status,
  open points, decisions). Ask what shape those items have together, and show it once.
- A table with a column of full sentences (`内容`, `ここまでの話`). It is a paragraph in a grid.
- Every point in its own `card`, each with a one-line text.
- A `grid` of cards with different roles (decisions, risks, next steps) side by side.
- A `tone` on every block, or a category color legend (risks always orange, decisions always green). Color then means
  nothing, and nothing stands out. Keep `positive`, `caution`, and `critical` for states that changed or need attention.
- `stat` for something that is not a number ("Status: OK", "Owner: Sato").
- A head that restates what the content already shows ("Summary", "Details", "Information").
- The same fact in two blocks, such as a decision both in `now` and in `decisions`.
- Boxes and `→` characters drawn in `html`, or a `row` of cards without `arrows`, to show a flow. Arrows in `row` and
  `frame` attach to the boxes.
- Emoji, uppercase English headings ("KEY POINTS"), long dashes, and empty phrases ("seamless", "next-generation").
- Long paragraphs that retell the conversation.
- Blocks left behind with nothing current in them.

## Keeping it readable as it grows

- Keep each top-level block to the height of one slide: about 460 px, the 540 px of a 16:9 slide less its title. A
  taller block (a long table, a frame of many rows) is split into two blocks. Export to slides, PDF, and print will
  break pages between top-level blocks.
- Aim for about 4 to 10 top-level blocks. When a section grows past about 8 items, summarize or split it, and move
  settled items down or out.
- Between rebuilds, keep the order stable so the user's eye finds the same part in the same place. Move a block only
  when its importance changes, such as a closed topic moving below the open ones. When the structure itself stops
  fitting, rebuild the page (`SKILL.md`, Update it) rather than stacking more blocks on it.
- When a block changes form (a list that now needs owners), upsert it with the same `id` and the new type.
