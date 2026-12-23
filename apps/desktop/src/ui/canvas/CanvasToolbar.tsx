import { CodeXml, Copy, Download, Eye, History, Maximize2 } from "lucide-react";
import type { Client } from "../../contract/api";
import type { DocumentPage } from "../../contract/library";
import { translate, requestError } from "../language";
import { date } from "../time";
import { CanvasLink } from "./CanvasLink";
import { ConfirmButton } from "../ConfirmButton";

type Props={
  api:Pick<Client,"showCanvas"|"copyCanvasLink"|"deleteCanvas">; id:string; page:DocumentPage; revision:string;
  meetingTitle:string; deleteLocked:boolean;
  available:boolean; busy:boolean; stale:boolean; dirty:boolean; empty:boolean; preview:boolean;
  select:(id:string)=>void; toggle:()=>void; save:()=>void; output:(copy:boolean)=>void; report:(message:string)=>void;
};

export function CanvasToolbar({api,id,page,revision,meetingTitle,deleteLocked,available,busy,stale,dirty,empty,preview,select,toggle,save,output,report}:Props) {
  const base=page.current;
  const open=translate("別ウィンドウで開く");
  const png=translate("PNG で保存");
  const copy=translate("画像をコピー");
  return <div className="canvas-toolbar">
    {!!page.current && page.history.length>1 && <label>
      <History aria-hidden/>
      <select aria-label={translate("{0}の履歴", "Canvas")} disabled={busy || dirty || stale} value={revision} onChange={event=>select(event.target.value)}>
        <option value="">{translate("現在の版")}</option>
        {page.history.filter(item=>item.id!==page.currentVersion).map(item=><option key={item.id} value={item.id}>
          {date(item.created)} · {item.origin}</option>)}
      </select>
    </label>}
    {dirty && <span>{translate("未保存")}</span>}
    {!empty && <button onClick={toggle}>{preview ? <><CodeXml/>{translate("本文")}</> : <><Eye/>{translate("プレビュー")}</>}</button>}
    {(dirty || revision) && <button className="save" disabled={busy || stale} onClick={save}>{revision ? translate("この版を復元") : translate("保存")}</button>}
    {available && <div className="canvas-actions">
      {page.current && !revision && !dirty && <>
        <button className="canvas-icon" aria-label={png} data-hint={png} disabled={busy} onClick={()=>output(false)}><Download/></button>
        <button className="canvas-icon" aria-label={copy} data-hint={copy} disabled={busy} onClick={()=>output(true)}><Copy/></button>
      </>}
      <CanvasLink compact copy={()=>api.copyCanvasLink({id})}/>
      {base && !revision && !dirty && <div className="canvas-manage">
        <ConfirmButton key={base} label={translate("キャンバスを削除")} disabled={busy || stale || deleteLocked}
          message={translate("「{0}」のキャンバスとすべての版を削除します。会議や要約は残ります。この操作は取り消せません。",meetingTitle || translate("新しいミーティング"))}
          accept={()=>void api.deleteCanvas({id,base}).catch(reason=>report(requestError(reason)))}/>
      </div>}
      <button className="canvas-icon" aria-label={open} data-hint={dirty || revision ? translate("保存版を別窓で表示") : open}
        onClick={()=>void api.showCanvas({id}).catch(reason=>report(requestError(reason)))}><Maximize2/></button>
    </div>}
  </div>;
}
