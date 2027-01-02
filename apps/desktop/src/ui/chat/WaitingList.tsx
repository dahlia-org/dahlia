import { createEffect, createMemo, createSignal, For, Show, untrack } from "solid-js";
import { ArrowUp, Check, Image, ListPlus, Pencil, Trash2, X } from "@lucide/solid";
import { chatCommand, type Conversation, type ReferencePreview, type ReferenceSnapshot } from "../../contract/assistant";
import { canPromote, canSteer, queueStatus, type ChatAddress, type OutboxCommand, type OutboxView,
  type WaitingEdit, type WaitingItemView } from "../../contract/chat-queue";
import type { ChatClient } from "../../contract/chat-window";
import type { Model } from "../../contract/provider";
import { createTranslator } from "../language";
import { destinationLabel, resolveDestination } from "../reasoning";
import { ImagePreview, ReferenceChip } from "./ChatAttachments";

type Props={
  queue:OutboxView["queue"];data:Conversation;catalog?:Model[];address:ChatAddress;
  api:Pick<ChatClient,"previewReference"|"outboxImage">;change:(command:OutboxCommand)=>Promise<void>;
};

function Reference(props:{api:Props["api"];source:ReferenceSnapshot;remove:()=>void}) {
  const [preview,show]=createSignal<ReferencePreview|null>();
  createEffect(()=>props.source,source=>{
    let active=true;
    void props.api.previewReference(source).then(value=>{
      if (active) show(value.digest===source.digest ? value : null);
    },()=>{if (active) show(null);});
    return ()=>{active=false;};
  });
  return <ReferenceChip source={props.source} preview={preview()} remove={props.remove}/>;
}

function EditWaiting(props:{initial:WaitingEdit;original:string;api:Props["api"];change:Props["change"]}) {
  const t=createTranslator();
  // Keep this editor for the lifetime of the edit token, including echoes of older keystrokes.
  let draft=untrack(()=>props.initial);
  const [text,display]=createSignal(draft);
  let field!:HTMLTextAreaElement;
  createEffect(()=>true,()=>{field.value=draft.prompt;field.focus();});
  const valid=(value:WaitingEdit)=>!!value.prompt.trim() && chatCommand(value.prompt)===chatCommand(props.original);
  const cancel=()=>props.change({action:"cancel",id:draft.id,token:draft.token});
  function edit(change:Partial<WaitingEdit>) {
    draft={...draft,...change};
    display(draft);
    void props.change({...draft,action:"draft"});
  }
  function updatePrompt() {
    if (field.value!==draft.prompt) edit({prompt:field.value});
  }
  function save() {
    if (!field.dataset.composing && valid(draft)) void props.change({...draft,action:"save"});
  }
  return <form onSubmit={event=>{event.preventDefault();save();}}>
    <textarea ref={field} aria-label={t("待機中の質問を編集")}
      onCompositionStart={()=>{field.dataset.composing="true";}}
      onCompositionEnd={()=>{delete field.dataset.composing;updatePrompt();}}
      onBlur={()=>{delete field.dataset.composing;}}
      onInput={event=>{if (!field.dataset.composing && !event.isComposing) updatePrompt();}}
      onKeyDown={event=>{
        if (field.dataset.composing || event.isComposing || event.keyCode===229 || event.repeat) return;
        if (event.key==="Escape") {event.preventDefault();void cancel();}
        if (event.key==="Enter" && event.metaKey) {event.preventDefault();save();}
      }}/>
    <Show when={text().references?.length}><div class="reference-chips">
      <For each={text().references}>{source=><Reference api={props.api} source={source}
        remove={()=>edit({references:draft.references?.filter(item=>item!==source)})}/>}</For>
    </div></Show>
    <button type="button" onClick={cancel}>{t("キャンセル")}</button>
    <button disabled={!valid(text())}><Check/>{t("保存")}</button>
  </form>;
}

function Images(props:{item:WaitingItemView;list:Props;disabled:boolean}) {
  const t=createTranslator();
  const [selected,show]=createSignal<number>();
  const images=()=>props.item.request.images!;
  return <div class="waiting-images">
    <For each={Array.from({length:images().count},(_,index)=>index)}>{index=><span>
      <button type="button" aria-haspopup="dialog" aria-label={t("添付画像 {0}",index+1)} onClick={()=>show(index)}><Image/>{index+1}</button>
      <button type="button" aria-label={t("画像 {0} を外す",index+1)} disabled={props.disabled}
        onClick={()=>props.list.change({action:"removeImage",id:props.item.id,group:images().group,index})}><X/></button>
    </span>}</For>
    <Show when={selected()!==undefined}>
      <ImagePreview start={selected()!} count={images().count} load={index=>props.list.api.outboxImage({
        ...props.list.address,item:props.item.id,group:images().group,index})} close={()=>show(undefined)}/>
    </Show>
  </div>;
}

export function WaitingList(props:Props) {
  const t=createTranslator();
  const status=createMemo(()=>queueStatus(props.queue,props.data));
  const editing=()=>props.queue.editing;
  const head=()=>props.queue.items[0]!;
  const changedConnection=()=>props.data.accountRevision!==undefined && head().request.expected.accountRevision!==props.data.accountRevision;
  const inherit=()=>head().request.freshSession && (!props.queue.items[1] || chatCommand(props.queue.items[1].request.prompt));
  const skip=()=>t("スキップして続行");
  return <section class="chat-queue" aria-label={t("送信待ち")}>
    <header><ListPlus/><strong aria-live="polite">{t("送信待ち · {0} 件",props.queue.items.length)}</strong>
      <small>{editing() ? t("編集中は送信を保留します") : status().paused ? t("一時停止") : t("画面を移動しても送信します")}</small>
      <Show when={!props.queue.error}>
        <button type="button" disabled={!!editing()} onClick={()=>props.change({action:status().blocked || status().paused ? "resume" : "pause"})}>
          {status().blocked ? skip() : status().paused ? t("再開") : t("一時停止")}
        </button>
      </Show>
    </header>
    <Show when={props.queue.error}><div class="waiting-error" role="alert">
      <Show when={changedConnection()} fallback={<>
        <span>{props.queue.error}</span>
        <button disabled={!!editing()} onClick={()=>props.change({action:"retry",id:head().id})}>{t("再試行")}</button>
      </>}>
        <span>{t("接続が変わったため保留しました。送信先と添付を確認してください。")}</span>
        <button disabled={!!editing() || !resolveDestination(head().request.expected,props.catalog)}
          onClick={()=>props.change({action:"reconfirm",id:head().id,accountRevision:props.data.accountRevision!})}>{t("現在の接続でこの1件を送信")}</button>
      </Show>
      <Show when={!inherit()}><button disabled={!!editing()} onClick={()=>props.change({action:"skip",id:head().id})}>{skip()}</button></Show>
    </div></Show>
    <ol><For each={props.queue.items} keyed={item=>item.id}>{(item,index)=>{
      const request=()=>item().request;
      const sending=()=>props.queue.sending===item().id;
      const token=()=>editing()?.id===item().id && editing()?.token;
      const steer=()=>status().steerAttempt && canSteer(request());
      const promote=()=>canPromote(props.queue,index()) && !status().blocked && (index()>0 || (props.data.running ? steer() : status().paused));
      return <li aria-busy={sending() ? "true" : "false"}>
        <span class="waiting-number">{index()+1}</span>
        <div class="waiting-body">
          <div class="waiting-meta">
            <Show when={request().freshSession}><strong>{t("新しいセッション")}</strong></Show>
            <Show when={sending()}><strong role="status">{t("送信中…")}</strong></Show>
            <bdi>{destinationLabel(request().expected,props.catalog)}</bdi>
            <Show when={request().references?.length}>{count=><span>{t("参照 {0} 件",count())}</span>}</Show>
            <Show when={request().searchMeetings}><span>{t("全会議の検索")}</span></Show>
            <Show when={request().followTranscript}><span>{t("今回のみ · 新しい確定発話を含む")}</span></Show>
            <Show when={request().searchMeetings==="withCanvas"}><span>{t("キャンバスへのアクセス")}</span></Show>
            <Show when={request().external}>{service=><bdi>{service().host} / {service().service}</bdi>}</Show>
          </div>
          <Show when={token()} keyed fallback={<div class="waiting-text">{request().prompt}</div>}>
            {_token=><EditWaiting initial={editing()!} original={request().prompt} api={props.api} change={props.change}/>}
          </Show>
          <Show when={request().images?.group} keyed>
            {_group=><Images item={item()} list={props} disabled={!!editing() || sending()}/>}
          </Show>
        </div>
        <Show when={!token() && !sending()}><div class="waiting-actions">
          <Show when={promote()}><button aria-label={props.data.running && !steer() ? t("次に送信") : t("今すぐ送信")}
            onClick={()=>props.change({action:"promote",id:item().id})}><ArrowUp/></button></Show>
          <button aria-label={t("待機中の質問を編集")} disabled={!!editing()} onClick={()=>props.change({action:"edit",id:item().id})}><Pencil/></button>
          <button aria-label={t("待機列から削除")} disabled={!!editing()} onClick={()=>props.change({action:"remove",id:item().id})}><Trash2/></button>
        </div></Show>
      </li>;
    }}</For></ol>
  </section>;
}
