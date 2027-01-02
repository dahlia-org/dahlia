import { createEffect, createMemo, createSignal, onCleanup, Show, untrack } from "solid-js";
import { AppWindow, ArchiveRestore, Check, CheckCheck, CornerUpLeft, Maximize2, PanelLeftOpen, Pencil, SquarePen, X } from "@lucide/solid";
import { placementMarks, returnToAgent } from "./thread-selection";
import { requestError } from "../language-core";
import { ThreadPicker, type ThreadList } from "./ThreadPicker";
import type { ChatWindowEntry, ChatClient, DetachedRequests } from "../../contract/chat-window";
import type { RequestClient } from "../../contract/request";
import type { Conversation } from "../../contract/assistant";
import { WorkerStatus } from "../WorkerStatus";
import { isDraftAddress, newDraftAddress } from "../../contract/chat-draft";
import { chatKey } from "../../contract/chat-queue";
import { createTranslator } from "../language";
import { latestRequest, observeWorkspace } from "../workspace-changes";
import { ConversationReader } from "./conversation-reader";
import { latest, matchedPage, type HistoryPage } from "./history";
import { createDraftDirectory } from "./create-draft-directory";
import { draftPresence } from "./draft-directory";
import { chatPrefix } from "./draft-text";
import { watchNewChat } from "./new-chat-shortcut";
import { MessageLog } from "./MessageLog";
import { openResult } from "../agents/open-result";
import { ChatComposer } from "./ChatComposer";

type SessionAPI = Parameters<typeof MessageLog>[0]["api"] & Parameters<typeof ChatComposer>[0]["api"] &
  Pick<ChatClient,"updateThread"|"placeThreads"|"changeTask"|"moveWorker"|"resolveTask"|"chatDraftMarkers"|"conversations"|"refreshChat">;
type Props = {api:SessionAPI & Pick<RequestClient<DetachedRequests>,"windowChat"|"selectWindowChat"|"showMain">;changes:EventTarget};
type Session = {publish?:(list?:ThreadList)=>void;api:SessionAPI;changes:EventTarget;detach?:()=>void;expand?:(position?:number)=>void;entry:ChatWindowEntry;select:(thread:string,position?:number)=>void;show:(view:"chat"|"settings"|"inbox")=>void};

export function ChatSession(props:Session) {
  const {api,changes}=props;
  const t=createTranslator();
  const initial=untrack(()=>props.entry);
  const {id,scope,thread:editor}=initial.location;
  const target={id,scope};
  let draftAddress={...target,thread:editor};
  const prefix=chatPrefix(target,initial.workspace);
  const reader=new ConversationReader(api,target);
  const request=latestRequest();
  const directory=createDraftDirectory(api,changes,target,prefix,editor);
  const drafts=directory.items;
  const [error,fail]=createSignal("");
  const [pending,busy]=createSignal(false);
  const [current,ready]=createSignal(false);
  const [view,display]=createSignal<{data:Conversation;page:HistoryPage;thread:string}>();
  const thread=createMemo(()=>view()?.thread ?? editor);
  const address=createMemo(()=>({...target,thread:thread()}));
  let page=latest;
  function load() {
    ready(false);
    fail("");
    void request.run(async()=>{
      let selected=untrack(thread);
      let data=await reader.read(selected,page.before);
      // Home can be created by an automatic run while the editor still owns the blank draft.
      if (scope==="agent" && selected==="" && data?.agentThread) {
        selected=data.agentThread;
        data=await reader.read(selected);
      }
      let draft=editor;
      if (!untrack(view) && scope==="agent" && selected && selected===data?.agentThread) {
        const markers=await api.chatDraftMarkers(target);
        draft=draftPresence(prefix,"",markers) && !draftPresence(prefix,selected,markers) ? "" : selected;
      }
      return data && {data,thread:selected,draft};
    },result=>{
      if (!result) return;
      const {data,thread}=result;
      if (page.before && !data.messages.length) {navigate(latest);return;}
      if (!view()) draftAddress={...target,thread:result.draft};
      display({data,page,thread});
      ready(true);
    },reason=>fail(String(reason)));
  }
  function navigate(next?:HistoryPage) {
    if (!next) return;
    page=next;
    reader.invalidate();
    load();
  }
  const destination=createMemo(()=>props.entry.location);
  createEffect(destination,location=>navigate(matchedPage(location.position)));
  onCleanup(request.cancel);
  onCleanup(observeWorkspace(changes,event=>{
    if (reader.invalidate(event)) load();
  }));
  let mounted=true;
  onCleanup(()=>{mounted=false;});
  const selected=()=>view()?.data.threads.find(row=>row.id===thread());
  const [suggest,setSuggest]=createSignal<(prompt:string)=>void>();
  const welcome=()=>scope==="agent" && !view()?.data.messages.length && !view()?.data.noticeWork &&
    (!thread() || selected() && !selected()?.worker && !selected()?.archived && current() && !view()?.data.running) ? props.entry.agent : undefined;
  const newChat=()=>scope!=="agent" && isDraftAddress(thread()) && !view()?.data.messages.length && !view()?.data.noticeWork;
  function worker(result?:string) {
    const task=view()?.data.threads.find(item=>item.id===result)?.worker;
    if (!result || !task) return props.show("inbox");
    busy(true);
    void openResult(api,id,result,task,next=>{if (mounted) props.select(next);})
      .catch(reason=>{if (mounted) fail(String(reason));})
      .finally(()=>{if (mounted) busy(false);});
  }
  const [rename,edit]=createSignal<string>();
  const [saving,save]=createSignal(false);
  const [problem,report]=createSignal("");
  const blocked=()=>pending() || saving() || !current() || !!view()?.data.review;
  createEffect(()=>true,()=>{
    if (!props.publish) return;
    props.publish({api,target,get current(){return thread();},open:props.select,
      get start(){return directory.canCreate() ? start : undefined;},
      get threads(){return view()?.data.threads ?? [];},
      get drafts(){return drafts();},
      get disabled(){return blocked() || rename()!==undefined;},
    });
    return ()=>props.publish?.(undefined);
  });
  const dialogue=()=>returnToAgent(target,view()?.data.agentThread,thread());
  const running=()=>!!view()?.data.running;
  const moving=()=>blocked() || !!selected()?.activity || !!selected()?.archived && running();
  function cancel() {edit(undefined);report("");}
  async function apply() {
    const row=selected(),title=rename();
    if (!row || blocked()) return;
    if (title===undefined ? moving() : running() || !title.trim()) return;
    save(true);report("");
    try {
      if (title!==undefined) await api.updateThread({...target,thread:row.id,title});
      else if (row.archived) await api.updateThread({...target,thread:row.id,archived:false});
      else await api.placeThreads({...target,threads:placementMarks([row]),settled:!row.settled});
      cancel();
    } catch (reason) {report(requestError(reason));}
    finally {save(false);}
  }
  let chat!:HTMLElement;
  function start() {
    if (blocked() || rename()!==undefined || scope==="agent" || document.body.inert || document.querySelector("dialog[open]")) return;
    if (directory.canCreate()) props.select(newDraftAddress());
    else chat.querySelector<HTMLTextAreaElement>(".composer textarea")?.focus();
  }
  onCleanup(watchNewChat(changes,start));
  const title=()=>props.entry.agent?.name ?? (scope ? t("個人チャット") : props.entry.meeting || t("新しいミーティング"));
  const [browsing,browse]=createSignal(false);
  let history!:HTMLButtonElement;
  function closePicker() {
    browse(false);
    queueMicrotask(()=>history?.focus({preventScroll:true}));
  }
  return <section ref={chat} class="details chat" data-chat-key={chatKey(address())} data-chat-busy={pending() || saving() || rename()!==undefined || undefined}>
    <Show when={rename()===undefined} fallback={
      <form class="thread-bar" data-unsaved onSubmit={event=>{event.preventDefault();void apply();}}>
        <input aria-label={t("会話名")} value={rename() ?? ""} ref={input=>queueMicrotask(()=>{if (input.isConnected) {input.focus();input.select();}})}
          disabled={saving()} onInput={event=>edit(event.currentTarget.value)} onKeyDown={event=>{
            if (!event.isComposing && event.keyCode!==229 && event.key==="Escape" && !saving()) cancel();
          }}/>
        <button class="quiet" aria-label={t("保存")} disabled={blocked() || running() || !rename()?.trim()}><Check/></button>
        <button class="quiet" aria-label={t("キャンセル")} type="button" disabled={saving()} onClick={cancel}><X/></button>
      </form>}>
      <div class="thread-bar">
        <Show when={!props.expand}><bdi class="chat-owner">{title()}</bdi></Show>
        <Show when={scope!=="agent"} fallback={<>
          <Show when={dialogue()}>
            <button disabled={pending()} onClick={()=>props.select(dialogue()!)}>{t("戻る")}</button>
          </Show>
          <button disabled={pending()} onClick={()=>props.show("inbox")}>{t("受信箱")}</button>
        </>}>
          <button ref={history} class={props.expand ? "quiet dock-thread-title" : "quiet history-trigger"} aria-label={t("会話履歴")} aria-haspopup="dialog"
            aria-expanded={browsing() ? "true" : "false"} disabled={blocked()} onClick={()=>{directory.refresh();browse(true);}}>
            <bdi>{selected()?.title || drafts().find(item=>item.thread===thread())?.preview || t("新しい会話")}</bdi>
          </button>
        </Show>
        <Show when={!props.expand && selected()}>{row=><>
          <Show when={scope!=="agent"}><button class="quiet" aria-label={t("会話名を変更")} disabled={blocked() || running()}
            onClick={()=>{report("");edit(row().title);}}><Pencil/></button></Show>
          <Show when={row().archived || scope!=="agent" && !row().worker}>
            <button class="quiet" disabled={moving()} onClick={apply}
              aria-label={t(row().archived ? "復元" : row().settled ? "チャットに戻す" : "対応済みにする")}>
              {row().archived ? <ArchiveRestore/> : row().settled ? <CornerUpLeft/> : <CheckCheck/>}
            </button>
          </Show>
        </>}</Show>
        <Show when={scope!=="agent"}><button class="quiet" aria-label={t("新しい会話")} disabled={blocked()} onClick={start}><SquarePen/></button></Show>
        <Show when={!props.expand} fallback={
          <button class="quiet expand-chat" disabled={blocked()} aria-label={t("チャットをメインに表示")}
            onClick={()=>props.expand?.(view()?.page.match)}><Maximize2/></button>}>
          <Show when={props.detach} fallback={
            <button disabled={pending() || saving()} class="quiet move-chat" aria-label={t("メインに戻す")} onClick={()=>props.show("chat")}><PanelLeftOpen/></button>}>
            <button disabled={pending() || saving() || !current()} class="quiet move-chat" aria-label={t("別ウィンドウで開く")} onClick={()=>props.detach?.()}><AppWindow/></button>
          </Show>
        </Show>
      </div>
    </Show>
    <Show when={browsing()}><ThreadPicker api={api} target={target} threads={view()?.data.threads ?? []} drafts={drafts()}
      current={thread()} disabled={blocked()} open={props.select} close={closePicker}/></Show>
    <Show when={problem()}><p role="alert">{problem()}</p></Show>
    <Show when={error() || directory.error()}><p role="alert">{error() || directory.error()}<button onClick={()=>{directory.refresh();load();}}>{t("再試行")}</button></p></Show>
    <Show when={view()} fallback={!error() && <p role="status">{t("読み込み中…")}</p>}>{snapshot=><>
      <Show when={scope==="agent" && !selected()?.archived && selected()?.worker}>{task=>
        <WorkerStatus api={api} agent={id} worker={task()} disabled={pending() || snapshot().data.running || !current()}
          latest={current() && !snapshot().page.before && !!snapshot().data.messages.length}/>}
      </Show>
      <Show when={!newChat() && address()} keyed>{location=><MessageLog welcome={welcome()} suggest={suggest()} api={api} worker={worker} busy={pending() || !!snapshot().data.review} address={location} data={snapshot().data} page={snapshot().page} current={current()} navigate={navigate}/>}</Show>
      <ChatComposer history={!!snapshot().page.before} preview={directory.edit} offer={action=>setSuggest(()=>action)} newChat={newChat()} api={api} changes={changes} address={address()} draftAddress={draftAddress} entry={props.entry} prefix={prefix}
        data={snapshot().data} current={current()} select={props.select} configure={()=>props.show("settings")}
        busy={busy} reload={()=>navigate(page)}/>
    </>}</Show>
  </section>;
}

export function ChatWindow(props:Props) {
  const t=createTranslator();
  const [entry,setEntry]=createSignal<ChatWindowEntry>();
  const [error,fail]=createSignal("");
  const request=latestRequest();
  const report=(reason:unknown)=>fail(String(reason));
  let reveal=false;
  function load() {
    void request.run(()=>props.api.windowChat({}),value=>{
      const current=entry()?.location;
      // Metadata refreshes must not replay an old jump after paging through history.
      if (current && (!reveal || value.location.position===undefined) && current.position===value.location.position && chatKey(current)===chatKey(value.location))
        value={...value,location:current};
      reveal=false;
      setEntry(value);fail("");
    },report);
  }
  function select(thread:string,position?:number) {
    void request.run(()=>props.api.selectWindowChat({thread,position}),selected=>{
      reveal=selected;
      load();
    },report);
  }
  function show(view:"chat"|"settings"|"inbox") {
    void props.api.showMain({view}).catch(report);
  }
  onCleanup(()=>request.cancel());
  onCleanup(observeWorkspace(props.changes,event=>{
    if (event.kind==="chatWindows") reveal=true;
    if (event.kind==="preferences" || event.kind==="agents" || event.kind==="meeting" || event.kind==="chatWindows") load();
  }));
  load();
  const key=createMemo(()=>{
    const value=entry();
    if (value) return JSON.stringify([value.workspace,chatKey(value.location)]);
  });
  return <div class="chat-window">
    <div class="chat-drag electrobun-webkit-app-region-drag"/>
    <Show when={error()}><div class="error-banner" role="alert">{error()}<button onClick={load}>{t("再試行")}</button></div></Show>
    <Show when={key()} keyed fallback={!error() && <p role="status">{t("読み込み中…")}</p>}>
      {_key=><ChatSession {...props} entry={entry()!} select={select} show={show}/>}
    </Show>
  </div>;
}
