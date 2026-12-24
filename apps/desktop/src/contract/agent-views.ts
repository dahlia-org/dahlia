import type { Request } from "./request";

export type AgentView = {name:{ja:string;en:string};path:string;command?:string;preview?:string};
export type ViewCatalog = {views:AgentView[];revision:string};
export type ViewRegistration = {id:string;revision:string;previous?:string;view?:AgentView};
export type AgentFile = {id:string;path:string;version?:string};
export type ViewSource = {body:string;version:string};
export const reviewPath = "work/action-items.md";
export type ReviewDocument = {body:string; version:string|null; checkpoint?:number; waiting:number; undelivered:boolean};
export type ViewRequests = {
  reviewDocument:Request<{id:string},ReviewDocument>;
  saveReviewDocument:Request<{id:string;body:string;version:string|null},ReviewDocument>;
  agentViewCatalog:Request<{id:string},ViewCatalog>;
  agentHome:Request<{id:string},ViewCatalog & {conflicts:string[]}>;
  agentSkills:Request<{id:string},{folder:string;path:string;items:{name:string;description:string}[];skipped:string[]}>;
  openAgentSkills:Request<{id:string}>;
  revealAgent:Request<{id:string}>;
  registerView:Request<ViewRegistration>;
  agentFile:Request<AgentFile,ViewSource|null>;
  showAgentView:Request<{id:string;path:string}>;
  launchAgentView:Request<{id:string;path:string;revision:string}>;
  openViewLink:Request<{href:string}>;
};

export function documentPath(path:string) {
  if (typeof path!=="string" || path.length>1024 || !/^(work|views)\//.test(path) || !/\.(html?|md|markdown)$/i.test(path) ||
      /[\\?#:\x00-\x1f\x7f]/.test(path) || path.split("/").some(part=>!part || part.startsWith("."))) {
    throw new Error("work/ または views/ 配下の HTML・Markdown を指定してください。");
  }
  return path;
}

export function relativeDocument(current:string,href:string) {
  if (!href || /^[\\/]|^[a-z]+:/i.test(href) || /[\\\x00-\x1f]/.test(href)) throw new Error("相対リンクを指定してください。");
  const origin=current.split("/")[0];
  const resolved=new URL(href,"https://local.invalid/"+current.split("/").map(encodeURIComponent).join("/"));
  const path=decodeURIComponent(resolved.pathname.slice(1));
  if (resolved.origin!=="https://local.invalid" || !path.startsWith(origin+"/")) throw new Error("表示範囲外です。");
  return documentPath(path);
}
