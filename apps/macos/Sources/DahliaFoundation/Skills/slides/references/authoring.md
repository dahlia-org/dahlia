# Writing the page JSON

Every component and page type, with its keys and an example, is in [components.md](components.md). This file covers how to choose components and what is easy to get wrong. Keys are checked against the kumu 0.8.1 notation (`slides/v1`) when `update_slides` runs; Dahlia compiles each page the way the window draws it. A refused operation names its location and nothing in that call is saved, so fix that part and send the whole call again.

## The page body

A stored page is a kumu `slides/v1` page without `apiVersion`, `kind`, `id`, and `raw`. Deck-level values are not in pages:

| Deck value | Where it goes |
|---|---|
| Deck name | `title` operation (the artifact title) |
| `theme` | `header` operation, `{"header": {"theme": name}}` |
| `authorNotes` (deck) | `header` operation, `authorNotes` |

Every page is one of these types. `type` may be left out for a body page.

| `type` | Used for | Required keys |
|---|---|---|
| (omitted) `page` | Body page: title, lead, body, takeaway band | `title` |
| `cover` | The cover, page 1 | `title`, `kicker` |
| `divider` | Chapter divider | `num` ("01" etc.), `title` |
| `blank` | Free page without a title (a full-page diagram, etc.) | none |

Keys of a body page:

- `kicker`: small words above the title (the chapter name, or 「効果」「比べる」).
- `title`: the page's conclusion. One line; a two-line title is hard to read and the image shows it.
- `lead`: one sentence that supports the title. One line.
- `body`: components, placed top to bottom.
- `takeaway`: the conclusion in a dark band at the bottom. `"text"` or `{"text": …, "subtitle": …}`. Leave it out if it only repeats the title.
- `citation`: source line (markup allowed). Add it, with a link when there is one, to every page that shows numbers.
- `authorNotes`: list of strings, kept with the page for the author. They are not shown on the page. Use them for facts taken off the page and caveats.
- `speakerNotes`: notes for the speaker. Press N or use the notes control to show them. Keep anything the audience must see on the slide itself.

Not for now: `pageLayout`, `areas`, and `background` (they take images, which are not drawn yet).

A body page with a link to another page (the target is a page in the same artifact, already inserted):

```json
{"kicker": "これから", "title": "取り込み・整形・集計を 1 本の流れにする", "lead": "詳しい手順は次のページにある",
 "body": [{"type": "row", "arrows": true, "items": [
   {"type": "card", "num": 1, "title": "取り込む", "text": "届いたままの形で残す"},
   {"type": "card", "num": 2, "title": "整える", "text": "型をそろえる"},
   {"type": "card", "num": 3, "title": "集計する", "text": "手順は [次のページ](#page_00000000000000000000000002) で"}]}],
 "takeaway": {"text": "手順を揃えて、取り込みの失敗を朝に見つける", "subtitle": "取り込み・整形・集計をひと続きにする"}}
```

## Choosing components

| What to show | Component |
|---|---|
| Explanatory text, bullets | `text` (paragraphs starting with `- ` become bullets) |
| Items side by side, steps, options | `card` in a `row` or `grid`. Steps: `arrows: true` on the `row`; numbers: `num` or `card` `num` |
| Numbered list (vertical) | `list` |
| Big numbers, one each | `stat` (`value`, `unit`, `caption`) in a `row` |
| Comparing numbers, trends | `bars` (vertical for time; `horizontal: true` for rankings and long names; highlight a bar with `"highlight": true` on its item) |
| Comparing items in a table | `table` (`columnRatios` for column ratios, `headerColumn` makes column 1 a header; on by default) |
| Schedule, phases | `gantt` |
| Code, commands | `code` (with `title` it becomes a terminal window) |
| Flow that branches, merges or loops back (a → b → c with a return arrow, one box feeding two) | `flow`: write `nodes` and `edges`; no coordinates. A straight chain without branches is a `row` with `arrows: true` |
| Architecture diagram | Give `box` or `card` an `id` and connect them with `arrow` `from`/`to`. Place them with `row`, `stack`, `grid`; write `x`/`y` in a `frame` only when nothing else works |
| Small tags (status, a name) | `tag` |

When unsure, put `card`s in a `row`. Fewer components on a page get the point across better than an elaborate diagram.

## Layout and sizes

- Nest `row` (horizontal), `stack` (vertical) and `grid` (`columns` columns). Spacing is `gap` (in); horizontal ratios are `itemRatios` on the `row`.
- Usually do not write width or height; components size themselves from their content. Never write `h` on `row`, `stack`, `grid`, `gantt`, `list`, `flow`, `num`, `arrow`.
- The page is 16:9 (13.333 × 7.5 in). If the body would run past about 8 lines, split the page.
- `frame` requires `h`; components inside it are placed by `x`/`y` (in, from the frame's top left). Use it only for diagrams.

## Markup

Works in component `text`, table cells, `citation`, card/list item `text`, and flow/arrow labels. Page and card titles, card/list item titles, page kickers and leads, and `takeaway` text are plain strings; put links in the body or `citation`.

| Syntax | Meaning |
|---|---|
| `**bold**` | Bold |
| `***emphasis***` | Bold in the accent color (1–2 places per page) |
| `{32:text}` | That text only, at 32pt |
| `[name](https://…)` | Link to a web page |
| Markdown link with target `#page_<id>` | Link to another page of the same artifact, by its page id (see below) |
| `<br>` | Line break inside a paragraph |
| `\n` | Paragraph break. If every paragraph starts with `- `, they become bullets |

### Links between pages

Dahlia issues page ids (`page_…`) when a page is inserted, so a page cannot link to a page inserted in the same call. The order is:

1. Insert the pages in one call and read `inserted_page_ids` in the response.
2. Write the links with `update` in a later call (`update` replaces the page body, so send the whole page again).

A link to a page that does not exist is not rejected. Its page id and target appear in `broken_links`; fix them or remove the link.

## Colors and themes

- Write colors by role. The roles and what each is for:

| Role | Used for |
|---|---|
| `TEXT` | Body text |
| `BACKGROUND` | The ground of a body page |
| `INVERSE` | Dark ground: cover and divider grounds, the conclusion band, table header rows, code boxes |
| `INVERSE_BLOCK` | A block inside a divider |
| `INVERSE_ACCENT` | Emphasis on a dark ground; a divider's subtitle |
| `ON_INVERSE` / `ON_INVERSE_MUTED` | Text on a dark ground / its supporting text and footer |
| `PANEL` | Panels, and every other row of a table |
| `CARD` | Cards and table cells |
| `ACCENT` | Accent fills, numbers, thick lines, and text 18pt or larger |
| `ACCENT_TEXT` | Emphasized text under 18pt (kickers, `***emphasis***`) |
| `ACCENT_SOFT` | A pale accent fill |
| `ON_ACCENT` | Text on an `ACCENT` fill |
| `MUTED` | Supporting text and footers |
| `HEADING` | Headings on the body page, card titles, `tag` text, the first table column |
| `RULE` | Rules and card borders |
| `DECORATION` | Chapter numbers (decoration) |
| `STAGE_GA`, `STAGE_PREVIEW`, `STAGE_OSS`, `STAGE_PUBLIC_PREVIEW`, `ON_STAGE` | Release stage tags (`ON_STAGE` is the tag text; the OSS tag takes `ON_INVERSE`) |

- Text color follows automatically from the fill and the background. Do not add a text color on dark fills.
- Set the look with the header `theme`. The built-in themes are `navy` (default: dark navy cover and dividers, light body pages, red accent; study sessions, technical explanations, proposals), `white` (white body pages, near-black cover; decks unrelated to a company), and `blue` (white pages, dark blue cover, orange highlights; bright proposals for customers). Use only the names the tool accepts.

## Images and icons

- Images are not drawn yet. An `image`, a card or list image, a `background`, or a page layout with an image area shows a placeholder frame. Do not use them. Do not write image URLs or `asset:` paths.
- Icons are Tabler icons only (`tabler:database`, `tabler:cloud`; names from https://tabler.io/icons), on a `card` (`icon`), a `list` (`icon` for every item, or an item's `icon`), or alone (`icon`). Dahlia bundles the set and rejects any other set or an unknown name. Use one icon per idea and keep them the same size across a row.

## Notes

- `speakerNotes` appears with N or the notes control in the slides window. Keep audience-required content on the slide itself.
- `authorNotes` (page and header) is kept for the author. Use it for what the page leaves out.

## Writing rules

These follow the upstream style for Japanese slides. Dahlia does not lint them, so check them yourself.

- Do not end a title with 「。」, or with 「〜ください」「〜します」.
- Slide text does not use です・ます; state things plainly.
- Put a half-width space between Japanese and Latin letters or digits (「3 段で回す」「API と UI」).
- Do not put emoji, long dashes (——), or placeholders such as `TODO` and `XXX` on a page.
- Within a bullet list, either end every item with 「。」 or none.
- Give large numbers a unit, and add `citation` to pages with numbers.
- Avoid empty phrases and hype such as 「〜を実現」「シームレス」「革新的」. Say what changes and how.
- Keep text at 11pt or larger. Do not shrink `fontSize` to fit more text; cut the text or split the page.

## Common mistakes

| Symptom | Fix |
|---|---|
| An error names `raw` | `raw` is not accepted. Use the declarative keys |
| An error names `apiVersion`, `kind`, or `id` on a page | Leave them out; Dahlia adds the file header and ids |
| An error like `知らないキー foo（書けるもの: …）` | Use a key from the list. Each component allows different keys (`row` does not take `h`, etc.) |
| An image or an image layout shows a placeholder frame | Images are not drawn yet; remove them |
| An error says an icon `is not a bundled icon` | Use a `tabler:` name that exists on https://tabler.io/icons |
| `broken_links` lists a page id | The target page does not exist yet. Insert it or remove the link |
| A flow node's text does not fit its column | Shorten the line or break it with `<br>`, or split the flow |
| Title wraps to two lines in the image | Shorten the statement; move details to `lead` or the body |
| Text overflows a box in the image | Cut text or split the page. Do not cram it in by lowering `fontSize` |
| A page shows an error that names an old key | Rewrite that page with `update` using the keys in these references |
