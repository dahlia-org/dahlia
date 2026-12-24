import { BrowserView, BrowserWindow, Utils } from "electrobun/bun";
import type { AgentViewAPI } from "../contract/api";
import type { Appearance } from "../contract/appearance";
import type { Handlers } from "../contract/request";
import { agentLink, type CopyAgentLink } from "../contract/agent-link";
import { documentPath, type ViewRequests } from "../contract/agent-views";
import type { AssistantStore } from "../storage/assistant";
import { visibleReview } from "../storage/review-document";
import { AgentPreviews } from "../platform/agent-preview";
import type { ShellLanguage } from "./shell-language";
import { revealWindow } from "./reveal-window";

export function agentViews(assistant:AssistantStore,helper:string,appearance:()=>Appearance,text:ShellLanguage["text"]) {
  const previews=new AgentPreviews(helper);
  const windows=new Map<string,BrowserWindow>();
  const requests: Handlers<ViewRequests & CopyAgentLink> = {
    copyAgentLink:target=>{
      assistant.agent(target.id);
      Utils.clipboardWriteText(agentLink(target));
    },
    reviewDocument:({id})=>visibleReview(assistant.home(id).review()),
    saveReviewDocument:({id,body,version})=>visibleReview(assistant.home(id).editReview(body,version)),
    agentViewCatalog:({id})=>assistant.viewReader(id).catalog(),
    agentHome:({id})=>assistant.home(id).inspect(),
    agentSkills:({id})=>assistant.agentSkills(id),
    openAgentSkills:({id})=>{
      if (!Utils.openPath(assistant.skillFolder(id))) throw new Error("Finder でフォルダを開けませんでした。");
    },
    revealAgent:({id})=>{ Utils.showItemInFolder(assistant.home(id).path); },
    registerView:input=>assistant.home(input.id).register(input),
    launchAgentView:({id,path,revision})=>previews.launch(`${id}/${path}`,()=>assistant.home(id).project(path,revision),async project=>{
      const {response}=await Utils.showMessageBox({type:"warning",title:text("ローカルアプリを起動しますか？"),
        message:`${project.project}\n\n${project.command}\n\n${text("コードは一時コピーで実行されます。機密情報を含めず、内容を確認したプロジェクトだけを起動してください。")}`,
        buttons:[text("起動"),text("キャンセル")],defaultId:1,cancelId:1});
      return response===0;
    }),
    openViewLink:({href})=>{
      const url=new URL(href);
      if (!["https:","http:","mailto:"].includes(url.protocol) || url.username || url.password) throw new Error("リンクを開けません。");
      Utils.openExternal(url.href);
    },
    agentFile:({id,path,version})=>assistant.viewReader(id).file(path,version),
    showAgentView:({id,path})=>{
      const agent=assistant.agent(id);
      const key=`${id}/${documentPath(path)}`;
      const existing=windows.get(key);
      if (existing) return revealWindow(existing);
      const folder=path.split("/")[0];
      const rpc=BrowserView.defineRPC<AgentViewAPI>({handlers:{requests:{
        appearance,
        entry:()=>({id,path}),
        openViewLink:requests.openViewLink,
        copyAgentLink:input=>{
          if (input.id!==id || !input.path?.startsWith(folder+"/")) throw new Error("表示範囲外です。");
          return requests.copyAgentLink(input);
        },
        agentFile:input=>{
          if (input.id!==id || !input.path.startsWith(folder+"/")) throw new Error("表示範囲外です。");
          return requests.agentFile(input);
        },
      }}});
      const url="views://main/agent.html";
      const view=new BrowserWindow({title:`${agent.name} · ${path}`,titleBarStyle:"hiddenInset",frame:{x:110,y:100,width:900,height:660},
        url,navigationRules:JSON.stringify(["^*",url,"about:srcdoc"]),rpc});
      windows.set(key,view);
      view.on("close",()=>windows.delete(key));
    },
  };
  const hasOpen = (agent: string) => previews.hasOpen(agent) || Array.from(windows.keys()).some(key => key.startsWith(`${agent}/`));
  function changed(id:string) {
    const prefix=`${id}/`;
    let name:string|undefined;
    for (const [key,view] of windows) if (key.startsWith(prefix)) {
      name??=assistant.agent(id).name;
      view.setTitle(`${name} · ${key.slice(prefix.length)}`);
    }
  }
  return {requests,hasOpen,changed,close:()=>{previews.close();for (const view of windows.values()) view.close();}};
}
