import { createContext, useContext, useEffect, useMemo, useRef, useState, type ReactNode } from "react";
import { Check, Copy, FileText, MessageSquare, Sparkles, Text } from "lucide-react";
import { ChatMarkdown } from "../../../lib/screens/ChatMarkdown";
import type { Client, State } from "../../contract/api";
import type { Generation, ReferencePreview } from "../../contract/assistant";
import type { DocumentPage } from "../../contract/library";
import type { SummaryImageReview } from "../../contract/summary-images";
import { SummaryStyleSelect } from "../GenerationOptions";
import { requestError, translate } from "../language";
import { SummaryDiagram } from "./SummaryDiagram";
import { richText } from "./rich-text";
import { ShareSummary } from "./ShareSummary";
import { SummaryExport } from "./SummaryExport";
import { SummaryDraftRecovery } from "./SummaryDraftRecovery";
import { SummaryHistory } from "./SummaryHistory";
import { SummaryImagePicker } from "./SummaryImagePicker";
import { SummaryMenu, type SummaryAction } from "./SummaryMenu";
import { SummaryOrigin } from "./SummaryOrigin";
import { summaryImageId } from "../../contract/summary-image-link";
import { Reference, SummaryReferences } from "./SummaryReferences";
import { SummaryRegenerate, type SummaryDraft } from "./SummaryRegenerate";
import "./output.css";

type Props = Pick<State,"summaryDrives" | "generating" | "recordings" | "generation" | "shots"> & {
  api:Client; changes:EventTarget; id:string; current?:string | null; draft:boolean; trashed?:boolean;
  reportSummarySave:(version:string,message:string)=>void;
  openChat:(thread:string)=>void; visitShot:(shot:string)=>void; openSummarySettings:(focus?:string)=>void; openAISettings:()=>void;
};

const ImageContext=createContext<Pick<Props,"api"|"id"|"visitShot"> & {visible:Map<string,Props["shots"][number]>;disabled:boolean} | null>(null);

function EmbeddedShot({shotId,alt}:{shotId:string;alt:string}) {
  const {visible,api,id,visitShot,disabled}=useContext(ImageContext)!;
  const shot=visible.get(shotId);
  return shot ? <Reference key={`${shot.id}:${shot.version}`} api={api} id={id} shot={shot} alt={alt} visit={visitShot} disabled={disabled}/>
    : alt || translate("画像を表示できません。");
}

function localImage(url:string,alt:string) {
  const shotId=summaryImageId(url);
  if (shotId) return <EmbeddedShot shotId={shotId} alt={alt}/>;
}

function renderCodeBlock({code,language,children}:{code:string;language?:string;children:ReactNode}) {
  return language?.toLowerCase()==="mermaid" ? <SummaryDiagram key={code} source={code}>{children}</SummaryDiagram> : children;
}

export function Summary({reportSummarySave,summaryDrives,api,changes,id,current,draft,trashed,generating,recordings,shots,generation,openChat,visitShot,openSummarySettings,openAISettings}:Props) {
  const content=useRef<HTMLDivElement>(null);
  const [page,setPage]=useState<DocumentPage>();
  const [revision,setRevision]=useState("");
  const [selection,select]=useState("");
  const [review,setReview]=useState<{images:SummaryImageReview;request:Generation}>();
  const [composing,setComposing]=useState(false);
  const [inputs,setInputs]=useState<SummaryDraft>({prompt:"",style:""});
  const [working,setBusy]=useState(false);
  const [exporting,setExporting]=useState(false);
  const [original,setOriginal]=useState<ReferencePreview>();
  const [message,notify]=useState("");
  const [error,setError]=useState("");
  const busy=working || !!review || selection!==revision;
  useEffect(()=>{
    let cancelled=false;
    const load:Promise<DocumentPage>=draft ? Promise.resolve({current:null,body:"",history:[]}) : api.document({id,kind:"summary",revision:selection || undefined});
    load.then(result=>{
      if (cancelled) return;
      if (selection && selection===result.currentVersion) { select(""); return; }
      setRevision(selection);
      setPage(result);
    }).catch(reason=>{ if (!cancelled) { select(revision); setError(requestError(reason)); } });
    return ()=>{ cancelled=true; };
  },[api,id,draft,selection,current]);
  useEffect(()=>{
    if (!message) return;
    const timer=setTimeout(()=>notify(""),3500);
    return ()=>clearTimeout(timer);
  },[message]);

  async function generate(request:Generation) {
    if (!page || working || generating || revision || page.current!==request.base) return;
    setComposing(false);
    setReview(undefined);
    setBusy(true); setError("");
    try {
      if (!request.imageSelection) {
        const images=await api.reviewSummaryImages({id,model:request.model});
        if (images.candidates.length) {
          setReview({images,request});
          return;
        }
        request={...request,imageSelection:{revision:images.revision,included:[]}};
      }
      await api.generate(request);
      setPage(await api.document({id,kind:"summary"}));
      setInputs(current=>({...current,prompt:"",model:undefined})); setComposing(false);
    } catch (reason) { setError(requestError(reason)); }
    finally { setBusy(false); }
  }
  async function adopt() {
    if (!page || busy || generating) return;
    setBusy(true);
    try {
      setPage(await api.saveDocument({id,kind:"summary",body:page.body,base:page.current,restoreFrom:revision}));
      setRevision("");
      select("");
      setError("");
    } catch (reason) { setError(requestError(reason)); }
    finally { setBusy(false); }
  }
  const version=revision || page?.currentVersion || "";
  const drive=summaryDrives?.[version];
  const markdown=page?.imageMarkdown ?? page?.body ?? "";
  const visible=useMemo(()=>new Map(shots.filter(shot=>!shot.hidden && !trashed).map(shot=>[shot.id,shot])),[shots,trashed]);
  const hasContent=!!page?.current && (page.summaryOnlyImages?.some(id=>visible.has(id)) ?? true);
  async function copy(format:"markdown"|"docs"|"slack") {
    if (!page || format!=="markdown" && !content.current) return;
    setError(""); notify(""); setExporting(true);
    try {
      const html=format==="markdown" ? undefined : richText(content.current!,format==="slack");
      await api.copySummary({html,markdown});
      notify(translate("コピーしました"));
    } catch (reason) { setError(requestError(reason)); }
    finally { setExporting(false); }
  }
  async function share() {
    if (revision || busy || generating || exporting) return;
    setError(""); notify(""); setExporting(true);
    try { setOriginal(await api.previewReference({id,kind:"transcript"})); }
    catch (reason) { setError(requestError(reason)); }
    finally { setExporting(false); }
  }

  const copies:SummaryAction[]=[
    {label:translate("Markdown をコピー"),icon:Text,run:()=>copy("markdown")},
    {label:translate("Google Docs 用にコピー"),icon:FileText,run:()=>copy("docs")},
    {label:translate("Slack 用にコピー"),icon:MessageSquare,run:()=>copy("slack")},
  ];
  const {prompt,style,model}=inputs;
  const request=page && {id,operation:"summary",prompt,base:page.current,detail:style || generation.summaryStyle,model} satisfies Generation;
  const actions=request && <fieldset className="actions generate" disabled={busy || !!generating}>
    <input aria-label={translate("生成の追加指示")} placeholder={translate("追加の指示（任意）")} value={prompt} onChange={event=>setInputs({...inputs,prompt:event.target.value})}/>
    <SummaryStyleSelect value={style} change={style=>setInputs({...inputs,style})} defaultStyle={generation.summaryStyle}/>
    {generation.summaryConfigured ? <button onClick={()=>generate(request)}>
      <Sparkles/>{generating==="summary" ? translate("生成中…") : translate("AI で生成")}</button>
      : <button onClick={()=>openSummarySettings()}><Sparkles/>{translate("AI を設定")}</button>}
  </fieldset>;
  const alert=error && <p role="alert">{error}</p>;
  return <section className="editor" data-kind="summary" aria-busy={busy} data-unsaved={busy || !!error || !!prompt || undefined}>
    <SummaryDraftRecovery key={id} api={api} id={id}/>
    {review && <SummaryImagePicker api={api} id={id} review={review.images} model={review.request.model} busy={working || !!generating}
      stale={!page || page.current!==review.request.base} cancel={()=>setReview(undefined)}
      confirm={imageSelection=>generate({...review.request,imageSelection})}/>}
    {!page?.current ? <>{alert}{page && <div className="empty document-start">
      <FileText/><b>{translate("{0}を作成",translate("要約"))}</b>
      <p>{generation.summaryConfigured ? translate("会議の内容を設定したモデルに送って要約を生成します。") : translate("AI で生成するにはモデルを選びます。")}</p>
      {actions}
    </div>}</> : <>
      <div className="summary-tools">
        <SummaryHistory page={page} revision={revision} choose={select} disabled={busy}/>
        <SummaryOrigin key={revision || page.current} source={page.source} recordings={recordings}/>
        <div className="summary-output" aria-busy={exporting}>
          <SummaryMenu label={translate("コピー")} icon={Copy} actions={copies} disabled={exporting || !hasContent}/>
          <SummaryExport key={`${id}:${page.current}:${revision}`} api={api} changes={changes} version={version} target={{id,current:page.current,revision:revision || undefined}} disabled={busy || !!generating || exporting || !!original}
            saveFailed={reason=>{
              const number=page.history.length-page.history.findIndex(item=>item.id===version);
              reportSummarySave(version,translate("第{0}版の要約を Markdown に保存できませんでした。{1}",number,requestError(reason)));
            }}
            drive={drive} openSettings={()=>openSummarySettings("summary.autoDrive")}
            canSave={hasContent && !trashed} hasImages={markdown.includes("![")} share={revision ? undefined : share}/>
          {message && <span role="status"><Check aria-hidden/>{message}</span>}
          {revision ? <>
            <button disabled={busy} onClick={()=>select("")}>{translate("現在の版に戻る")}</button>
            <button className="adopt" disabled={busy || !!generating} onClick={adopt}>{translate("この版を現在の版にする")}</button>
          </> : <button className="regenerate" aria-haspopup="dialog" disabled={busy || !!generating} onClick={()=>setComposing(true)}>
            <Sparkles/>{generating==="summary" ? translate("生成中…") : translate("再生成")}</button>}
        </div>
      </div>
      {composing && !revision && request && <SummaryRegenerate api={api} changes={changes} generation={generation} draft={inputs} change={setInputs} disabled={busy || !!generating}
        close={()=>setComposing(false)} submit={async()=>{
          if (generation.summaryConfigured || request.model) await generate(request);
          else { setComposing(false); openSummarySettings(); }
        }}/>}
      {alert}
      {original && !revision && <ShareSummary api={api} id={id} summary={page.current} original={original} disabled={busy || !!generating}
        openChat={openChat} configureChat={generation.chatConfigured ? undefined : openAISettings} cancel={()=>setOriginal(undefined)}/>}
      {!!page.summaryImageIds?.length && <SummaryReferences api={api} id={id} shots={shots}
        references={page.summaryImageIds} visit={visitShot} disabled={busy || !!trashed}/>}
      <ImageContext.Provider value={{api,id,visitShot,visible,disabled:busy}}>
        <div className="summary" ref={content}><ChatMarkdown content={markdown} renderCodeBlock={renderCodeBlock} localImage={localImage}/></div>
      </ImageContext.Provider>
    </>}
  </section>;
}
