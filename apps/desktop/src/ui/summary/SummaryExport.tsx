import { useEffect, useState } from "react";
import { Download, FileOutput, FolderOpen, Link2Off, NotebookPen, Send } from "lucide-react";
import type { Client } from "../../contract/api";
import type { SummaryFile, SummaryTarget } from "../../contract/library";
import { requestError, translate } from "../language";
import { SummaryMenu, type SummaryAction } from "./SummaryMenu";

type Props = {
  api:Client; target:SummaryTarget; disabled:boolean; share?:()=>void;
  notify:(message:string)=>void; report:(error:string)=>void;
};

export function SummaryExport({api,target,disabled,share,notify,report}:Props) {
  const {id,current,revision}=target;
  const [file,setFile]=useState<SummaryFile|null>();
  const [busy,setBusy]=useState(false);
  useEffect(()=>{
    let active=true;
    api.summaryFile({id,current,revision}).then(result=>{if (active) setFile(result);}).catch(reason=>{
      if (active) {setFile(null);report(requestError(reason));}
    });
    return ()=>{active=false;};
  },[api,id,current,revision,report]);

  async function perform(action:"save"|"forget"|"finder"|"obsidian") {
    if (busy || disabled) return;
    setBusy(true); report(""); notify("");
    try {
      if (action==="save") {
        const saved=await api.saveSummaryFile(target);
        if (saved) { setFile(saved); notify(translate("書き出しました")); }
      } else if (file) {
        const request={...target,token:file.token};
        if (action==="forget") {
          await api.forgetSummaryFile(request);
          setFile(null); notify(translate("保存先を解除しました。ファイルは残っています。"));
        } else await api.openSummaryFile({...request,app:action});
      }
    } catch (reason) { report(requestError(reason)); }
    finally { setBusy(false); }
  }

  const actions:SummaryAction[]=[{
    label:translate(file ? "別のコピーを保存…" : "Markdown で保存…"), icon:FileOutput,
    detail:translate("この版の要約だけを保存"), run:()=>perform("save"),
  }];
  if (share) actions.push({label:translate("Google ドキュメントに書き出す…"), icon:Send,
    detail:translate("要約と文字起こしをチャットで共有"),run:share});
  if (file) actions.push(
    {label:translate("Finder で表示"),icon:FolderOpen,detail:file.name,separate:true,run:()=>perform("finder")},
    {label:translate("Obsidian で開く"),icon:NotebookPen,run:()=>perform("obsidian")},
    {label:translate("保存先を解除"),icon:Link2Off,detail:translate("ファイルは削除しません"),run:()=>perform("forget")},
  );
  const locked=disabled || busy || file===undefined;
  return <>
    <SummaryMenu icon={Download} label={translate("書き出し")} actions={actions} disabled={locked}/>
    {file && <button type="button" className="summary-file" disabled={locked} onClick={()=>perform("finder")}
      aria-description={translate("Finder で表示")} aria-label={translate("{0} を Finder で表示",file.name)}>
      <FolderOpen aria-hidden/><span>{file.name}</span>
    </button>}
  </>;
}
