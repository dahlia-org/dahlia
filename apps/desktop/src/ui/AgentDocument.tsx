import { createEffect, createSignal, onCleanup, Show } from "solid-js";
import type { JSX } from "@solidjs/web";
import { relativeDocument } from "../contract/agent-views";
import { latestRequest } from "./workspace-changes";
import { CopyButton } from "./CopyButton";
import { ChatMarkdown } from "../../lib/screens/ChatMarkdown";
import { display, shell, watchDocument, type DocumentAPI, type DocumentSource, type Link } from "./agent-document";
import { requestError } from "./language-core";
import { createTranslator } from "./language";

function StaticDocument(props:{source:DocumentSource;follow:(href:string)=>void}) {
  const t = createTranslator();
  const [links,setLinks] = createSignal<Link[]>([]);
  return <>
    <iframe aria-label={props.source.path} sandbox="allow-same-origin" srcdoc={shell}
      onLoad={event=>setLinks(display(event.currentTarget,props.source.body))}/>
    <Show when={links().length>0}><nav aria-label={t("文書内のリンク")} class="actions">
      {links().map(({label,href},index)=><button aria-description={href} onClick={()=>props.follow(href)}>[{index+1}] {label}</button>)}
    </nav></Show>
  </>;
}

export function AgentDocument(props:{api:DocumentAPI;id:string;path:string;standalone?:boolean;actions?:(path:string)=>JSX.Element}) {
  const t = createTranslator();
  const [history,setHistory] = createSignal([props.path]);
  const path = ()=>history().at(-1)!;
  const [source,setSource] = createSignal<DocumentSource>();
  const [error,setError] = createSignal("");
  const opening=latestRequest();
  onCleanup(opening.cancel);
  function report(message:string) {
    opening.cancel();
    setError(message);
  }
  createEffect(path,current=>watchDocument(props.api,props.id,current,setSource,report));
  function follow(href:string) {
    report("");
    if (/^(https?:|mailto:)/i.test(href)) {
      void opening.run(()=>props.api.openViewLink({href}),()=>{},reason=>setError(String(reason)));
      return;
    }
    try {
      const target=relativeDocument(path(),href);
      if (target!==path()) setHistory(items=>[...items.slice(-49),target]);
    } catch (reason) { setError(String(reason)); }
  }
  return <section class="agent-document">
    <div class={props.standalone ? "toolbar electrobun-webkit-app-region-drag" : "view-document-tools"}>
      <Show when={props.standalone || history().length>1}>
        <button class="electrobun-webkit-app-region-no-drag" disabled={history().length===1}
          onClick={()=>{report("");setHistory(items=>items.slice(0,-1));}}>{t("戻る")}</button>
      </Show>
      <small>{path()}</small>
      <Show when={path()} keyed>{current=><><CopyButton link label={t("文書のリンクをコピー")} write={()=>props.api.copyAgentLink({id:props.id,path:current})}/>{props.actions?.(current)}</>}</Show>
    </div>
    {error() && <p role="alert">{requestError(error())}</p>}
    <Show when={source()?.path===path() && source()} keyed>{current=>
      /\.html?$/i.test(current.path) ? <StaticDocument source={current} follow={follow}/> : <div onClick={event=>{
        const link = (event.target as Element).closest("a");
        if (link) {event.preventDefault();follow(link.getAttribute("href") ?? "");}
      }}><ChatMarkdown content={current.body}/></div>
    }</Show>
  </section>;
}
