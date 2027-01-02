import { ChevronDown, Inbox as InboxIcon, MessagesSquare, Plus } from "@lucide/solid";
import { createMemo, createSignal, For, onCleanup, Show } from "solid-js";
import type { Client } from "../../contract/api";
import type { InboxItem } from "../../contract/inbox-items";
import type { WorkspaceChange } from "../../contract/workspace";
import { resolveDestination } from "../reasoning";
import { createTranslator } from "../language";
import { inboxPlace, type AgentPlace } from "../navigation";
import { inboxQuery, type Directory } from "./inbox-query";
import { TaskEditor } from "./TaskEditor";
import { TaskRow } from "./TaskRow";
import { ItemRow } from "./InboxReply";
import "./agents.css";
import "./inbox-items.css";

type Props={
  api:Pick<Client,"inbox"|"inboxItems"|"decideItem"|"models"> & Parameters<typeof TaskRow>[0]["api"] & Parameters<typeof TaskEditor>[0]["api"];
  changes:EventTarget;roster:Directory["roster"];place:Extract<AgentPlace,{section:"inbox"}>;
  visit:(place:AgentPlace)=>void;openAgent:(id:string)=>void;settings:(id:string)=>void;
};
const filters=[["all","すべて"],["unread","未読"],["active","進行中"],["resolved","完了・見送り"]] as const;

function itemPages({api,place,changes}:Props,matches:(event:WorkspaceChange)=>boolean) {
  const {agent,filter}=place;
  type Page={items:InboxItem[];next?:string};
  let pages=1,previous:Page|undefined;
  const query=inboxQuery(changes,async current=>{
    const feed:Page=previous ? {...previous,items:[...previous.items]} : {items:[]};
    const first=previous ? pages-1 : 0;
    previous=undefined;
    for (let index=first;index<pages;index++) {
      const chunk=await api.inboxItems({agent,resolved:filter==="resolved",before:feed.next});
      if (!current()) break;
      feed.items.push(...chunk.items);
      feed.next=chunk.next;
      if (!feed.next) break;
    }
    return feed;
  },event=>{
    if (!matches(event)) return false;
    previous=undefined;
    return true;
  });
  if (!place.before && filter!=="active") query.watch();
  function more() {
    if (previous || query.loading() || !query.data()?.next) return;
    previous=query.data();pages++;query.refresh();
  }
  return {...query,more};
}

export function Inbox(props:Props) {
  const {api,place,changes,roster,visit}=props;
  const {agent,filter="all",before}=place;
  const t=createTranslator();
  const [assigning,assign]=createSignal(false);
  let mounted=true;
  onCleanup(()=>{mounted=false;});
  const catalog=inboxQuery(changes,()=>api.models({}),event=>event.kind==="preferences");
  const matches=(event:WorkspaceChange)=>event.kind==="tasks" && (!agent || !event.agent || event.agent===agent) ||
    event.kind==="agents" && (!agent || !event.id || event.id===agent);
  const page=inboxQuery(changes,()=>api.inbox({agent,filter,before}),event=>matches(event) ||
    event.kind==="recordingStatus" || event.kind==="recordings" || event.kind==="preferences");
  const items=itemPages(props,matches);
  roster.watch();page.watch();
  const needsCatalog=createMemo(()=>!!page.data()?.tasks.some(task=>
    [task.executionModel,task.retryDestination,...task.queued ?? []].some(model=>model && !resolveDestination(model))));
  catalog.watch(needsCatalog);
  const directory=createMemo(()=>new Map(roster.data()?.map(row=>[row.id,row])));
  const current=()=>agent ? directory().get(agent) : undefined;
  const empty=()=>page.data() && !page.error() && !page.data()!.tasks.length &&
    (before || filter==="active" || items.data() && !items.error() && !items.data()!.items.length);
  return <div class="panel agents">
    <section class="details agent-tasks" aria-label={t("受信箱")}>
      <header class="agent-task-toolbar">
        <h2>{t("受信箱")}</h2>
        <select aria-label={t("Bot の受信箱")} value={agent ?? ""} onChange={event=>visit(inboxPlace(place,event.currentTarget.value || undefined))}>
          <option value="" selected={!agent}>{t("すべての Bot")}</option>
          <For each={roster.data() ?? []} keyed={row=>row.id}>{row=>
            <option value={row().id} selected={agent===row().id}>{row().name}</option>}
          </For>
        </select>
        {agent && current() && <button class="quiet" onClick={()=>props.openAgent(agent)}><MessagesSquare/>{t("チャット")}</button>}
      </header>
      {agent && roster.data() && !current() && <p role="alert">{t("Bot が見つかりません。")}</p>}
      {roster.error() && <p role="alert">{roster.error()} <button onClick={roster.refresh}>{t("再試行")}</button></p>}
      <div class="agent-task-toolbar">
        <div class="agent-filters" role="group" aria-label={t("絞り込み")}>
          {filters.map(([key,label])=><button value={key} aria-pressed={filter===key ? "true":"false"}
            onClick={()=>{if (filter!==key) visit({...place,filter:key,before:undefined});}}>{t(label)}</button>)}
        </div>
        {agent && current() && (current()?.paused ? <div class="inbox-automation">
          <small>{t("自動実行は停止中")}</small><button onClick={()=>props.settings(agent)}>{t("自動実行を設定")}</button>
        </div> : <button class="primary" onClick={()=>assign(true)}><Plus/>{t("タスクを依頼")}</button>)}
      </div>
      {agent && assigning() && <TaskEditor api={api} changes={changes} agent={agent} close={()=>assign(false)}
        saved={()=>{assign(false);queueMicrotask(()=>{if (mounted) visit({page:"ai",section:"inbox",agent});});}}/>}
      {needsCatalog() && catalog.error() && <p role="alert">{catalog.error()} <button onClick={catalog.refresh}>{t("再試行")}</button></p>}
      {!!page.data()?.pendingRecordings && <small role="status">{t("録音の通知 {0} 件をタスクに登録できていません。自動で再試行します。",page.data()!.pendingRecordings)}</small>}
      {!!items.data()?.items.length && <h3 class="inbox-group">{t(filter==="resolved" ? "対応済み":"確認待ち")}</h3>}
      <For each={items.data()?.items ?? []} keyed={item=>item.id+":"+item.revision}>{item=>
        <ItemRow api={api} item={item()} sender={directory().get(item().agent)} visit={visit} openAgent={props.openAgent}/>}
      </For>
      <Show when={items.error()} fallback={items.data()?.next &&
        <button class="quiet item-more" disabled={items.loading()} onClick={items.more}><ChevronDown/>{t(items.loading() ? "読み込み中…":"さらに読み込む")}</button>}>
        <p role="alert">{items.error()} <button onClick={items.refresh}>{t("再試行")}</button></p>
      </Show>
      {page.error() && <p role="alert">{page.error()} <button onClick={page.refresh}>{t("再試行")}</button></p>}
      {(!page.data() && !page.error() || items.loading() && !items.data()) && <p role="status">{t("読み込み中…")}</p>}
      {!!page.data()?.tasks.length && <h3 class="inbox-group">{t("タスク")}</h3>}
      <For each={page.data()?.tasks ?? []} keyed={task=>task.id+":"+task.revision}>{task=>
        <TaskRow api={api} task={task()} agent={directory().get(task().agent)} openAgent={props.openAgent}
          catalog={catalog.loading() || catalog.error() ? undefined : catalog.data()} visit={next=>{if (mounted) visit(next);}}/>}
      </For>
      {empty() && <div class="empty"><InboxIcon/><b>{t(filter==="unread" ? "未読はありません" :
        agent ? filter==="all" && !before ? "まだタスクはありません。":"該当するタスクはありません。" :
        filter==="resolved" ? "対応済みの項目やタスクはありません" : filter==="active" ? "進行中のタスクはありません" : "受信箱は空です")}</b></div>}
      {(before || page.data()?.next) && <div class="actions">
        {before && <button onClick={()=>visit({...place,before:undefined})}>{t("最新のタスク")}</button>}
        {page.data()?.next && <button onClick={()=>visit({...place,before:page.data()?.next})}>{t("以前のタスク")}</button>}
      </div>}
    </section>
  </div>;
}
