import { useState } from "react";
import { ArrowUp, Check, Image, ListPlus, Pause, Pencil, Play, RotateCcw, Trash2, X } from "lucide-react";
import { translate } from "../language";
import { destinationLabel, resolveDestination } from "../reasoning";
import type { Model } from "../../contract/provider";
import { chatCommand } from "../../contract/assistant";
import { ImagePreview } from "./ChatImages";
import { WaitingReference } from "./ChatReferences";
import { canPromote, canSteer, type WaitingEdit, type WaitingItemView } from "../../contract/chat-queue";
import type { useChatQueue } from "./useChatQueue";

type Outbox=ReturnType<typeof useChatQueue>;
type ItemProps={item:WaitingItemView; outbox:Outbox};

function WaitingImages({item,outbox}:ItemProps) {
  const [selected,show]=useState<number>();
  const {images}=item.request;
  if (!images) return null;
  const {group,count}=images;
  function remove(index:number) {
    void outbox.change({action:"removeImage",id:item.id,group,index});
  }
  return <div className="waiting-images">
    {Array.from({length:count},(_,index)=><span key={index}>
      <button type="button" aria-haspopup="dialog" aria-label={translate("添付画像 {0}",index+1)} onClick={()=>show(index)}><Image/>{index+1}</button>
      <button type="button" aria-label={translate("画像 {0} を外す",index+1)} disabled={!!outbox.queue.editing || outbox.queue.sending===item.id} onClick={()=>remove(index)}><X/></button>
    </span>)}
    {selected!==undefined && <ImagePreview start={selected} count={count} load={index=>outbox.loadImage(item.id,group,index)} close={()=>show(undefined)}/>}
  </div>;
}

function EditWaiting({item,outbox,initial}:ItemProps & {initial:WaitingEdit}) {
  const [draft,display]=useState(initial);
  const {prompt,references,token}=draft;
  const valid=prompt.trim() && chatCommand(prompt)===chatCommand(item.request.prompt);
  const cancel=()=>outbox.change({action:"cancel",id:item.id,token});
  function edit(next:WaitingEdit) {
    display(next);
    void outbox.change({action:"draft",...next});
  }
  return <form onSubmit={event=>{
    event.preventDefault();
    if (valid) void outbox.change({action:"save",...draft});
  }}>
    <textarea autoFocus aria-label={translate("待機中の質問を編集")} value={prompt} onChange={event=>edit({...draft,prompt:event.target.value})} onKeyDown={event=>{
      if (event.nativeEvent.isComposing || event.keyCode===229) return;
      if (event.key==="Escape") { event.preventDefault(); cancel(); }
      if (event.key==="Enter" && event.metaKey) { event.preventDefault(); event.currentTarget.form?.requestSubmit(); }
    }}/>
    {!!references?.length && <div className="reference-chips">{references.map(source=><WaitingReference key={source.digest} source={source}
      previewReference={outbox.previewReference} remove={()=>edit({...draft,references:references.filter(item=>item!==source)})}/>)}</div>}
    <button type="button" onClick={cancel}>{translate("キャンセル")}</button>
    <button disabled={!valid}><Check/>{translate("保存")}</button>
  </form>;
}

function WaitingItem({item,outbox,index,running,catalog}:ItemProps & {index:number;running:boolean;catalog?:Model[]}) {
  const {queue,change,blocked,steerAttempt}=outbox;
  const {expected,external,searchMeetings,references,prompt,images,freshSession}=item.request;
  const sending=queue.sending===item.id;
  const editing=queue.editing?.id===item.id ? queue.editing : undefined;
  const steer=steerAttempt && canSteer(item.request);
  const promote=canPromote(queue,index) && !blocked && (index>0 || (running ? steer : outbox.paused));
  const label=running && !steer ? translate("次に送信") : translate("今すぐ送信");
  return <li aria-busy={sending}>
    <span className="waiting-number">{index+1}</span>
    <div className="waiting-body">
      <div className="waiting-meta">
        {freshSession && <strong>{translate("新しいセッション")}</strong>}
        {sending && <strong role="status">{translate("送信中…")}</strong>}
        <bdi>{destinationLabel(expected,catalog)}</bdi>
        {references?.length && <span>{translate("参照 {0} 件",references.length)}</span>}
        {searchMeetings && <span>{translate("全会議の検索")}</span>}
        {item.request.followTranscript && <span>{translate("今回のみ · 新しい確定発話を含む")}</span>}
        {searchMeetings==="withCanvas" && <span>{translate("キャンバスへのアクセス")}</span>}
        {external && <bdi>{external.host} / {external.service}</bdi>}
      </div>
      {editing ? <EditWaiting key={editing.token} initial={editing} item={item} outbox={outbox}/> : <div className="waiting-text">{prompt}</div>}
      {images && <WaitingImages key={images.group} item={item} outbox={outbox}/>}
    </div>
    {!editing && !sending && <div className="waiting-actions">
      {promote && <button type="button" aria-label={label} onClick={()=>change({action:"promote",id:item.id})}><ArrowUp/></button>}
      <button type="button" aria-label={translate("待機中の質問を編集")} aria-description={translate("編集")} disabled={!!queue.editing}
        onClick={()=>change({action:"edit",id:item.id})}><Pencil/></button>
      <button type="button" aria-label={translate("待機列から削除")} disabled={!!queue.editing}
        onClick={()=>change({action:"remove",id:item.id})}><Trash2/></button>
    </div>}
  </li>;
}

export function WaitingList({outbox,running,catalog}:{outbox:Outbox;running:boolean;catalog?:Model[]}) {
  const {queue,change,paused,blocked,resume,pause,accountRevision}=outbox;
  if (!queue.items.length) return null;
  const head=queue.items[0];
  const changedConnection=accountRevision!==undefined && head.request.expected.accountRevision!==accountRevision;
  const skip=translate("スキップして続行");
  const inherit=queue.items[0].request.freshSession && (!queue.items[1] || chatCommand(queue.items[1].request.prompt));
  return <section className="chat-queue" aria-label={translate("送信待ち")}>
    <header><ListPlus/><strong aria-live="polite">{translate("送信待ち · {0} 件",queue.items.length)}</strong>
      <small>{queue.editing ? translate("編集中は送信を保留します") : paused ? translate("一時停止") : translate("画面を移動しても送信します")}</small>
      {!queue.error && (blocked ? <button type="button" disabled={!!queue.editing} onClick={resume}>{skip}</button>
        : <button type="button" disabled={!!queue.editing} onClick={paused ? resume : pause}>{paused ? <Play/> : <Pause/>}{paused ? translate("再開") : translate("一時停止")}</button>)}
    </header>
    {queue.error && <div className="waiting-error" role="alert">
      {changedConnection ? <><span>{translate("接続が変わったため保留しました。送信先と添付を確認してください。")}</span>
        <button type="button" disabled={!!queue.editing || !resolveDestination(head.request.expected,catalog)} onClick={()=>change({action:"reconfirm",id:head.id,accountRevision})}>{translate("現在の接続でこの1件を送信")}</button></>
        : <><span>{queue.error}</span><button type="button" disabled={!!queue.editing} onClick={()=>change({action:"retry",id:head.id})}><RotateCcw/>{translate("再試行")}</button></>}
      {!inherit && <button type="button" disabled={!!queue.editing} onClick={()=>change({action:"skip",id:queue.items[0].id})}>{skip}</button>}
    </div>}
    <ol>{queue.items.map((item,index)=><WaitingItem key={item.id} item={item} index={index} outbox={outbox} running={running} catalog={catalog}/>)}</ol>
  </section>;
}
