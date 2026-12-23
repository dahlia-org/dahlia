import type { Database } from "bun:sqlite";
import { sidebarPageSize, type ImageHit, type Meeting, type ProjectHit } from "../contract/library";
import { normalizeSearch } from "../contract/search";
import { matchPreview, RankedPage } from "./search-ranking";
import type { LexicalMatches } from "./search-lexicon";

export type SearchImage = {
  id: string; created: number; offsetMs: number | null; recognized: string | null; caption: string | null;
};

function literalImage(image: SearchImage, terms: string[]) {
  const recognized = normalizeSearch(image.recognized ?? "");
  const caption = normalizeSearch(image.caption ?? "");
  let evidence: {source: ImageHit["source"]; text: string; index: number; term: string} | undefined;
  let score = 0;
  for (const term of terms) {
    const index = recognized.indexOf(term);
    if (index >= 0) {
      score += 1;
      if (evidence?.source !== "ocr") evidence = {source: "ocr", text: image.recognized!, index, term};
    } else {
      const captionIndex = caption.indexOf(term);
      if (captionIndex < 0) return;
      score += 0.4;
      evidence ??= {source: "caption", text: image.caption!, index: captionIndex, term};
    }
  }
  if (evidence) return {score, evidence};
}

function lexicalImage(image: SearchImage, words?: LexicalMatches) {
  const ocr = words?.lookup(image.id, "ocr", image.recognized);
  const caption = words?.lookup(image.id, "caption", image.caption);
  const counts = ocr?.counts ?? caption?.counts;
  if (!counts) return;
  let score = 0;
  for (const index of counts.keys()) {
    if (ocr?.counts[index]) score += 1;
    else if (caption?.counts[index]) score += 0.4;
    else return;
  }
  const source: ImageHit["source"] = ocr ? "ocr" : "caption";
  return {score, evidence: {source, ...(ocr ?? caption!)}};
}

export function matchImage(image: SearchImage, terms: string[], words?: LexicalMatches) {
  return literalImage(image, terms) ?? lexicalImage(image, words);
}

export function rankImage(meeting: Meeting, image: SearchImage, terms: string[], words?: LexicalMatches) {
  const match = matchImage(image, terms, words);
  if (!match) return;
  const {score, evidence} = match;
  const hit: ImageHit = {...meeting, shot: image.id, captured: image.created, offsetMs: image.offsetMs,
    source: evidence.source, ...matchPreview(evidence)};
  return {score, hit};
}

export function* searchProjects(db: Database, workspace: string, terms: string[], offset: number, words?: LexicalMatches) {
  const ranked = new RankedPage<ProjectHit>(offset, sidebarPageSize);
  const projects = db.query<{id: string; name: string}, [string, string]>(`SELECT id,name FROM projects
    WHERE workspace=? AND name>? ORDER BY name LIMIT 64`);
  let cursor = "";
  while (true) {
    const rows = projects.all(workspace, cursor);
    for (const {id, name} of rows) {
      const normalized = normalizeSearch(name);
      const literal = terms.every(term => normalized.includes(term));
      const lemma = !literal ? words?.lookup(id, "name", name) : undefined;
      if (!literal && !lemma?.counts.every(Boolean)) continue;
      const term = lemma?.term ?? terms[0]!;
      const index = lemma?.index ?? normalized.indexOf(term);
      const {matchText} = matchPreview({text: name, index, term});
      const score = normalized === terms.join(" ") ? 3 : index === 0 ? 2 : 1;
      ranked.add({score, hit: {id, name, matchText}});
    }
    if (rows.length < 64) return ranked.page();
    cursor = rows.at(-1)!.name;
    yield;
  }
}
