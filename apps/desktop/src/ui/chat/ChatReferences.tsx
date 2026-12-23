import { useEffect, useState } from "react";
import { MessagesSquare, NotebookText, X } from "lucide-react";
import type { ChatClient } from "../../contract/chat-window";
import type { ReferencePreview, ReferenceSnapshot, ReferenceSource } from "../../contract/assistant";
import { language, translate } from "../language";
import { referenceLabel, ReferencePicker } from "./ReferencePicker";
import type { Attachment } from "../../contract/chat-draft";

type Props={api:ChatClient; thread?:string; meetings:boolean; items:Attachment[]; change:(items:Attachment[])=>void;
  disabled:boolean; expanded:boolean; toggle:(open:boolean)=>void; removeOnly:boolean};

function ReferenceChip({source,preview,disabled,remove}:{source:ReferenceSource;preview:ReferencePreview;disabled:boolean;remove:()=>void}) {
  return <div>
    <details><summary aria-description={preview.title}>
      {source.kind==="thread" ? <MessagesSquare/> : <NotebookText/>}
      <bdi>{preview.title}</bdi><span>{referenceLabel(source.kind)}</span></summary>
      <small>{new Date(preview.date).toLocaleString(language())}</small>
      <pre className="reference-preview" tabIndex={0}>{preview.body}</pre>
    </details>
    <button className="quiet" type="button" disabled={disabled} aria-description={translate("参照を外す")}
      aria-label={translate("「{0}」の参照を外す",preview.title)} onClick={remove}><X/></button>
  </div>;
}

export function WaitingReference({previewReference,source,remove}:{previewReference:ChatClient["previewReference"];source:ReferenceSnapshot;remove:()=>void}) {
  const [preview,show]=useState<ReferencePreview|null>();
  useEffect(()=>{
    let active=true;
    previewReference(source).then(result=>{if (active) show(result.digest===source.digest ? result : null);},()=>{if (active) show(null);});
    return ()=>{active=false;};
  },[source,previewReference]);
  if (preview) return <ReferenceChip source={source} preview={preview} disabled={false} remove={remove}/>;
  return <div><small role="status">{referenceLabel(source.kind)} · {preview===null ? translate("確認した内容を取得できません。参照を外してください。") : translate("読み込み中…")}</small>
    <button type="button" aria-label={translate("参照を外す")} onClick={remove}><X/></button></div>;
}

export function ChatReferences({api,thread,meetings,items,change,disabled,expanded,toggle,removeOnly}:Props) {
  return <>
    {!!items.length && <div className="reference-chips">
      {items.map(item=><ReferenceChip key={item.preview.digest} {...item} disabled={disabled} remove={()=>change(items.filter(other=>other!==item))}/>)}
      <small>{removeOnly ? translate("このコマンドを使うには参照を外してください。") : translate("選択したタイトル・日時・本文は今回だけ送信します。回答は履歴に残ります。")}</small>
    </div>}
    {expanded && <ReferencePicker api={api} thread={thread} meetings={meetings} items={items} disabled={disabled} close={()=>toggle(false)}
      attach={item=>{change([...items,item]);toggle(false);}}/>}
  </>;
}
