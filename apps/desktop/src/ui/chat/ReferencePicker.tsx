import { createEffect, createMemo, createSignal, For, onCleanup, Show, untrack } from "solid-js";
import { ChatLabel, chatHits } from "./ChatHits";
import { Archive, ArrowLeft, Bot, Check, MessagesSquare, NotebookText, Search, X } from "@lucide/solid";
import type { ChatHit, ReferencePreview, ReferenceSource } from "../../contract/assistant";
import type { Attachment } from "../../contract/chat-draft";
import type { ChatClient } from "../../contract/chat-window";
import type { Meeting } from "../../contract/library";
import { language, requestError } from "../language-core";
import { createTranslator } from "../language";
import { date } from "../time";
import { availableChats, navigateReferences, referenceLabel } from "./reference-selection";

type Props={
  api:Pick<ChatClient,"search"|"searchChats"|"previewReference">;thread:string;meetings:boolean;
  items:Attachment[];disabled:boolean;attach:(item:Attachment)=>void;close:()=>void;
};

function Results(props:Props & {query:string;chat:boolean;select:(source:ReferenceSource)=>void}) {
  const t=createTranslator();
  const [rows,meetings]=createSignal<Meeting[]>([]);
  const [hits,chats]=createSignal<ChatHit[]>([]);
  const [more,page]=createSignal(false);
  const [pending,loading]=createSignal(true);
  const [error,fail]=createSignal("");
  const visible=createMemo(()=>availableChats(hits(),props.thread,props.items));
  let active=true,offset=0;
  const {api,query,chat}=untrack(()=>({api:props.api,query:props.query,chat:props.chat}));
  async function load(previous:ChatHit[]=[]) {
    loading(true);
    try {
      if (chat) {
        const result=await chatHits(api,{query,surface:"references"},previous,offset);
        if (!active) return;
        offset=result.offset;
        chats(result.items);
        page(result.more);
      } else {
        const result=await api.search({query,surface:"references"});
        if (active) meetings(result.items);
      }
    } catch (reason) {if (active) fail(requestError(reason));}
    finally {if (active) loading(false);}
  }
  const timer=setTimeout(()=>void load(),!query ? 0 : chat ? 150 : 180);
  onCleanup(()=>{active=false;clearTimeout(timer);});
  return <div class="reference-results">
    <For each={rows()}>{row=><div class="reference-meeting">
      <span><bdi>{row.title}</bdi><time>{new Date(row.created).toLocaleDateString(language())}</time></span>
      <For each={["summary","transcript"] as const}>{kind=>
        <button type="button" class="quiet" disabled={props.items.some(item=>item.source.id===row.id && item.source.kind===kind)}
          onClick={()=>props.select({id:row.id,kind})}>{referenceLabel(kind)}</button>}
      </For>
    </div>}</For>
    <Show when={chat}><div class="chat-results">
      <For each={visible()}>{hit=>{
        const Icon=hit.target.scope==="personal" ? MessagesSquare : hit.target.scope==="agent" ? Bot : NotebookText;
        const owner=()=>hit.label ?? t("個人チャット");
        return <button type="button" class="row" aria-description={owner()+" · "+hit.title+"　"+date(hit.updated)}
          onClick={()=>props.select({kind:"thread",id:hit.thread,position:hit.position})}>
          <span class="chat-result-owner"><Icon/><bdi class="truncate">{owner()}</bdi>
            {hit.archived && <Archive aria-label={t("保管済み")}/>}
            <time datetime={new Date(hit.updated).toISOString()}>{new Date(hit.updated).toLocaleDateString(language(),{month:"short",day:"numeric"})}</time>
          </span>
          <ChatLabel title={hit.title} hit={hit}/>
        </button>;
      }}</For>
      <Show when={more() && !pending() && !error()}><button type="button" class="quiet row" onClick={()=>load(hits())}>{t("さらに表示")}</button></Show>
    </div></Show>
    <Show when={error()}><p role="alert">{error()}</p></Show>
    <Show when={pending()}><p role="status">{t("検索中…")}</p></Show>
    <Show when={!pending() && !error() && !more() && !visible().length && !rows().length}>
      <p role="status">{chat ? t("一致する会話はありません。") : t("条件に合う会議がありません")}</p>
    </Show>
  </div>;
}

function Review(props:Props & {source:ReferenceSource}) {
  const t=createTranslator();
  const [preview,display]=createSignal<ReferencePreview>();
  const [error,fail]=createSignal("");
  const source=untrack(()=>props.source);
  let active=true;
  onCleanup(()=>{active=false;});
  void props.api.previewReference(source).then(value=>{if (active) display(value);},reason=>{if (active) fail(requestError(reason));});
  return <Show when={preview()} fallback={error() ? <p role="alert">{error()}</p> : <p role="status">{t("読み込み中…")}</p>} keyed>{item=>
    <div class="reference-review">
      <bdi>{item.title}</bdi>
      <small>{referenceLabel(source.kind)} · {new Date(item.date).toLocaleString(language())}</small>
      {item.count && <p>{source.position ? t("一致した発言までの {0} 件。画像は含みません。",item.count)
        : t("最新の発言までの {0} 件。画像は含みません。",item.count)}
        {item.limited && t(" 長いため一部だけを表示・送信します。")}</p>}
      <pre class="reference-preview" tabindex={0}>{item.body}</pre>
      <div class="actions"><span>{t("質問を送信するまで共有されません。")}</span>
        <button class="primary" type="button" disabled={props.disabled} onClick={()=>props.attach({source,preview:item})}><Check/>{t("参照に追加")}</button>
      </div>
    </div>
  }</Show>;
}

export function ReferencePicker(props:Props) {
  const t=createTranslator();
  let dialog!:HTMLDialogElement;
  const [chat,switchTab]=createSignal(!untrack(()=>props.meetings));
  const [query,search]=createSignal("");
  const [source,select]=createSignal<ReferenceSource>();
  const filter=createMemo(()=>({chat:chat(),query:chat() ? query().trim() : query()}));
  const title=()=>source() ? t("送信する内容を確認") : t("参照を追加");
  const placeholder=()=>chat() ? t("会話名・発言を検索") : t("参照する会議を検索");
  createEffect(()=>true,()=>{dialog.showModal();return ()=>dialog.close();});
  createEffect(()=>[chat(),source()] as const,([,selected])=>dialog.querySelector<HTMLElement>(selected ? ".reference-back" : "input")?.focus());
  return <dialog ref={dialog} class="reference-picker" aria-label={title()}
    onKeyDown={event=>{if (!source()) navigateReferences(dialog,event);}}
    onCancel={event=>{event.preventDefault();if (source()) select(undefined);else props.close();}}>
    <header><Show when={source()}><button class="quiet reference-back" type="button" onClick={()=>select(undefined)} aria-label={t("戻る")}><ArrowLeft/></button></Show>
      <strong>{title()}</strong><button class="quiet" type="button" aria-label={t("閉じる")} onClick={props.close}><X/></button></header>
    <Show when={source()} keyed fallback={<>
      <Show when={props.meetings}><div class="search-scopes" role="group" aria-label={t("検索対象")}>
        <button type="button" aria-pressed={!chat() ? "true" : "false"} onClick={()=>switchTab(false)}><NotebookText/>{t("ミーティング")}</button>
        <button type="button" aria-pressed={chat() ? "true" : "false"} onClick={()=>switchTab(true)}><MessagesSquare/>{t("チャット")}</button>
      </div></Show>
      <label class="reference-query"><Search/><input type="search" maxlength={256} placeholder={placeholder()} aria-label={placeholder()}
        value={query()} onInput={event=>search(event.currentTarget.value)}/></label>
      <Show when={filter()} keyed>{value=><Results {...props} {...value} select={select}/>}</Show>
    </>}>{value=><Review {...props} source={value}/>}</Show>
  </dialog>;
}
