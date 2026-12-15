# Designing a Canvas people can read

The same library reservation can be a checklist, a procedure or a set of research notes. Even a simple tree can describe either a classification or a sequence of decisions. What should following a line mean?

| Reader's question | What the drawing makes visible | Layout |
|---|---|---|
| Which details belong to pickup? | A topic branches into categories. Following a leaf inward reveals its parent. | Mind map |
| What happens if the email bounces? | Arrows carry a sequence. A condition selects a route, which can rejoin an earlier step. | Flow with a retry |
| What did we see, and what are we guessing? | Titled groups collect related notes. The notes can be peers without an order. | Whiteboard without edges |

## Context that changes the drawing

The handoff belongs in the request, outside the Canvas JSON. These briefs describe different views of the same service.

> Readers want to find pickup details on a printed checklist. Keep each field separately editable. Use a mind map with no priority among categories.

> New library staff need to trace a failed notification on a laptop without zooming. Keep both ways of obtaining a book, the shared hold step and the return to sending. The board flows right. The notification group may flow down.

An unspecified layout leaves room to choose. A missing relationship can change the answer. If two arrows arrive at a box, does either suffice or must **both** finish? A join alone cannot say. Put the known rule in the receiving card, or clarify the ambiguity if it matters.

If a requested mind map needs a shared child, a tree can mention the second relationship in text. A flow can show both connections to one selectable item. Silently duplicating the item can imply two exist.

## Mind map · find the parent

- A root like 「予約の確認項目」 gives every branch a meaning even in an exported image, where `name` is absent. Siblings that answer the same question are easy to scan. 「本の情報」「受け取り」 name topics. 「メールを送る」 would introduce a step among them.
- Branches on the left run **outward to the left**. Root size or fill makes the starting point easy to recover. Matching parent styles distinguish categories from leaves. Left and right carry no inherent priority or sequence.
- In each `mindmap` scope the order of **edges leaving the root** assigns branches right, left, right, left. If one side is tall, putting two tall branches first puts them on opposite sides. Compare their rendered heights, since wrapped text and groups also take space. Reordering has a cost on a familiar board where readers remember locations.
- One long edge label can increase spacing throughout the tree. When every branch says “includes”, the parent can express that once. A label that changes the relationship earns its space. A list inside a card saves branches but loses separate targets for selection and connectors.

## Flow · follow a case

- In a procedure, action titles name the work and outgoing labels name the alternatives. The example covers books held by at least one branch. 「自館にあり」 and 「他館のみ」 still make sense when the preceding question is off screen. Both routes lead to 「取り置く」. The dashed 「再送」 arrow ends at the actual retry target. Color reinforces a distinction already visible in words and line style.
- In an architecture diagram, read each connection as a statement. “Catalog → queries → inventory” points from caller to service. “Inventory → sends stock levels to → catalog” points the other way. A vague “uses” hides the difference. A frame can identify the owning system, while a line to a specific member identifies the endpoint. A line to the frame leaves that endpoint open.
- Continuity matters along the route a person has to follow. Trace it through every crossing, including the return. A short local flow in another direction can keep a loop together. A frame adds distance and can move unrelated lines. Where a line crosses a label, compare the same facts with a different group boundary or direction.
- A small jog can come from the boxes themselves. In the notification group, the shorter title 「宛先を直す」 narrows the card and adds two bends. 「送信先を直す」 gives both cards the same width and straightens the route. A shared `w` can also align peers at the cost of extra space or wrapping.

## Whiteboard · sort without inventing a sequence

A note that people may discuss, regroup or revise alone benefits from its own card and stable ID. A group title names what the notes share. In the example, opening the inbox is an observation. Expecting a confirmation is a hypothesis. Card titles keep that distinction visible even in a monochrome crop.

The root uses `flow` with no edges, so the layout packs the groups without implying a path. Changing `direction` cannot guarantee the order of disconnected notes. An arrow added just to force the order would suggest a relationship.

When two classifications compete, a frame can show one and a short label on each card can show the other. For repeated lookups across both dimensions, a `table` makes the intersections explicit at the cost of individually selectable cards.

## Check the rendered answer

**At fit**, can a first-time reader locate the root, entry step or relevant group? Increasing every font size also grows the drawing and can make the viewer zoom out. Check a static image at its delivery size. In interactive HTML, short landmarks can guide readers to detail they zoom into. The viewer reserves room for controls, so the zoom shown at fit can be lower than the image dimensions suggest. The `scale` in the render result is the raster resolution in pixels per point.

**At reading size**, cover the explanation and answer the question from the image. Which parent do 「休館日」 and 「取り置き期限」 share? After 「宛先不明」, where does the retry land? Did anyone actually observe a message arriving? Check against the source, including what remains unknown. A crop can cut off a connector or its label even when both endpoints are in the group. Trace the full connection and read its label on the whole board.

## Evidence and limits

- [Novak and Cañas](https://cmap.ihmc.us/Publications/ResearchPapers/TheoryUnderlyingConceptMapsHQ.pdf) describe a focus question and meaningful linking phrases for concept maps. A concept map can include cross-links that a Canvas mind map cannot. [Burch et al.](https://joules.de/files/burch_evaluation_2011.pdf) tested finding common ancestors in trees. That task transfers here, while their layouts differ from this two-sided tree.
- [Heiser and Tversky](https://pubmed.ncbi.nlm.nih.gov/21702825/) found that arrows changed how people explained mechanical diagrams. [Ware et al.](https://www.cs.kent.edu/~jmaletic/cs63903/papers/Ware02.pdf) studied continuity and crossings along shortest paths in graphs. Neither measured reading times for these boards.
- [Palmer](https://pubmed.ncbi.nlm.nih.gov/1516361/) demonstrated perceptual grouping by enclosure. [GOV.UK’s research guidance](https://www.gov.uk/service-manual/user-research/analyse-a-research-session) separates observed behavior from interpretation. [C4 notation](https://c4model.com/diagrams/notation) connects relationship labels to direction and intent.
- [Shneiderman](https://drum.lib.umd.edu/items/155a868e-fb83-4115-9899-9187ea8c0498) distinguishes overview and detail tasks. [W3C’s guidance on color](https://www.w3.org/WAI/WCAG22/Understanding/use-of-color.html) explains why meaning also needs a visible cue independent of hue.
