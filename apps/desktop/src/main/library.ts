import type { Handlers } from "../contract/request";
import type { WorkspaceChange } from "../contract/workspace";
import type { LibraryRequests } from "../contract/library";
import type { Store } from "../storage/store";
import type { Meetings } from "./meetings";
import { summaryImageLink } from "../contract/summary-image-link";
import { requireCanvas, saveCanvas } from "./canvas-board";

function timestamp(ms: number) {
  const pad = (value:number, digits = 2) => String(Math.floor(value)).padStart(digits,"0");
  return `${pad(ms/3600000)}:${pad(ms/60000%60)}:${pad(ms/1000%60)},${pad(ms%1000,3)}`;
}

export function exportText(store: Pick<Store,"details"|"documents">, {id,format}: LibraryRequests["exportText"]["params"], purpose: "export" | "context" | "summary" = "export", exportedSummary?:string) {
  const {meeting,metadata,shots} = store.details(id);
  if (!meeting) throw new Error("会議が見つかりません。");
  const lines = store.documents.transcript(id);
  const first = lines[0]?.created ?? 0;
  if (format === "srt" && (!lines.length || lines.some(line => line.startMs === null || line.endMs === null))) {
    throw new Error("字幕には時刻付きの文字起こしが必要です。");
  }
  const text = lines.map(({created,startMs,endMs,source,text},index) => {
    const offset = created-first;
    const speaker = source === "mic" ? "マイク" : source === "system" ? "Mac" : "";
    if (format === "srt") return `${index+1}\n${timestamp(offset+startMs!)} --> ${timestamp(offset+endMs!)}\n${text}\n`;
    return [startMs === null ? "" : timestamp(offset+startMs).slice(0,-4),speaker,text].filter(Boolean).join(" ");
  }).join("\n");
  if (format !== "markdown") return text;
  const sections = ["# "+meeting.title, new Date(meeting.created).toISOString(), metadata?.participants];
  const captions = shots.filter(shot => !shot.hidden && shot.caption).reverse()
    .map(shot=>purpose==="summary" ? `${summaryImageLink(shot.id)} · ${shot.caption}` : shot.caption).join("\n");
  const labels = purpose === "export" ? metadata?.labels : undefined;
  for (const [label,body] of [["説明",labels?.description],["タグ",labels?.tags.join("、")],
    ["要約",exportedSummary ?? (purpose !== "summary" && store.documents.read({id,kind:"summary"}).body)],["メモ",meeting.note],
    ["スクリーンショット",captions],["文字起こし",text]]) if (body) sections.push(`## ${label}\n\n${body}`);
  return sections.filter(Boolean).join("\n\n");
}

export function libraryRequests(store: Pick<Store,"details"|"documents"|"library"|"restoreNoteCopy"|"preferences"|"summaryDocuments">, meetings: Pick<Meetings, "active" | "materializeMeeting">, changed: (change: WorkspaceChange) => void,
  drawing:(id:string)=>boolean=()=>false): Handlers<LibraryRequests> {
  const {library,documents} = store;
  const searches = new Map<string, AbortController>();
  async function latest<Result>(channel: string | undefined, run: (signal: AbortSignal) => Promise<Result>) {
    const controller = new AbortController();
    if (channel) {
      searches.get(channel)?.abort();
      searches.set(channel, controller);
    }
    try { return await run(controller.signal); }
    finally { if (channel && searches.get(channel) === controller) searches.delete(channel); }
  }
  function idle(id:string) {
    if (meetings.active?.meeting === id) throw new Error("録音または文字起こしが完了してから操作してください。");
  }
  return {
    restoreNoteCopy: request => {
      const result = store.restoreNoteCopy(request);
      if (result.status === "saved") changed({kind: "meeting", id: result.id});
      return result;
    },
    recents: () => library.recents(),
    searchTags: input => latest("exact" in input ? "resolveTags" : "suggestTags", signal => library.searchTags(input, signal)),
    projectActivity: () => library.projectActivity(),
    projectMeetings: input => library.projectMeetings(input),
    projectMonth: input => library.projectMonth(input),
    search: async ({surface, imageOffset, projectOffset, ...filter}) => {
      if (surface && surface !== "sidebar" && surface !== "references") throw new Error("検索条件を確認してください。");
      const settings = filter.query && store.preferences.read();
      const sidebar = surface === "sidebar" ? {imageOffset, projectOffset} : undefined;
      return latest(surface, signal => library.searchInteractive(filter, settings && settings.customRanking ? settings.searchWeights : undefined, signal, sidebar));
    },
    project: data => {
      const id = library.project(data);
      changed({kind:"projects"});
      return id;
    },
    removeProject: ({id, expected}) => { library.removeProject(id, expected); changed({kind:"projects"}); },
    pinProject: input => { library.pinProject(input); changed({kind:"projects"}); },
    reviewMeetings: ({ids}) => library.reviewMeetings(ids),
    organizeMeetings: request => {
      if (request.action?.kind === "trash" && Array.isArray(request.expected) && request.expected.length <= 100) {
        for (const row of request.expected) idle(row?.id);
      }
      const ids = library.organizeMeetings(request);
      if (ids.length) changed({kind:"meetings", ids});
    },
    organize: data => {
      if (data.trashed) idle(data.id);
      meetings.materializeMeeting(data.id);
      library.organize(data);
      changed({kind:"meeting",id:data.id});
    },
    document: data => {
      const page = documents.read(data);
      return data.kind === "summary" ? store.summaryDocuments.forDisplay(page, data.revision) : page;
    },
    saveDocument: async data => {
      meetings.materializeMeeting(data.id);
      const saved = data.kind==="canvas" ? await saveCanvas(store,data,"編集") : documents.save(data);
      changed({kind:data.kind === "canvas" ? "canvas" : "content",id:data.id});
      return data.kind === "summary" ? store.summaryDocuments.forDisplay(saved) : saved;
    },
    deleteCanvas: data => {
      if (drawing(data.id)) throw new Error("生成が進行中です。");
      requireCanvas(store,data.id,data.base);
      documents.deleteCanvas(data);
      changed({kind:"canvas",id:data.id});
    },
    restoreTranscript: data => { idle(data.id); documents.restore(data); changed({kind:"content",id:data.id}); },
    correctLine: data => { idle(data.id); documents.correct(data); changed({kind:"content",id:data.id}); },
    annotate: data => { documents.annotate(data); changed({kind:"content",id:data.id}); },
    deleteShots: data => { idle(data.id); documents.deleteShots(data); changed({kind:"content",id:data.id}); },
    exportText: data => exportText(store,data),
  };
}
