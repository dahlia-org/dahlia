# Designing a Canvas people can read

Start with `flow`. Use titled groups for topics and arrows for relationships such as causes, dependencies or handoffs.
A flow can have no edges. Independent groups then read like areas of a whiteboard.

## Live whiteboard · keep the discussion visible

Keep a short overview card visible at fit. Use the meeting's own terms for topic headings so a reader can find the
detail behind each point. Keep the order and IDs of existing groups stable as the discussion moves between them.

For example, a team is deciding when to launch a pilot.

- **Overview** — 「試験導入の時期を決める｜議論中：対象店舗｜未決：サポート体制」
- **Schedule** — 「4月案：繁忙期前に検証できる」「6月案：研修期間を確保できる」
- **Support** — 「未確認：週末の問い合わせを誰が受けるか」

When the team chooses June, update the overview and mark the existing cards 「決定：6月」 and 「見送り：4月」.
Keep both reasons and the open support question. If the last utterance names the weekend owner, update that card
and the overview in the same snapshot. Leave the rest in place when recording stops.

In a saved or requested `mindmap`, keep the rooted tree. For example, update the pilot root card with the overview
and connect a new Support group to that root. Only the notes inside a `flow` group can be disconnected in this
example. Give each branch one parent and mention secondary relationships in text.

## Flow · follow a case

- In a procedure, action titles name the work and outgoing labels name the alternatives. For example, consider a book available at one or more branches. 「自館にあり」 and 「他館のみ」 still make sense when the preceding question is off screen. Both routes lead to 「取り置く」. The dashed 「再送」 arrow ends at the actual retry target. Color reinforces a distinction already visible in words and line style.
- In an architecture diagram, read each connection as a statement. “Catalog → queries → inventory” points from caller to service. “Inventory → sends stock levels to → catalog” points the other way. A vague “uses” hides the difference. A frame can identify the owning system, while a line to a specific member identifies the endpoint. A line to the frame leaves that endpoint open.
- Continuity matters along the route a person has to follow. Trace it through every crossing, including the return. A short local flow in another direction can keep a loop together. A frame adds distance and can move unrelated lines. Where a line crosses a label, compare the same facts with a different group boundary or direction.
- A small jog can come from the boxes themselves. In the notification group, the shorter title 「宛先を直す」 narrows the card and adds two bends. 「送信先を直す」 gives both cards the same width and straightens the route. A shared `w` can also align peers at the cost of extra space or wrapping.

## Whiteboard · sort without inventing a sequence

A note that people may discuss, regroup or revise alone benefits from its own card and stable ID. A group title names what the notes share. In a usability study, opening the inbox is an observation. Expecting a confirmation is a hypothesis. Card titles keep that distinction visible even in a monochrome crop.

The root uses `flow` with no edges, so the layout packs the groups without implying a path. Changing `direction` cannot guarantee the order of disconnected notes. An arrow added just to force the order would suggest a relationship.

When two classifications compete, a frame can show one and a short label on each card can show the other. For repeated lookups across both dimensions, a `table` makes the intersections explicit at the cost of individually selectable cards.

## Check the rendered answer

**At fit**, can a first-time reader locate the root, entry step or relevant group? Increasing every font size also grows the drawing and can make the viewer zoom out. Check a static image at its delivery size. In interactive HTML, short landmarks can guide readers to detail they zoom into. The viewer reserves room for controls, so the zoom shown at fit can be lower than the image dimensions suggest. The `scale` in the render result is the raster resolution in pixels per point.

**At reading size**, cover the explanation and answer the question from the image. Why did the team choose June? After 「宛先不明」, where does the retry land? Did anyone actually observe a message arriving? Check against the source, including what remains unknown. A crop can cut off a connector or its label even when both endpoints are in the group. Trace the full connection and read its label on the whole board.

## Evidence and limits

- [Novak and Cañas](https://cmap.ihmc.us/Publications/ResearchPapers/TheoryUnderlyingConceptMapsHQ.pdf) describe a focus question and meaningful linking phrases for concept maps. A concept map can include cross-links that a Canvas mind map cannot. [Burch et al.](https://joules.de/files/burch_evaluation_2011.pdf) tested finding common ancestors in trees. That task transfers here, while their layouts differ from this two-sided tree.
- [Heiser and Tversky](https://pubmed.ncbi.nlm.nih.gov/21702825/) found that arrows changed how people explained mechanical diagrams. [Ware et al.](https://www.cs.kent.edu/~jmaletic/cs63903/papers/Ware02.pdf) studied continuity and crossings along shortest paths in graphs. Neither measured reading times for these boards.
- [Palmer](https://pubmed.ncbi.nlm.nih.gov/1516361/) demonstrated perceptual grouping by enclosure. [GOV.UK’s research guidance](https://www.gov.uk/service-manual/user-research/analyse-a-research-session) separates observed behavior from interpretation. [C4 notation](https://c4model.com/diagrams/notation) connects relationship labels to direction and intent.
- [Shneiderman](https://drum.lib.umd.edu/items/155a868e-fb83-4115-9899-9187ea8c0498) distinguishes overview and detail tasks. [W3C’s guidance on color](https://www.w3.org/WAI/WCAG22/Understanding/use-of-color.html) explains why meaning also needs a visible cue independent of hue.
