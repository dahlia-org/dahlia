import { parseAgentLink, type AgentLink } from "../contract/agent-link";

type Services={
  requireAgent:(id:string)=>void;
  showFile:(target:Required<AgentLink>)=>void|Promise<void>;
  notify:()=>void;
};

export function agentLinks({requireAgent,showFile,notify}:Services) {
  let pending:string|null=null;
  let listening=false;
  function open({id,path}:AgentLink) {
    if (path!==undefined) return showFile({id,path});
    requireAgent(id);
    pending=id;
    if (listening) notify();
  }
  function openAgentLink({href}:{href:string}) {
    const target=parseAgentLink(href,"chat");
    if (!target) throw new Error("リンクを開けません。");
    return open(target);
  }
  function takeAgentChat() {
    listening=true;
    const id=pending;
    pending=null;
    return id;
  }
  return {open,openAgentLink,takeAgentChat};
}
