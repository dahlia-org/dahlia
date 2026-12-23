import { requestError, translate, useDisplayLanguage } from "./language";
import { useEffect, useState, type ReactNode } from "react";
import type { Client } from "../contract/api";
import { relativeDocument, type ViewSource } from "../contract/agent-views";
import { ChatMarkdown } from "../../../../packages/ui/src/screens/ChatMarkdown";
import { AgentLinkButton } from "./agents/AgentLinkButton";

const shell=`<!doctype html><meta charset="utf-8"><meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
  <style>body{font:15px/1.6 system-ui;overflow-wrap:anywhere}</style><body></body>`;
const tags=new Set("a abbr address article aside b blockquote br caption cite code col colgroup dd del details div dl dt em figure figcaption footer h1 h2 h3 h4 h5 h6 header hr i kbd li main mark nav ol p pre s section small span strong style sub summary sup table tbody td tfoot th thead time tr u ul".split(" "));
const attributes=new Set("id class title style dir lang colspan rowspan scope open role aria-label".split(" "));

type Link = {label:string;href:string};

function display(frame:HTMLIFrameElement,body:string) {
  const links:Link[]=[];
  const target=frame.contentDocument;
  if (!target?.body) return links;
  const template=document.createElement("template");
  template.innerHTML=body;
  for (const node of template.content.querySelectorAll("*")) {
    if (!template.content.contains(node)) continue;
    if (node.namespaceURI!=="http://www.w3.org/1999/xhtml" || !tags.has(node.localName)) {node.remove();continue;}
    const href=node.localName==="a" && node.getAttribute("href");
    for (const name of node.getAttributeNames()) if (!attributes.has(name)) node.removeAttribute(name);
    if (href) {
      links.push({label:node.textContent?.trim().slice(0,120) || href,href});
      node.replaceWith(...node.childNodes,` [${links.length}]`);
    }
  }
  target.body.replaceChildren(template.content);
  return links;
}

function StaticDocument({path,body,follow}:{path:string;body:string;follow:(href:string)=>void}) {
  const [links,setLinks]=useState<Link[]>([]);
  return <>
    <iframe aria-label={path} sandbox="allow-same-origin" srcDoc={shell} onLoad={event=>setLinks(display(event.currentTarget,body))}/>
    {!!links.length && <nav aria-label={translate("文書内のリンク")} className="actions">{links.map(({label,href},index)=>
      <button key={index} aria-description={href} onClick={()=>follow(href)}>[{index+1}] {label}</button>)}</nav>}
  </>;
}

type Props={api:Pick<Client,"agentFile"|"openViewLink"|"copyAgentLink">;id:string;path:string;standalone?:boolean;actions?:(path:string)=>ReactNode};
export function AgentDocument({api,id,path:entry,standalone,actions}:Props) {
  useDisplayLanguage();
  const [history,setHistory]=useState([entry]);
  const path=history.at(-1)!;
  const [source,setSource]=useState<ViewSource & {path:string}>();
  const [error,setError]=useState("");
  useEffect(()=>{
    let disposed=false,version:string|undefined,timer:ReturnType<typeof setTimeout>;
    async function update() {
      try {
        const content=await api.agentFile({id,path,version});
        if (!disposed && content) {
          version=content.version;setSource({...content,path});setError("");
        }
      } catch (reason) {
        if (!disposed) {setError(requestError(reason));setSource(undefined);version=undefined;}
      }
      if (!disposed) timer=setTimeout(update,document.hidden ? 5000 : 1500);
    }
    void update();
    return ()=>{disposed=true;clearTimeout(timer);};
  },[api,id,path]);
  function follow(href:string) {
    setError("");
    try {
      if (/^(https?:|mailto:)/i.test(href)) {void api.openViewLink({href}).catch(reason=>setError(requestError(reason)));return;}
      const target=relativeDocument(path,href);
      if (target!==path) setHistory(items=>[...items.slice(-49),target]);
    } catch (reason) { setError(requestError(reason)); }
  }
  return <section className="agent-document">
    <div className={standalone ? "toolbar electrobun-webkit-app-region-drag" : "view-document-tools"}>
      {(standalone || history.length>1) && <button className="electrobun-webkit-app-region-no-drag" disabled={history.length===1}
        onClick={()=>{setError("");setHistory(items=>items.slice(0,-1));}}>{translate("戻る")}</button>}
      <small>{path}</small>
      <AgentLinkButton key={path} write={()=>api.copyAgentLink({id,path})}/>
      {actions?.(path)}
    </div>
    {error && <p role="alert">{error}</p>}
    {source?.path===path && (/\.html?$/i.test(path) ? <StaticDocument key={path+source.version} path={path} body={source.body} follow={follow}/> : <div onClick={event=>{
        const link=(event.target as Element).closest("a");
        if (link) {event.preventDefault();follow(link.getAttribute("href") ?? "");}
      }}><ChatMarkdown content={source.body}/></div>)}
  </section>;
}
