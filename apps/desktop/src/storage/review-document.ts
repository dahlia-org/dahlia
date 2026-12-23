import type { ReviewDocument, ViewSource } from "../contract/agent-views";

export type ReviewReport = {title:string; body:string};
export type ReviewState = {checkpoint?:number; waiting:string[]; pending?:ReviewReport & {task:string}};
export type ReviewFile = {body:string; version:string|null; state:ReviewState};

const marker = "<!-- dahlia-review:";
const invalid = () => new Error("継続リストの本文または末尾の保存情報を確認してください。");

export function validReport(value:unknown): value is ReviewReport {
  if (!value || typeof value !== "object" || !("title" in value) || !("body" in value)) return false;
  const {title,body} = value;
  return typeof title === "string" && !!title.trim() && title.length <= 200 && !/\p{Cc}/u.test(title) &&
    typeof body === "string" && !!body.trim() && body.length <= 16000;
}

function checkState(state:ReviewState) {
  if (!state || (state.checkpoint !== undefined && !Number.isSafeInteger(state.checkpoint)) ||
      !Array.isArray(state.waiting) || state.waiting.some(id => typeof id !== "string" || !id || id.length > 256) ||
      new Set(state.waiting).size !== state.waiting.length || (state.pending !== undefined &&
        (!validReport(state.pending) || typeof state.pending.task !== "string" || !state.pending.task))) throw invalid();
}

export function parseReview(source?:ViewSource | null):ReviewFile {
  const version = source?.version ?? null;
  const text = source?.body ?? "";
  const offset = text.indexOf(marker);
  if (offset < 0) return {version, body:text, state:{waiting:[]}};
  const match = /^<!-- dahlia-review:1 ([A-Za-z0-9+/]+=*) -->\s*$/.exec(text.slice(offset));
  if (!match) throw invalid();
  let state:ReviewState;
  try { state = JSON.parse(Buffer.from(match[1]!, "base64").toString("utf8")); }
  catch { throw invalid(); }
  checkState(state);
  return {version, body:text.slice(0,offset).replace(/\r?\n\r?\n$/, ""), state};
}

export function serializeReview(body:string, state:ReviewState) {
  checkState(state);
  if (typeof body !== "string" || body.includes(marker) || body.includes("\0")) throw invalid();
  const content = `${body}\n\n${marker}1 ${Buffer.from(JSON.stringify(state)).toString("base64")} -->\n`;
  if (Buffer.byteLength(content) > 4*1024*1024) throw invalid();
  return content;
}

export function visibleReview({body,version,state}:ReviewFile):ReviewDocument {
  return {body,version,checkpoint:state.checkpoint,waiting:state.waiting.length,undelivered:!!state.pending};
}
