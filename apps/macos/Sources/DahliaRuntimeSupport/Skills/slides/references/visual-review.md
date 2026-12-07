# Looking at the rendered page

`get_slides_image` draws one page as the app draws it (WebP, 960×540 px at 2x, with the bundled renderer and fonts). The write call checks that the JSON compiles, but whether a page reads well and gets its point across shows only in the image.

## Loop

1. After `update_slides`, call `get_slides_image` (`artifact_id`, `page_id`) for each page you changed, one at a time.
2. Go through the per-page checklist and write down what you find, with the page number. Do not fix in the middle of the pass.
3. Fix everything in the JSON, send the changed pages with `update_slides`, and look at them again.
4. When all changed pages pass, go through the whole-deck checklist once.

Always fix the page JSON, never describe a problem away. Check text in the image: the title and lead on one line, no text outside its box, no text on another text.

## Per-page checklist

- **Gets the point across**: reading only the title tells you what the page says. The body backs it up.
- **Title and lead**: each fits on one line.
- **Clipping and overflow**: no text sticks out of a box, card, or the page. No text overlaps other text or shapes.
- **Line breaks**: no break in the middle of a word or number. The last line is not just 1–2 characters.
- **Space**: no large empty area, such as an empty lower half or everything pushed to one side. If a page is sparse, add content or merge it with a neighboring page rather than enlarging components.
- **Crowding**: not so many components that the text looks small. If there are too many, split the page.
- **Emphasis**: the accent color (`***emphasis***`, `"highlight": true` on a bar, `ACCENT` on a card) appears in 1–2 places per page. Too many and nothing stands out.
- **Diagrams**: arrows point the right way and connect the boxes they should. Step numbers follow the order. A `flow` node's lines fit their boxes.
- **Numbers**: they have units, and the page has a source line at the bottom. Chart values match the numbers in the text.
- **Tables**: column widths fit the contents, and no cell has a single character wrapped to the next line.
- **Links**: a link to another page reads as a link, and `broken_links` in the last response is empty.

## Whole-deck checklist

- Page 1 is the cover, and a long deck has a divider for each chapter.
- Reading only the titles in order, the story holds together.
- Titles are consistent in ending and length (not a jumble of full statements and noun phrases).
- The same kind of content uses the same component (not cards on one page and bullets on another).
- Not too many similar pages in a row.
- `get_slides` shows the page order you intended and the expected page count.

## Common problems and fixes

| Problem in the image | Fix |
|---|---|
| The title wraps to two lines | Shorten the statement; move details to `lead` or the body |
| Body text runs past the bottom | Cut text, or split the page. Do not cram it in by lowering `fontSize` |
| A card or box is too narrow for its text | Widen it with `itemRatios` on the `row`, or cut the text |
| A text block is hard to read on a fill | Remove the text color and let the fill decide it. Use a different role for the fill, such as `PANEL` or `INVERSE` |
| Arrows are off or cross boxes | Connect both ends by `id`, and lay the boxes out with `arrows: true` on a `row`; in a `flow`, let the layout route them |
| A page is almost empty | Add content, or merge it with a neighboring page |

When handing back to the user, say which pages you checked, what you fixed, and anything you left on purpose.
