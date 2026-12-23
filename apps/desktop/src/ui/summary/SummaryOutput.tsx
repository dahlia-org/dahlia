import { useEffect, useRef, useState } from "react";
import { Check, Copy, Download, FileText, MessageSquare, Text } from "lucide-react";
import { ChatMarkdown } from "../../../../../packages/ui/src/screens/ChatMarkdown";
import type { Client } from "../../contract/api";
import type { ReferencePreview } from "../../contract/assistant";
import type { SummaryTarget } from "../../contract/library";
import { requestError, translate } from "../language";
import { richText } from "./rich-text";
import { ShareSummary } from "./ShareSummary";
import { SummaryExport } from "./SummaryExport";
import { SummaryMenu, type SummaryAction } from "./SummaryMenu";
import "./output.css";

type Props = {
  api:Client; body:string; preview:boolean; target?:SummaryTarget; disabled:boolean;
  openChat:(thread:string)=>void; configureChat?:()=>void;
};

export function SummaryOutput({api,body,preview,target,disabled,openChat,configureChat}:Props) {
  const content=useRef<HTMLDivElement>(null);
  const [original,setOriginal]=useState<ReferencePreview>();
  const [busy,setBusy]=useState(false);
  const [message,notify]=useState("");
  const [error,report]=useState("");
  useEffect(()=>{
    if (!message) return;
    const timer=setTimeout(()=>notify(""),3500);
    return ()=>clearTimeout(timer);
  },[message]);

  async function copy(format:"markdown"|"docs"|"slack") {
    if (format!=="markdown" && !content.current) return;
    report(""); notify(""); setBusy(true);
    try {
      const html=format==="markdown" ? undefined : richText(content.current!,format==="slack");
      await api.copySummary({html,markdown:body});
      notify(translate("コピーしました"));
    } catch (reason) { report(requestError(reason)); }
    finally { setBusy(false); }
  }
  async function share() {
    if (!target || target.revision || disabled || busy) return;
    report(""); notify(""); setBusy(true);
    try { setOriginal(await api.previewReference({id:target.id,kind:"transcript"})); }
    catch (reason) { report(requestError(reason)); }
    finally { setBusy(false); }
  }

  const actions:SummaryAction[]=[{label:translate("Markdown をコピー"),icon:Text,run:()=>copy("markdown")}];
  if (preview) actions.push(
    {label:translate("Google Docs 用にコピー"),icon:FileText,run:()=>copy("docs")},
    {label:translate("Slack 用にコピー"),icon:MessageSquare,run:()=>copy("slack")},
  );
  return <>
    <div className="summary-output" aria-busy={busy}>
      {preview ? <SummaryMenu label={translate("コピー")} icon={Copy} actions={actions} disabled={busy || !body.trim()}/>
        : <button type="button" disabled={busy || !body.trim()} onClick={()=>copy("markdown")}><Copy/>{translate("Markdown をコピー")}</button>}
      {target ? <SummaryExport api={api} target={target} disabled={disabled || busy || !!original} notify={notify} report={report}
        share={target.revision ? undefined : share}/>
        : <button type="button" disabled aria-description={translate("保存してから書き出せます")}><Download/>{translate("書き出し")}</button>}
      {message && <span role="status"><Check aria-hidden/>{message}</span>}
    </div>
    {error && <p role="alert">{error}</p>}
    {original && target && <ShareSummary api={api} id={target.id} summary={target.current} original={original}
      disabled={disabled} openChat={openChat} configureChat={configureChat} cancel={()=>setOriginal(undefined)}/>}
    {preview && <div className="summary" ref={content}><ChatMarkdown content={body}/></div>}
  </>;
}
