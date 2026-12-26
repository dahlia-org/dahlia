import type { InputId } from "../contract/ids";
import type { Database } from "bun:sqlite";
import { sidebarPageSize, type Filter, type ImageHit, type LibraryResults, type Meeting, type SidebarOffsets } from "../contract/library";
import { defaultWeights, searchTerms, type SearchField, type SearchWeights } from "../contract/search";
import { MeetingMatch, RankedPage, type ImageField } from "./search-ranking";
import type { LexicalMatches } from "./search-lexicon";
import { rankImage, searchProjects, type SearchImage } from "./sidebar-search";
import { meetingFields } from "./search-sources";
import { hasSelectedTag, projectSelection, selectedTagKeys } from "./search-facets";

export type SearchOptions = {attendee?: string; projectName?: string; limit?: number; simple?: boolean};
type Candidate = Meeting & {position: number; tags: string | null};
type FieldCollector = {
  add(field: SearchField, text: string | null, image?: ImageField): void;
  image?: (row: SearchImage) => void;
};

function* addMedia(db: Database, id: string, match: FieldCollector, weights: SearchWeights) {
  if (weights.transcript) {
    const revisions = db.query<{revision: string}, [InputId<"meeting">]>(`SELECT t.current_revision revision
      FROM recordings r JOIN transcripts t ON t.recording=r.id WHERE r.meeting=?
      ORDER BY coalesce(r.started,r.created) DESC,r.rowid DESC`).all(id);
    const segments = db.query<{ordinal:number; text:string}, [string,number]>(`SELECT ordinal,text FROM transcript_segments
      WHERE revision=? AND ordinal>? ORDER BY ordinal LIMIT 128`);
    for (const {revision} of revisions) {
      let cursor = -1;
      while (true) {
        const rows = segments.all(revision, cursor);
        for (const row of rows) match.add("transcript", row.text);
        if (rows.length < 128) break;
        cursor = rows.at(-1)!.ordinal;
        yield;
      }
    }
  }
  if (!weights.image && !match.image) return;
  const images = db.query<SearchImage & {position: number}, [InputId<"meeting">,number,number]>(`SELECT s.rowid position,s.id,s.created,
    s.offset_ms offsetMs,a.caption,e.recognized_text recognized FROM screenshots s
    LEFT JOIN shot_info a ON a.shot=s.id LEFT JOIN shot_edits e ON e.shot=s.id
    WHERE s.meeting=? AND coalesce(a.hidden,0)=0 AND (s.created,s.rowid)<(?,?)
    ORDER BY s.created DESC,s.rowid DESC LIMIT 32`);
  let created = Number.MAX_SAFE_INTEGER, position = Number.MAX_SAFE_INTEGER;
  while (true) {
    const rows = images.all(id, created, position);
    for (const row of rows) {
      match.image?.(row);
      match.add("image", row.recognized, {id: row.id, source: "ocr"});
      match.add("image", row.caption, {id: row.id, source: "caption"});
    }
    if (rows.length < 32) return;
    ({created, position} = rows.at(-1)!);
    yield;
  }
}

function candidatePage(db: Database, workspace: string, filter: Filter, options: SearchOptions) {
  const {attendee = "", projectName = ""} = options;
  const {series, favorite, trash, from = -8640000000000000, until = 8640000000000000} = filter;
  const projects = projectSelection(filter);
  const candidates = db.query<Candidate, [string,number,number,number,number,string,string,string,string,string,number|null,number,number,number]>(`
    SELECT m.rowid position,m.id,m.title,m.created,CASE WHEN ?14 THEN labels.tags END tags FROM meetings m
    LEFT JOIN meeting_info i ON i.meeting=m.id LEFT JOIN calendar_links c ON c.meeting=m.id
    LEFT JOIN meeting_labels labels ON labels.meeting=m.id
    WHERE m.workspace=?1 AND coalesce(i.trashed,0)=?2 AND (?3=0 OR i.favorite=1)
      AND m.created>=?4 AND (m.created,m.rowid)<(?5,?11) AND (?6='' OR c.series=?6)
      AND (?8='' OR (c.attendees IS NULL AND instr(lower(c.participants),lower(?8))) OR EXISTS (
        SELECT 1 FROM json_each(checked_attendees(c.attendees)) person WHERE instr(lower(json_extract(person.value,'$.email')),lower(?8))
          OR instr(lower(json_extract(person.value,'$.displayName')),lower(?8))))
      AND (?7='' OR m.project_id IN (SELECT value FROM json_each(?7)))
      AND (?9='' OR EXISTS(SELECT 1 FROM projects p WHERE p.id=m.project_id AND p.workspace=?1 AND p.name=?9 COLLATE NOCASE))
      AND (?10='' OR instr(lower(m.title),lower(?10)) OR instr(lower(c.title),lower(?10))
        OR instr(lower(labels.description),lower(?10)) OR EXISTS(SELECT 1 FROM json_each(checked_tags(labels.tags)) WHERE instr(lower(value),lower(?10))))
      ORDER BY m.created DESC,m.rowid DESC LIMIT ?12 OFFSET ?13`);
  const literal = options.simple ? filter.query?.trim() ?? "" : "";
  const params = [series ?? "", projects, attendee, projectName, literal] as const;
  // A null rowid excludes the entire upper-bound timestamp on the first page.
  return (limit: number, offset = 0, after?: Candidate) =>
    candidates.all(workspace, Number(!!trash), Number(!!favorite), from, after?.created ?? until, ...params,
      after?.position ?? null, limit, offset, Number(!!filter.tags?.length));
}

export function* searchBatches(db: Database, workspace: string, filter: Filter = {}, options: SearchOptions = {},
  tags = selectedTagKeys(filter.tags)) {
  const page = candidatePage(db, workspace, filter, options);
  let after: Candidate | undefined;
  while (true) {
    const rows = page(16, 0, after);
    yield tags.size ? rows.filter(row => hasSelectedTag(row.tags, tags)) : rows;
    if (rows.length < 16) return;
    after = rows.at(-1);
  }
}

function* recentMeetings(db: Database, workspace: string, filter: Filter, options: SearchOptions, offset: number, limit: number) {
  const items: Meeting[] = [];
  const tags = selectedTagKeys(filter.tags);
  const batches = tags.size ? searchBatches(db, workspace, filter, options, tags)
    : [candidatePage(db, workspace, filter, options)(limit + 1, offset)];
  let skip = tags.size ? offset : 0;
  for (const rows of batches) {
    for (const {id, title, created} of rows) {
      if (skip) { skip--; continue; }
      if (items.length === limit) return {items, more: true};
      items.push({id, title, created});
    }
    if (tags.size) yield;
  }
  return {items, more: false};
}

export function* readSearchFields(db: Database, {id}: Pick<Meeting, "id">, match: FieldCollector,
  weights = defaultWeights, published = false) {
  const row = meetingFields(db, id, published);
  if (!row) return;
  match.add("title", row.title ?? null);
  match.add("event", row.event ?? null);
  match.add("labels", row.labels ?? null);
  match.add("summary", row.summary ?? null);
  if (published) return;
  match.add("participants", row.participants ?? null);
  match.add("note", row.note ?? null);
  match.add("canvas", row.canvas ?? null);
  yield* addMedia(db, id, match, weights);
}

export function* searchMeetings(db: Database, workspace: string, filter: Filter, scope: "all" | "published",
  options: SearchOptions, weights = defaultWeights, sidebar?: SidebarOffsets, words?: LexicalMatches): Generator<void, LibraryResults> {
  const {limit = 100} = options;
  const {query = "", from = -8640000000000000, until = 8640000000000000, offset = 0} = filter;
  const {imageOffset = 0, projectOffset = 0} = sidebar ?? {};
  if (typeof query !== "string" || query.length > 1024 || ![from, until, offset, limit, imageOffset, projectOffset].every(Number.isSafeInteger) ||
      offset < 0 || imageOffset < 0 || projectOffset < 0 || limit < 1 || limit > 100 || from > until) throw new Error("検索条件を確認してください。");
  const terms = options.simple ? [] : searchTerms(query);
  if (!terms.length) return yield* recentMeetings(db, workspace, filter, options, offset, limit);
  const published = scope === "published";
  const ranked = new RankedPage(offset, limit);
  const images = sidebar && !published && !filter.trash ? new RankedPage<ImageHit>(imageOffset, sidebarPageSize) : undefined;
  for (const rows of searchBatches(db, workspace, filter, options)) {
    for (const {id, title, created} of rows) {
      const meeting = {id, title, created};
      const match = new MeetingMatch(terms, weights, id, words);
      const collector: FieldCollector = images ? {
        add: (field, text, image) => match.add(field, text, image),
        image: row => images.add(rankImage(meeting, row, terms, words)),
      } : match;
      yield* readSearchFields(db, meeting, collector, weights, published);
      ranked.add(match.result(meeting, published));
    }
    if (rows.length === 16 || filter.tags?.length) yield;
  }
  const results: LibraryResults = ranked.page();
  if (images) {
    results.images = images.page();
    if (!filter.favorite && !filter.series && !filter.project && !filter.projects?.length && !filter.tags?.length && filter.from == null && filter.until == null) {
      results.projects = yield* searchProjects(db, workspace, terms, projectOffset, words);
    }
  }
  return results;
}
