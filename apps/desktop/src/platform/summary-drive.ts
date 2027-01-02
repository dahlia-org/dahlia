import { fromMarkdown } from "mdast-util-from-markdown";
import { gfmFromMarkdown } from "mdast-util-gfm";
import { toHast } from "mdast-util-to-hast";
import { gfm } from "micromark-extension-gfm";
import { join } from "node:path";
import { homedir } from "node:os";
import { summaryImageFallback, summaryImageId } from "../contract/summary-image-link";
import { cliPath } from "./cli-path";

const authError="gcloud の認証情報と Google Drive の書き込み権限を確認してください。";
const transferError="アップロードを確認できませんでした。再試行の前にマイドライブを確認してください。";

function deadline(timeout:number,signal?:AbortSignal) {
  const timer=AbortSignal.timeout(timeout);
  return signal ? AbortSignal.any([signal,timer]) : timer;
}

async function quotaProject(signal?:AbortSignal) {
  signal?.throwIfAborted();
  if (process.env.GOOGLE_CLOUD_QUOTA_PROJECT) return process.env.GOOGLE_CLOUD_QUOTA_PROJECT;
  const adc=process.env.GOOGLE_APPLICATION_CREDENTIALS ||
    join(process.env.CLOUDSDK_CONFIG || join(homedir(),".config/gcloud"),"application_default_credentials.json");
  const child=Bun.spawn(["/usr/bin/plutil","-extract","quota_project_id","raw","-o","-",adc],{
    stdin:"ignore",stdout:"pipe",stderr:"ignore",signal:deadline(5_000,signal),
  });
  const project=(await new Response(child.stdout).text()).trim();
  if (await child.exited===0 && /^[a-z0-9-]+$/.test(project)) return project;
}

function gcloudBinary() {
  const PATH=[cliPath(),"/opt/homebrew/share/google-cloud-sdk/bin","/usr/local/share/google-cloud-sdk/bin",
    homedir()+"/google-cloud-sdk/bin"].join(":");
  const binary=Bun.which("gcloud",{PATH});
  if (!binary) throw new Error("gcloud が見つかりません。Google Cloud CLI をインストールしてください。");
  return binary;
}

const driveScope="https://www.googleapis.com/auth/drive";

export async function loginSummaryDrive(signal:AbortSignal,loginUntil:number,chooseClient:()=>Promise<string|undefined>) {
  const binary=gcloudBinary();
  if (process.env.GOOGLE_APPLICATION_CREDENTIALS) throw new Error("GOOGLE_APPLICATION_CREDENTIALS が指定されています。指定先の認証情報を確認してください。");
  const client=await chooseClient();
  signal.throwIfAborted();
  // After sleep the native picker can return before the abort timer runs.
  if (!client || Date.now()>=loginUntil) throw new Error("gcloud の認証をキャンセルしました。");
  const scopes=["openid","https://www.googleapis.com/auth/userinfo.email","https://www.googleapis.com/auth/cloud-platform",
    "https://www.googleapis.com/auth/sqlservice.login",driveScope+".file"];
  try {
    const child=Bun.spawn([binary,"auth","application-default","login","--quiet","--client-id-file="+client,"--scopes="+scopes.join(",")],{
      stdin:"ignore",stdout:"ignore",stderr:"ignore",signal:AbortSignal.any([signal,AbortSignal.timeout(180_000)]),
    });
    if (await child.exited===0 && !signal.aborted) return;
  } catch {}
  throw new Error("gcloud の認証が完了しませんでした。ブラウザでの承認と Google Cloud CLI の設定を確認してください。");
}

async function gcloudAccess(signal?:AbortSignal) {
  signal?.throwIfAborted();
  const binary=gcloudBinary();
  try {
    const child=Bun.spawn([binary,"auth","application-default","print-access-token","--quiet"],{
      stdin:"ignore",stdout:"pipe",stderr:"ignore",signal:deadline(30_000,signal),
    });
    const token=(await new Response(child.stdout).text()).trim();
    if (await child.exited===0 && token && !/\s/.test(token)) return {token,project:await quotaProject(signal)};
  } catch {}
  throw new Error(authError);
}

type Transport=(url:string,init:RequestInit)=>Promise<Response>;

type InlineObject={inlineObjectProperties?:{embeddedObject?:{imageProperties?:object}}};
type Tab={
  tabProperties:{tabId:string;title:string};
  documentTab?:{
    inlineObjects?:Record<string,InlineObject>;
    body?:{content?:{paragraph?:{elements?:{textRun?:{content?:string}}[]}}[]};
  };
};
type DocumentTabs={revisionId:string;tabs:Tab[]};

async function finishDocument(request:Transport,id:string,images:number,readTranscript?:()=>string) {
  const url=`https://docs.googleapis.com/v1/documents/${id}`;
  const read=async(full=false):Promise<DocumentTabs>=>{
    const body=full ? ",body(content(paragraph(elements(textRun(content)))))" : "";
    const response=await request(`${url}?includeTabsContent=true&fields=revisionId,tabs(tabProperties,documentTab(inlineObjects${body}))`,{});
    if (!response.ok) throw new Error();
    return response.json();
  };
  const write=async(requiredRevisionId:string,requests:object[])=>{
    if (!requiredRevisionId) throw new Error();
    const response=await request(url+":batchUpdate",{
      method:"POST",headers:{"Content-Type":"application/json"},
      body:JSON.stringify({writeControl:{requiredRevisionId},requests}),
    });
    if (!response.ok) throw new Error();
    return response.json() as Promise<{writeControl:{requiredRevisionId:string};replies:{addDocumentTab?:{tabProperties:{tabId:string}}}[]}>;
  };
  const checkImages=(tab:Tab)=>Object.values(tab.documentTab?.inlineObjects ?? {})
    .filter(item=>item.inlineObjectProperties?.embeddedObject?.imageProperties).length===images;
  let verified=!images;
  try {
    const doc=await read();
    const first=doc.tabs[0]!;
    verified=checkImages(first);
    if (!readTranscript) return {verified};
    if (doc.tabs.length!==1 || !first.tabProperties.tabId) throw new Error();
    const added=await write(doc.revisionId,[
      {updateDocumentTabProperties:{tabProperties:{tabId:first.tabProperties.tabId,title:"要約"},fields:"title"}},
      {addDocumentTab:{tabProperties:{title:"文字起こし",index:1}}},
    ]);
    const tabId=added.replies[1]?.addDocumentTab?.tabProperties.tabId;
    if (!tabId || tabId===first.tabProperties.tabId) throw new Error();
    const text=readTranscript();
    await write(added.writeControl.requiredRevisionId,[{insertText:{location:{tabId,index:1},text}}]);
    const {tabs}=await read(true);
    const transcript=tabs[1];
    const actual=transcript?.documentTab?.body?.content?.flatMap(row=>row.paragraph?.elements ?? [])
      .map(element=>element.textRun?.content ?? "").join("");
    verified=checkImages(tabs[0]!);
    return {verified,transcriptVerified:tabs[0]?.tabProperties.title==="要約" && transcript?.tabProperties.tabId===tabId &&
      transcript.tabProperties.title==="文字起こし" && actual===text+"\n"};
  } catch {
    // Drive has already created the file. Keep its link even when a later Docs request fails.
    return readTranscript ? {verified,transcriptVerified:false} : {verified};
  }
}

async function driveClient(access:typeof gcloudAccess,send:Transport,signal?:AbortSignal) {
  const {token,project}=await access(signal);
  const headers:Record<string,string>={Authorization:"Bearer "+token};
  if (project) headers["X-Goog-User-Project"]=project;
  const request=(url:string,init:RequestInit={})=>{
    signal?.throwIfAborted();
    return send(url,{...init,redirect:"error",signal:deadline(60_000,signal),headers:{...headers,...init.headers}});
  };
  const about=await request("https://www.googleapis.com/drive/v3/about?fields=user(emailAddress)")
    .then(response=>response.ok ? response.json() : null).catch(()=>null) as {user?:{emailAddress?:string}}|null;
  const email=about?.user?.emailAddress;
  if (typeof email!=="string" || !email) throw new Error(authError);
  return {email,request};
}

export async function summaryDrive(access=gcloudAccess,send:Transport=fetch,signal?:AbortSignal) {
  const {email,request}=await driveClient(access,send,signal);
  return {email,async upload(title:string,html:string,images:number,readTranscript?:()=>string) {
    const boundary=crypto.randomUUID();
    const metadata={name:title,mimeType:"application/vnd.google-apps.document"};
    const body=`--${boundary}\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n${JSON.stringify(metadata)}\r\n`+
      `--${boundary}\r\nContent-Type: text/html; charset=UTF-8\r\n\r\n${html}\r\n--${boundary}--\r\n`;
    const response=await request("https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart&fields=id",{
      method:"POST",headers:{"Content-Type":`multipart/related; boundary=${boundary}`},body,
    }).catch(()=>null);
    if (response?.status===401 || response?.status===403) throw new Error(authError);
    const file=response?.ok && await response.json().catch(()=>null) as {id?:string}|null;
    if (!file || typeof file.id!=="string" || !/^[\w-]+$/.test(file.id)) throw new Error(transferError);
    const href=`https://docs.google.com/document/d/${file.id}/edit`;
    if (!images && !readTranscript) return {href,verified:true};
    const docs:Transport=async(url,init)=>{
      if (init.method!=="POST") return request(url,init);
      // Each write uses the token whose identity we just verified. Recheck consent after the last await.
      const current=await driveClient(access,send,signal);
      if (current.email!==email) throw new Error(authError);
      readTranscript?.();
      return current.request(url,init);
    };
    return {href,...await finishDocument(docs,file.id,images,readTranscript)};
  }};
}

function driveMarkup(markdown:string,image:(id:string)=>string|undefined) {
  const tree=fromMarkdown(markdown,{extensions:[gfm()],mdastExtensions:[gfmFromMarkdown()]});
  const parts:string[]=[];
  const blocks=new Map<number,string>();
  // Only the rendered tree excludes unused footnotes and excess table cells.
  function render(node:ReturnType<typeof toHast>) {
    if (node.type==="root") return node.children.forEach(render);
    if (node.type==="text") { parts.push(Bun.escapeHTML(node.value)); return; }
    if (node.type!=="element") return;
    const {tagName:tag,properties,children}=node;
    if (tag==="a") {
      const href=String(properties.href ?? "");
      if (!/^https?:\/\//i.test(href)) return children.forEach(render);
      parts.push(`<a href="${Bun.escapeHTML(href)}">`);
    } else if (tag==="img") {
      const url=String(properties.src ?? "");
      const alt=String(properties.alt ?? "");
      const id=summaryImageId(url);
      const source=id && image(id);
      parts.push(source ? `<img alt="${Bun.escapeHTML(alt)}" width="600" src="${Bun.escapeHTML(source)}"/>`
        : Bun.escapeHTML(alt || (id ? "" : summaryImageFallback(url))));
      return;
    } else if (tag==="input") {
      parts.push(`<input type="checkbox" disabled=""${properties.checked ? ' checked=""' : ""}/>`);
      return;
    } else if (tag==="br" || tag==="hr") {
      parts.push(`<${tag}/>`);
      return;
    } else {
      const code=children[0];
      if (tag==="pre" && code?.type==="element" && code.tagName==="code" &&
          String(code.properties.className).toLowerCase()==="language-mermaid" && code.children[0]?.type==="text") {
        const text=code.children[0].value;
        if (text.trim()) {
          blocks.set(parts.length,text.replace(/\r?\n$/,""));
          // Docs imports font styles on the text span, not on the surrounding pre.
          parts.push(`<pre><code class="language-mermaid"><span style="font-family:'Courier New';background-color:#f1f3f4">${Bun.escapeHTML(text)}</span></code></pre>`);
          return;
        }
      }
      const {className,align,id,start,dataFootnotes}=properties;
      let attrs=dataFootnotes ? ' data-footnotes="true"' : "";
      if (Array.isArray(className)) attrs+=` class="${Bun.escapeHTML(className.join(" "))}"`;
      if (id) attrs+=` id="${Bun.escapeHTML(String(id))}"`;
      if (typeof start==="number") attrs+=` start="${start}"`;
      if (align) attrs+=` style="text-align:${align}"`;
      parts.push(`<${tag}${attrs}>`);
    }
    children.forEach(render);
    parts.push(`</${tag}>`);
  }
  render(toHast(tree));
  return {blocks,parts};
}

export function summaryMedia(markdown:string) {
  const occurrences=new Map<string,number>();
  const {blocks}=driveMarkup(markdown,id=>{
    occurrences.set(id,(occurrences.get(id) ?? 0)+1);
    return undefined;
  });
  return {occurrences,mermaidBlocks:blocks.size};
}

export async function driveHtml(markdown:string,sources:Map<string,string>,renderMermaid?:(source:string)=>Promise<string|null>,signal?:AbortSignal) {
  let images=0, size=0;
  function count(source:string) {
    size+=source.length;
    if (size>48*1024*1024) throw new Error("画像が多すぎます。画像を減らしてから書き出してください。");
    images++;
  }
  const {blocks,parts}=driveMarkup(markdown,id=>{
    const source=sources.get(id);
    if (source) count(source);
    return source;
  });
  for (const [index,source] of blocks) {
    signal?.throwIfAborted();
    const png=await renderMermaid?.(source).catch(()=>null);
    // Keep the Markdown parser's escaped <pre><code> for invalid diagrams.
    if (png===null) continue;
    if (!png || png.length>8_000_000 || !/^iVBORw0KGgo[A-Za-z0-9+/]+=*$/u.test(png)) {
      throw new Error("Mermaid の図を画像に変換できません。記法と図の大きさを確認してください。");
    }
    count(png);
    parts[index]=`<p><img alt="Mermaid" width="600" src="data:image/png;base64,${png}"></p>`;
  }
  const content=parts.join("");
  return {html:`<!doctype html><html><head><meta charset="utf-8"></head><body>${content}</body></html>`,images};
}

// Drive's about endpoint also accepts read-only credentials. Check the grant without creating a file.
export async function summaryDriveAccount(access=gcloudAccess,send:Transport=fetch,signal?:AbortSignal) {
  const credentials=await access(signal);
  signal?.throwIfAborted();
  const info=await send("https://www.googleapis.com/oauth2/v1/tokeninfo",{
    method:"POST",redirect:"error",signal:deadline(15000,signal),
    body:new URLSearchParams({access_token:credentials.token}),
  }).then(response=>response.ok ? response.json() : null).catch(()=>null) as {scope?:string}|null;
  const scopes=info?.scope?.split(" ");
  if (!scopes?.includes(driveScope) && !scopes?.includes(driveScope+".file")) throw new Error(authError);
  return (await summaryDrive(async()=>credentials,send,signal)).email;
}
