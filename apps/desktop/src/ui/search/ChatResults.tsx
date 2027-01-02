import { createEffect, createMemo, createSignal, For, onCleanup, Show, untrack } from "solid-js";
import { Archive, Bot, MessagesSquare, NotebookText } from "@lucide/solid";
import { chatSearchPageSize, chatSearchRefreshLimit, type ChatHit, type ChatSearch } from "../../contract/assistant";
import type { ChatClient } from "../../contract/chat-window";
import { ChatLabel, chatHits } from "../chat/ChatHits";
import { createLanguage, createTranslator } from "../language";
import { requestError, translate } from "../language-core";
import { date } from "../time";
import { latestRequest, observeWorkspace } from "../workspace-changes";

type Page=Awaited<ReturnType<typeof chatHits>>;
type Result={filter:ChatSearch;page?:Page;through:number;action?:"refresh"|"more"|"refreshMore";error?:string};

function loadingMore(state:Result|undefined) {
  return state?.action==="more" || state?.action==="refreshMore";
}

export function createChatResults(api:Pick<ChatClient,"searchChats">,changes:EventTarget,filter:()=>ChatSearch|undefined) {
  const [result,display]=createSignal<Result>();
  const [revision,refresh]=createSignal(0);
  const request=latestRequest();
  const current=()=>result()?.filter===filter() ? result() : undefined;
  const pending=()=>{
    const state=current();
    return !!filter() && (!state || !!state.action && !state.error);
  };
  function load(state:Result) {
    const {filter,through}=state;
    function read(base?:Page) {
      const offset=base?.offset ?? 0;
      const limit=Math.min(through-offset,chatSearchRefreshLimit);
      void request.run(()=>chatHits(api,{...filter,limit},base?.items ?? [],offset),
        page=>{
          // Publish the refreshed range together so later rows keep their focus.
          if (page.more && offset+limit<through) read(page);
          else display({filter,page,through:Math.max(1,Math.ceil(page.offset/chatSearchPageSize))*chatSearchPageSize});
        },
        reason=>display({...state,error:requestError(reason) || translate("検索に失敗しました。")}));
    }
    read(state.action==="more" ? state.page : undefined);
  }
  let timer:ReturnType<typeof setTimeout>;
  function cancel() {clearTimeout(timer);request.cancel();}
  function schedule(state:Result) {
    cancel();
    timer=setTimeout(()=>load(state),150);
  }
  function renamed(event:Event) {
    const state=current();
    if (!state) return;
    const {id,title}=(event as CustomEvent<{id:string;title:string}>).detail;
    let page=state.page;
    if (page) {
      const items=page.items.map(hit=>!hit.target.scope && hit.target.id===id ? {...hit,label:title} : hit);
      page={...page,items};
      display({...state,page});
    }
    // A concurrent SQLite search can omit a hit whose owner changed during the scan.
    if (pending()) schedule({...state,page});
  }
  changes.addEventListener("meetingTitleSaved",renamed);
  onCleanup(()=>changes.removeEventListener("meetingTitleSaved",renamed));
  onCleanup(observeWorkspace(changes,change=>{
    if (filter() && ["meeting","meetings","projects","agents","conversation","tasks"].includes(change.kind)) refresh(n=>n+1);
  }));
  createEffect(()=>[filter(),revision()] as const,([value])=>{
    if (!value) {display(undefined);return;}
    const previous=untrack(current);
    const action=loadingMore(previous) ? "refreshMore" : "refresh";
    const state:Result={filter:value,action,through:previous?.through ?? chatSearchPageSize,page:previous?.page};
    display(state);
    schedule(state);
    return cancel;
  });
  return {pending,items:()=>current()?.page?.items,more:()=>current()?.page?.more,error:()=>current()?.error,
    loadingMore:()=>loadingMore(current()),
    next:()=>{
      const state=current();
      if (!state || !state.error && (!state.page?.more || loadingMore(state))) return;
      // While refreshing, extend the fresh range rather than appending to a stale page.
      const next:Result=state.error ? {...state,error:undefined} :
        {...state,action:state.action ? "refreshMore" : "more",through:(state.page?.offset ?? 0)+chatSearchPageSize};
      cancel();
      display(next);
      load(next);
      return loadingMore(next) ? "more" : "refresh";
    }};
}

export function ChatResults(props:{results:ReturnType<typeof createChatResults>;selected?:string;open:(hit:ChatHit)=>void;more:(event:MouseEvent)=>void}) {
  const {results}=props;
  const t=createTranslator(),language=createLanguage();
  const when=createMemo(()=>new Intl.DateTimeFormat(language(),{month:"short",day:"numeric"}));
  return <div class="chat-results">
    <For each={results.items()} keyed={hit=>hit.thread}>{hit=>{
      const owner=()=>hit().label ?? t("個人チャット");
      return <button class="row" aria-current={props.selected===hit().thread ? "true" : "false"} onClick={()=>props.open(hit())}
        aria-description={owner()+" · "+hit().title+"　"+date(hit().updated)}>
        <span class="chat-result-owner">
          {hit().target.scope==="personal" ? <MessagesSquare/> : hit().target.scope==="agent" ? <Bot/> : <NotebookText/>}
          <bdi class="truncate">{owner()}</bdi>
          <Show when={hit().archived}><Archive aria-label={t("保管済み")}/></Show>
          <time datetime={new Date(hit().updated).toISOString()}>{when().format(hit().updated)}</time>
        </span>
        <ChatLabel title={hit().title} hit={hit()}/>
      </button>;
    }}</For>
    <Show when={!results.error()}>
      <Show when={results.more() && !results.loadingMore()}>
        <button class="quiet row" onClick={props.more}>{t("さらに表示")}</button>
      </Show>
      <Show when={results.pending() || !results.items()?.length}>
        <p class="notice" role="status">{results.pending() ? t("検索中…") : t("一致する会話はありません。")}</p>
      </Show>
    </Show>
  </div>;
}
