import type { Database } from "bun:sqlite";
import { readSummaryDocument } from "../contract/summary-document";
import { tagKey } from "../contract/meeting-labels";
import type { DocumentPage } from "../contract/library";
import type { Documents } from "./documents";
import { readLabels, saveLabels } from "./meeting-labels";
import { summaryFromMarkdown, summaryMarkdown } from "./summary-markdown";
import { summaryOnlyImages } from "./summary-links";
import { checkSummaryImages, savedStructure, summaryImages } from "./summary-structure";

export class SummaryDocuments {
  constructor(private db: Database, private workspace: string, private documents: Documents) {}

  forDisplay(page: DocumentPage, revision?: string): DocumentPage {
    const version = revision && revision !== page.current ? revision : page.currentVersion;
    const structure = version && savedStructure(this.db, version);
    const imageMarkdown=structure ? summaryMarkdown(structure,true) : undefined;
    const ids=summaryOnlyImages(page.body,structure || undefined);
    return {...page, imageMarkdown, summaryOnlyImages:ids && [...ids],
      summaryImageIds:structure ? summaryImages(structure).map(block => block.screenshot_id) : undefined};
  }

  private current(id: string) {
    const meeting = this.db.query<{title:string}, [string,string]>(`SELECT m.title FROM meetings m
      LEFT JOIN meeting_info info ON info.meeting=m.id WHERE m.id=? AND m.workspace=? AND coalesce(info.trashed,0)=0`).get(id, this.workspace);
    if (!meeting) throw new Error("Unavailable meeting");
    const page = this.documents.read({id, kind:"summary"});
    if (!page.currentVersion || !page.current) return;
    const labels = readLabels(this.db, id);
    const structure = savedStructure(this.db, page.currentVersion);
    const document = structure ?? readSummaryDocument(summaryFromMarkdown(page.currentVersion, meeting.title, page.body));
    checkSummaryImages(this.db, id, document);
    const version = Bun.SHA256.hash(JSON.stringify([id, page.current, meeting.title, labels?.revision, document]), "hex");
    return {page, labels, meeting, document, version};
  }

  read(id: string) {
    const current = this.current(id);
    if (!current) return {};
    return {structured_summary:current.document, summary_version:current.version};
  }

  correct(id: string, expected: string, input: unknown) {
    const document = readSummaryDocument(input);
    return this.db.transaction(() => {
      const current = this.current(id);
      if (!current || expected !== current.version) throw new Error("Summary changed");
      checkSummaryImages(this.db, id, document);
      const changed = JSON.stringify(document) !== JSON.stringify(current.document);
      const {labels, meeting, page} = current;
      let title = meeting.title;
      let description = labels?.description ?? "";
      let version = current.version;
      if (changed) {
        if (document.title.trim() && document.title !== current.document.title) {
          title = document.title.trim();
          this.db.run<[string,string,string]>("UPDATE meetings SET title=? WHERE id=? AND workspace=?", [title, id, this.workspace]);
        }
        if (document.description !== undefined && document.description !== current.document.description) description = document.description.trim();
        const previous = new Set(current.document.tags?.map(tagKey));
        const added = document.tags?.filter(tag => !previous.has(tagKey(tag))) ?? [];
        const tags = [...(labels?.tags ?? []), ...added];
        saveLabels(this.db, id, {description, tags, expected:labels?.revision ?? null});
        const body = summaryMarkdown(document);
        if (!body.trim() && page.body.trim()) throw new Error("Empty summary");
        this.documents.save({id, kind:"summary", base:page.current, body}, "Local MCP", page.source, document);
        version = this.current(id)!.version;
      }
      return {meeting_id:id, summary_version:version, title, description, changed, workspace_export:"not_exported", stale_exports:[]};
    })();
  }
}
