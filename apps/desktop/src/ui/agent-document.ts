import type { Client } from "../contract/api";
import type { ViewSource } from "../contract/agent-views";

export type DocumentAPI = Pick<Client,"agentFile"|"openViewLink"|"copyAgentLink">;
export type DocumentSource = ViewSource & {path:string};

export const shell=`<!doctype html><meta charset="utf-8"><meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
  <style>body{font:15px/1.6 system-ui;overflow-wrap:anywhere}</style><body></body>`;
const tags=new Set("a abbr address article aside b blockquote br caption cite code col colgroup dd del details div dl dt em figure figcaption footer h1 h2 h3 h4 h5 h6 header hr i kbd li main mark nav ol p pre s section small span strong style sub summary sup table tbody td tfoot th thead time tr u ul".split(" "));
const attributes=new Set("id class title style dir lang colspan rowspan scope open role aria-label".split(" "));

export type Link = {label:string;href:string};

export function display(frame:HTMLIFrameElement,body:string) {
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

export function watchDocument(api:DocumentAPI,id:string,path:string,setSource:(source?:DocumentSource)=>void,setError:(message:string)=>void) {
  let disposed=false,version:string|undefined,timer:ReturnType<typeof setTimeout>;
  async function update() {
    try {
      const content=await api.agentFile({id,path,version});
      if (!disposed && content) {
        version=content.version;setSource({...content,path});setError("");
      }
    } catch (reason) {
      if (!disposed) {setError(String(reason));setSource(undefined);version=undefined;}
    }
    if (!disposed) timer=setTimeout(update,document.hidden ? 5000 : 1500);
  }
  void update();
  return ()=>{disposed=true;clearTimeout(timer);};
}
