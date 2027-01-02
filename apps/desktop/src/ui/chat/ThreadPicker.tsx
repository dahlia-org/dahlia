import { createEffect, createMemo, createSignal, For, onCleanup, Show, untrack } from "solid-js";
import { Archive, CheckCheck, ChevronRight, CircleCheck, Clock3, CornerUpLeft, LoaderCircle, MessageCircle, Paperclip, Search, SquarePen, X } from "@lucide/solid";
import type { ChatTarget, Thread } from "../../contract/assistant";
import type { ChatClient } from "../../contract/chat-window";
import type { DelegationCard } from "../../contract/delegations";
import { requestError } from "../language-core";
import { createTranslator } from "../language";
import { date, relativeTime } from "../time";
import { clocks } from "../visible-clock";
import { ChatLabel, chatHits } from "./ChatHits";
import { DelegationReader, Delegations } from "./Delegations";
import type { DraftRow } from "./draft-directory";
import { extendSelection, hasUnread, matchingThreads, placementMarks, type Selection, type ThreadGroup } from "./thread-selection";

export type ThreadList={
  api:Parameters<typeof Delegations>[0]["api"] & Pick<ChatClient,"searchChats"|"placeThreads">;
  target:ChatTarget;threads:Thread[];drafts:DraftRow[];current?:string;disabled:boolean;
  start?:()=>void;
  open:(thread:string,position?:number)=>void;
};
const groups=["chat","settled","archived"] as const;
const headings={chat:"チャット",settled:"対応済み",archived:"保管済み"} as const;
const icons={chat:MessageCircle,settled:CheckCheck,archived:Archive};
const pageSize=25;

type Props=ThreadList & ({inline:true;close?:never}|{inline?:false;close:()=>void});

export function DraftOption(props:Pick<ThreadList,"current"|"disabled"|"open"> & {row:DraftRow}) {
  const t=createTranslator();
  const title=()=>props.row.preview || t(props.row.temporary ? "一時保存の下書き" : props.row.attached ? "添付した資料" : "新しい会話");
  const current=()=>props.current===props.row.thread;
  return <div class="thread-option" data-current={String(current())}>
    <button class="quiet row" data-choice data-draft aria-current={current() ? "true" : "false"}
      aria-description={title()} disabled={props.disabled} onClick={()=>props.open(props.row.thread)}>
      {props.row.attached ? <Paperclip aria-label={t("添付あり")}/> : <SquarePen/>}
      <ChatLabel title={title()}/><small class="thread-draft">{t("未送信")}</small>
    </button>
  </div>;
}

export function ThreadPicker(props:Props) {
  const t=createTranslator();
  const [text,search]=createSignal("");
  const [saving,save]=createSignal(false);
  const [reading,read]=createSignal<{thread:string;item:DelegationCard}>();
  const parent=()=>props.threads.find(row=>row.id===reading()?.thread);
  const filter=createMemo(()=>({query:text().trim()}));
  let dialog!:HTMLDialogElement;
  createEffect(()=>true,()=>{
    if (props.inline) return;
    dialog.showModal();dialog.querySelector("input")?.focus();
    return ()=>dialog.close();
  });
  function choose(thread:string,position?:number) {
    if (saving() || props.disabled) return;
    read(undefined);props.close?.();
    if (props.current!==thread || position) props.open(thread,position);
  }
  function keys(event:KeyboardEvent) {
    if (event.defaultPrevented || event.isComposing || event.keyCode===229) return;
    if (event.key==="Escape") {
      event.preventDefault();
      if (!saving()) props.close?.();
      return;
    }
    if (event.key!=="ArrowUp" && event.key!=="ArrowDown" && event.key!=="Enter") return;
    const targets=Array.from(dialog.querySelectorAll<HTMLElement>("input,[data-choice]:not(:disabled),.related-toggle,.helper-open"));
    const index=targets.indexOf(event.target as HTMLElement);
    if (index<0 || event.key==="Enter" && index!==0) return;
    event.preventDefault();
    if (event.key==="Enter") targets[1]?.click();
    else targets[index+(event.key==="ArrowDown" ? 1 : -1)]?.focus();
  }
  return <>
    <Show when={!props.inline} fallback={
      <Directory {...props} query="" saving={saving()} save={save} open={choose} read={(thread,item)=>read({thread,item})}/>
    }>
    <dialog class="thread-picker" ref={dialog} aria-label={t("会話履歴")} onKeyDown={keys}
      onCancel={event=>{event.preventDefault();if (!saving()) props.close?.();}}>
      <div class="thread-search"><Search/><input type="search" maxlength={160} aria-label={t("会話名・発言を検索")}
        placeholder={t("会話名・発言を検索")} disabled={saving()} value={text()} onInput={event=>search(event.currentTarget.value)}/>
        <button class="quiet" disabled={saving()} onClick={props.close} aria-label={t("閉じる")}><X/></button>
      </div>
      <Show when={filter()} keyed>{value=><Directory {...props} query={value.query} saving={saving()} save={save} open={choose}
        read={(thread,item)=>read({thread,item})}/>}</Show>
    </dialog>
    </Show>
    <Show when={reading() && parent()}>{row=><DelegationReader api={props.api} address={{...props.target,thread:row().id}}
      parent={row()} item={reading()!.item} close={()=>read(undefined)} openParent={()=>choose(row().id)}/>}</Show>
  </>;
}

function Directory(props:ThreadList & {query:string;saving:boolean;save:(value:boolean)=>void;read:(thread:string,item:DelegationCard)=>void}) {
  const t=createTranslator();
  const query=untrack(()=>props.query);
  const [now,tick]=createSignal(clocks.minute.read());
  onCleanup(clocks.minute.subscribe(()=>tick(clocks.minute.read())));
  const [page,display]=createSignal<Awaited<ReturnType<typeof chatHits>>>();
  const [pending,load]=createSignal(!!query);
  const [error,fail]=createSignal("");
  const [selection,select]=createSignal<Selection>();
  const [menu,show]=createSignal<{id:string;left:number;top:number}>();
  const hits=createMemo(()=>new Map(page()?.items.map(hit=>[hit.thread,hit])));
  const rows=createMemo(()=>matchingThreads(query ? props.threads.filter(row=>hits().has(row.id)) : props.threads));
  const marked=createMemo(()=>{
    const value=selection();
    return value ? rows()[value.group].filter(row=>value.ids.has(row.id)) : [];
  });
  const subject=()=>menu() && props.threads.find(row=>row.id===menu()!.id);
  const locked=()=>props.saving || props.disabled;
  const unavailable=()=>t("実行中・待機中の会話は移動できません。");
  let active=true;
  async function next() {
    load(true);fail("");
    try {
      const result=await chatHits(props.api,{surface:"history",query,target:props.target},page()?.items ?? [],page()?.offset ?? 0);
      if (active) display(result);
    } catch (reason) {if (active) fail(requestError(reason));}
    finally {if (active) load(false);}
  }
  const timer=query ? setTimeout(next,150) : undefined;
  onCleanup(()=>{active=false;clearTimeout(timer);});
  function clear() {select(undefined);fail("");show(undefined);}
  function choose(row:Thread,visible:Thread[],event:MouseEvent) {
    if (!row.archived && (event.metaKey || event.shiftKey)) {
      fail("");
      select(extendSelection(selection(),row.settled ? "settled" : "chat",visible,row.id,event));
    } else props.open(row.id,hits().get(row.id)?.position);
  }
  async function move(row:Thread) {
    if (locked() || row.archived) return;
    const threads=placementMarks(marked().includes(row) ? marked() : [row]);
    show(undefined);
    if (!threads.length) {fail(unavailable());return;}
    props.save(true);fail("");
    try {
      const moved=await props.api.placeThreads({...props.target,threads,settled:!row.settled});
      clear();
      if (!moved.length) fail(t("会話の状態が変わりました。選択し直してください。"));
    } catch (reason) {fail(requestError(reason));}
    finally {props.save(false);}
  }
  function context(event:MouseEvent,row:Thread) {
    if (locked() || row.archived) return;
    event.preventDefault();
    if (!marked().includes(row)) clear();
    const box=(event.currentTarget as HTMLElement).getBoundingClientRect();
    show({id:row.id,left:event.clientX || box.left+10,top:event.clientY || box.bottom});
  }
  function section(group:ThreadGroup) {
    const [expanded,expand]=createSignal(!!query || group!=="settled");
    const [limit,more]=createSignal(pageSize);
    const drafts=()=>group==="chat" && !query ? props.drafts : [];
    const all=()=>rows()[group];
    const visible=createMemo(()=>query ? all() : all().slice(0,Math.max(0,limit()-drafts().length)));
    const count=()=>all().length+drafts().length;
    const remaining=()=>query ? 0 : count()-limit();
    const action=()=>t(group==="settled" ? "チャットに戻す" : "対応済みにする");
    const Icon=icons[group];
    return <Show when={count()}><section class="thread-section" data-group={group}>
      <h3><button class="quiet" aria-expanded={expanded() ? "true" : "false"} disabled={props.saving} onClick={()=>{clear();expand(!expanded());}}>
        <ChevronRight/>{t(headings[group])}
        <Show when={all().slice(expanded() ? visible().length : 0).some(hasUnread)}><i class="reply-dot" role="img" aria-label={t("未読")}/></Show>
        <span class="thread-count">{count()}</span>
      </button></h3>
      <Show when={expanded()}>
        <For each={drafts().slice(0,limit())} keyed={row=>row.thread}>{draft=>
          <DraftOption row={draft()} current={props.current} disabled={locked()} open={props.open}/>}
        </For>
        <For each={visible()} keyed={row=>row.id}>{item=>{
          const checked=()=>selection()?.group===group && selection()?.ids.has(item().id);
          const time=()=>item().lastReplyAt ?? item().updated;
          return <>
            <div class="thread-option" data-marked={String(!!checked())} data-current={String(props.current===item().id)}
              data-unread={hasUnread(item()) || undefined} onContextMenu={event=>context(event,item())}>
              <button class="quiet row" data-choice aria-pressed={checked() ? "true" : "false"} aria-current={props.current===item().id ? "true" : "false"}
                aria-description={item().title} disabled={locked()} onClick={event=>choose(item(),visible(),event)} onKeyDown={event=>{
                  if (event.metaKey && event.key==="Enter" && !event.isComposing) {event.preventDefault();void move(item());}
                }}>
                {checked() ? <CircleCheck/> : item().activity==="pending" ? <Clock3/> : item().activity ? <LoaderCircle data-activity="running"/> : <Icon/>}
                <Show when={item().activity && hasUnread(item())}><i class="reply-dot" role="img" aria-label={t("未読")}/></Show>
                <ChatLabel title={item().title} hit={hits().get(item().id)}/>
                {item().activity ? <small class="thread-active">{t(item().activity==="pending" ? "待機中" : "実行中")}</small> :
                  hasUnread(item()) ? <small class="thread-unread">{t("未読")}</small> :
                  <Show when={time()!==undefined}><time datetime={new Date(time()!).toISOString()} aria-description={date(time()!)}>{relativeTime(time()!,now())}</time></Show>}
              </button>
              <Show when={!item().archived}><button class="quiet thread-place" disabled={locked() || !!item().activity && !checked()}
                aria-label={checked() && marked().length>1 ? t("{0} 件を{1}",marked().length,action()) : action()} onClick={()=>move(item())}>
                {group==="settled" ? <CornerUpLeft/> : <CheckCheck/>}
              </button></Show>
            </div>
            <Show when={!query && item().hasHelpers}><Delegations api={props.api} address={{...props.target,thread:item().id}}
              open={card=>props.read(item().id,card)}/></Show>
          </>;
        }}</For>
        <Show when={remaining()>0}><button data-choice class="quiet thread-more" onClick={()=>more(limit()+pageSize)}>
          {t("さらに {0} 件表示",Math.min(remaining(),pageSize))}</button></Show>
      </Show>
    </section></Show>;
  }
  return <div class="thread-results">
    <div class="thread-directory" aria-busy={props.saving ? "true" : "false"} onKeyDown={event=>{
      if (event.key==="Escape" && !event.isComposing && (menu() || selection())) {event.preventDefault();clear();}
    }}>
      <Show when={marked().length}><div class="thread-actions">
        <button class="quiet" disabled={props.saving} aria-label={t("選択を解除")} onClick={clear}><X/></button>
        <span>{t("{0} 件選択",marked().length)}</span>
        <button class="quiet" disabled={locked() || !placementMarks(marked()).length} onClick={()=>move(marked()[0]!)}>
          {marked()[0]?.settled ? <><CornerUpLeft/>{t("復元")}</> : <><CheckCheck/>{t("対応済みにする")}</>}
        </button>
      </div></Show>
      <Show when={error() || marked().length && !placementMarks(marked()).length && unavailable()}>{message=><p role="alert">{message()}</p>}</Show>
      {groups.map(section)}
      <Show when={subject()}>{row=>{
        let popup!:HTMLDivElement;
        createEffect(menu,value=>{
          if (!value) return;
          popup.showPopover();
          popup.style.left=Math.max(4,Math.min(value.left,innerWidth-popup.offsetWidth-6))+"px";
          popup.style.top=Math.max(4,Math.min(value.top,innerHeight-popup.offsetHeight-6))+"px";
          popup.querySelector("button")?.focus();
        });
        return <div ref={popup} popover="auto" class="thread-menu" role="menu" onToggle={event=>{if (event.newState==="closed") show(undefined);}}>
          <button class="quiet" role="menuitem" onClick={()=>move(row())}>{t(row().settled ? "チャットに戻す" : "対応済みにする")}
            <Show when={marked().includes(row()) && marked().length>1}> · {marked().length}</Show></button>
        </div>;
      }}</Show>
    </div>
    <Show when={pending()}><p role="status">{t("検索中…")}</p></Show>
    <Show when={query && !pending() && !hits().size && !error()}><p role="status">{t("一致する会話はありません。")}</p></Show>
    <Show when={!pending() && page()?.more}><button class="quiet thread-more" data-choice onClick={next}>{t("さらに表示")}</button></Show>
  </div>;
}
