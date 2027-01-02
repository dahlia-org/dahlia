import { createSignal, For, onCleanup, Show, untrack } from "solid-js";
import { AppWindow, FileText, FolderOpen, Pencil, Plus, RefreshCw, SquareArrowOutUpRight } from "@lucide/solid";
import type { Client } from "../../contract/api";
import type { AgentView, ViewCatalog } from "../../contract/agent-views";
import { AgentDocument } from "../AgentDocument";
import { requestError, translate } from "../language-core";
import { createLanguage } from "../language";
import type { AgentPlace } from "../navigation";
import { latestRequest } from "../workspace-changes";
import { AgentViewEditor } from "./AgentViewEditor";
import { ReviewList } from "./ReviewList";
import "./views.css";

type Props={
  api:Parameters<typeof ReviewList>[0]["api"] & Parameters<typeof AgentDocument>[0]["api"] &
    Pick<Client,"agentHome"|"agentViewCatalog"|"registerView"|"launchAgentView"|"revealAgent"|"showAgentView">;
  changes:EventTarget;id:string;name:string;path?:string;visit:(place:AgentPlace)=>void;
};

export function AgentViews(props:Props) {
  const {api,visit}=props;
  const {id,path}=untrack(()=>({id:props.id,path:props.path}));
  const language=createLanguage();
  const [catalog,update]=createSignal<ViewCatalog & {conflicts?:string[]}>();
  const [editing,edit]=createSignal<{revision:string;initial?:AgentView}>();
  const [failure,fail]=createSignal("");
  const request=latestRequest(),operation=latestRequest();
  onCleanup(request.cancel);
  onCleanup(operation.cancel);
  function load() {
    void request.run(()=>path ? api.agentViewCatalog({id}) : api.agentHome({id}),data=>{update(data);fail("");},reason=>fail(requestError(reason)));
  }
  load();
  function perform(action:()=>Promise<unknown>) {
    fail("");
    void operation.run(action,()=>{},reason=>fail(requestError(reason)));
  }
  function open(view:AgentView) {
    if (view.command) perform(()=>api.launchAgentView({id,path:view.path,revision:catalog()!.revision}));
    else visit({page:"ai",agent:id,section:"view",path:view.path});
  }
  function windowButton(current:string,label:string) {
    return <button class="view-action" aria-label={translate("{0} を別ウィンドウで開く",label)}
      aria-description={translate("別ウィンドウで開く")} onClick={()=>perform(()=>api.showAgentView({id,path:current}))}><SquareArrowOutUpRight/></button>;
  }
  const selected=()=>catalog()?.views.find(view=>!view.command && view.path===path);
  return <div class={path ? "agent-views" : "agent-views view-library"}>
    {failure() && <p role="alert">{failure()} <button onClick={load}>{translate("再読込")}</button></p>}
    {path ? <AgentDocument api={api} id={id} path={path} actions={current=><>
      {windowButton(current,current===path ? selected()?.name[language()] ?? current : current)}
      {current===path && selected() && <button class="view-action" aria-label={translate("ビューを編集")}
        onClick={()=>edit({revision:catalog()!.revision,initial:selected()})}><Pencil/></button>}
    </>}/> : <>
      <div class="view-library-tools">
        <button onClick={()=>perform(()=>api.revealAgent({id}))}><FolderOpen/>{translate("ホームを Finder で表示")}</button>
        <button aria-label={translate("再読込")} onClick={load}><RefreshCw/></button>
      </div>
      {!!catalog()?.conflicts?.length && <p role="alert">{catalog()?.conflicts?.join("、")} {translate("の外部編集を残しました。対話にはアプリ内の設定を使用します。")}</p>}
      <ReviewList api={api} id={id} name={props.name} changes={props.changes}/>
      <div class="view-library-tools"><h2>{translate("登録済みのビュー")}</h2>
        <button disabled={!catalog()} onClick={()=>edit({revision:catalog()!.revision})}><Plus/>{translate("ビューを追加")}</button>
      </div>
      <For each={catalog()?.views ?? []} fallback={catalog() ? <p>{translate("この Bot の文書やローカルアプリを登録すると、ここから開けます。")}</p>
        : !failure() && <p role="status">{translate("読み込み中…")}</p>}>{item=>{
        const label=()=>item.name[language()];
        return <div class="view-row">
          <button class="view-select" aria-description={item.command ? translate("{0} を起動・表示…",label()) : item.path}
            onClick={()=>open(item)}>
            {item.command ? <AppWindow/> : <FileText/>}
            <span><b>{label()}</b><small>{item.path}</small></span>
          </button>
          {!item.command && windowButton(item.path,label())}
          <button class="view-action" aria-label={translate("{0} を編集",label())} aria-description={translate("ビューを編集")}
            onClick={()=>edit({revision:catalog()!.revision,initial:item})}><Pencil/></button>
        </div>;
      }}</For>
    </>}
    <Show when={editing()} keyed>{entry=>
      <AgentViewEditor initial={entry.initial} close={()=>edit(undefined)} save={async view=>{
        await api.registerView({id,revision:entry.revision,previous:entry.initial?.path,view});
        edit(undefined);
        if (view && !view.command && view.path!==path) queueMicrotask(()=>visit({page:"ai",agent:id,section:"view",path:view.path}));
        else if (path && (!view || view.command)) queueMicrotask(()=>visit({page:"ai",agent:id,section:"views"}));
        else load();
      }}/>}
    </Show>
  </div>;
}
