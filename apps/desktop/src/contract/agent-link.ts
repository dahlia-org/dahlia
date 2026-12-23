import { documentPath } from "./agent-views";
import { appScheme, linkIdentifier } from "./app-link";
import type { Request } from "./request";

export type AgentLink = {id:string;path?:string};
export type OpenAgentLink = {openAgentLink:Request<{href:string}>};
export type CopyAgentLink = {copyAgentLink:Request<AgentLink>};

export function agentLink({id,path}:AgentLink) {
  if (!linkIdentifier.test(id)) throw new Error("Agent が見つかりません。");
  const target=path===undefined ? "chat" : `view/${documentPath(path).split("/").map(encodeURIComponent).join("/")}`;
  return `${appScheme}://agents/${id.toLowerCase()}/${target}`;
}

export function parseAgentLink(href:string,source:"app"|"chat"="app"):AgentLink|undefined {
  if (typeof href!=="string" || href.length>12_288 || /[?#\\\x00-\x1f\x7f]/.test(href)) return;
  const match=/^([^:]+):\/\/agents\/(.+)$/i.exec(href);
  if (!match) return;
  const scheme=match[1]!.toLowerCase();
  if (scheme!==appScheme && !(source==="chat" && scheme==="dahlia")) return;
  try {
    const parts=match[2]!.split("/").map(decodeURIComponent);
    if (parts.some(part=>!part || part.includes("/"))) return;
    const [folder,section,...file]=parts;
    if (!folder || !linkIdentifier.test(folder)) return;
    const id=folder.toLowerCase();
    if (section==="chat" && !file.length) return {id};
    if (section==="view") return {id,path:documentPath(file.join("/"))};
  } catch { return; }
}
