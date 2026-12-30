import { basename } from "node:path";
import type { SummaryDriveState, SummaryExportRequests, SummaryTarget } from "../contract/library";
import { viewRequestTimeoutMs, type Handlers } from "../contract/request";
import { imageFormat, screenshotFormats } from "../contract/screenshot-format";
import { driveHtml, summaryMedia, summaryDrive, summaryDriveAccount } from "../platform/summary-drive";
import { imagePath, serveSummaryImages } from "../platform/summary-server";
import { exportDirectory } from "../platform/export";
import { rewriteSummaryLinks } from "../storage/summary-links";
import type { WriteImage } from "../platform/summary-attachments";
import { matchesSummaryFile, writeSummaryFile } from "../platform/summary-file";
import { notifyObserver } from "./notify-observer";
import { exportText } from "./library";
import type { Store } from "../storage/store";

export type SummaryFileServices = {
  store: Pick<Store,"documents"|"details"|"summaryExports"|"imageBytes"|"shots"|"published"|"requireImageVersion"|"preferences">;
  png: (image:Uint8Array)=>Promise<Uint8Array>;
  renderMermaid?:(source:string)=>Promise<string|null>;
  references?:ReturnType<typeof summaryReferences>;
  drive?:(signal?:AbortSignal)=>ReturnType<typeof summaryDrive>;
  driveSignal?:AbortSignal;
  manualDrive?:ReturnType<typeof summaryDriveJobs>["manual"];
  driveAccount?:(signal?:AbortSignal)=>Promise<string>;
  loginDrive?:(signal:AbortSignal,loginUntil:number)=>Promise<void>;
  chooseDirectory: () => Promise<string[]>;
  showItemInFolder: (path:string) => void;
  openInObsidian: (path:string) => Promise<boolean>;
};

export function summaryReferences(store:Pick<Store,"summaryExports"|"imageBytes">) {
  let server:ReturnType<typeof serveSummaryImages>|undefined;
  function start(port=store.summaryExports.referencePort() ?? 0) {
    if (!server) {
      try {
        server=serveSummaryImages(port,(document,shot,path)=>{
          const row=store.summaryExports.reference(document,shot);
          if (row && imagePath(referenceKey(row.token)!,document,shot,row.crop)===path) return store.imageBytes(row.meeting,shot);
        });
      } catch { throw new Error("画像参照用のポートを開けません。画像付きで保存してください。"); }
    }
    return server.port!;
  }
  function close() {
    void server?.stop(true);
    server=undefined;
  }
  const port=store.summaryExports.referencePort();
  // A busy port must not prevent recording or opening the app.
  if (port) try { start(port); } catch {}
  let saving=0;
  function release() {
    if (!saving && !store.summaryExports.referencePort()) close();
  }
  return {start,close,release,retain(){
    saving++;
    return ()=>{saving--; release();};
  }};
}

function savedVersion(store:SummaryFileServices["store"],id:string,revision:string):SummaryTarget {
  const current=store.documents.current({id,kind:"summary"});
  if (!current) throw new Error("会議が見つかりません。");
  return {id,current,revision};
}

function snapshot(store:SummaryFileServices["store"],target:SummaryTarget,preview=false) {
  const row=store.summaryExports.markdown(target);
  const {occurrences,mermaidBlocks}=preview || row.body.includes("![") ? summaryMedia(row.body) :
    {occurrences:new Map<string,number>(),mermaidBlocks:0};
  const images=occurrences.size ? store.shots(target.id).filter(shot=>occurrences.has(shot.id) && !shot.hidden)
    .map(({id,crop})=>({id,crop})) : [];
  const digest=Bun.SHA256.hash(JSON.stringify([row,images]),"hex");
  const imageCount=images.reduce((sum,shot)=>sum+occurrences.get(shot.id)!,0);
  return {...row,images,digest,imageCount,mermaidBlocks};
}

function validateImage(store:SummaryFileServices["store"],meeting:string,shot:ReturnType<typeof snapshot>["images"][number]) {
  const current=store.published.images({meeting,shot:shot.id,limit:1,offset:0})[0];
  if (!current || JSON.stringify(current.crop_rect ?? null)!==JSON.stringify(shot.crop)) {
    throw new Error("画像が変更されました。開き直してください。");
  }
}

// The picker admits a specific saved revision. Later generations may move the head independently.
export function localSelection(store:SummaryFileServices["store"],target:SummaryTarget) {
  const {version,title,body,images,digest}=snapshot(store,target);
  function validate() {
    const selected=savedVersion(store,target.id,version);
    if (snapshot(store,selected).digest!==digest) throw new Error("画像が変更されました。開き直してください。");
    return selected;
  }
  async function portable(write:WriteImage) {
    const paths=new Map<string,string>();
    for (const shot of images) {
      const check=()=>validateImage(store,target.id,shot);
      check();
      paths.set(shot.id,await write(store.imageBytes(target.id,shot.id),check));
    }
    return rewriteSummaryLinks(body,id=>paths.get(id));
  }
  function linked(references:SummaryFileServices["references"],existing?:string) {
    if (!images.length) return {body:rewriteSummaryLinks(body,()=>undefined),key:existing && existing+":portable"};
    if (!references) throw new Error("画像を表示できません。");
    const port=references.start();
    const key=existing ?? `local:${port}:${crypto.randomUUID()}`;
    const urls=new Map(images.map(shot=>[shot.id,`http://127.0.0.1:${port}${imagePath(key,version,shot.id,shot.crop)}`]));
    return {body:rewriteSummaryLinks(body,id=>urls.get(id)),key};
  }
  return {version,title,validate,portable,linked};
}

// Older linked copies retain their grant even when the latest destination is portable.
function referenceKey(token?:string) {
  return token?.startsWith("local:") ? token.replace(/:portable$/,"") : undefined;
}

function fileInfo({path,identity,token}: {path:string;identity:string;token:string}) {
  // Keep the signing key private and invalidate stale file operations even when links are reused.
  return {name:basename(path),token:Bun.SHA256.hash(JSON.stringify([token,path,identity]),"hex"),
    ...token.startsWith("local:") && {referenceImages:true}};
}

type DriveServices=Pick<SummaryFileServices,"store"|"png"|"drive"|"renderMermaid"|"driveSignal">;

function transcript(store:DriveServices["store"],id:string) {
  const body=exportText(store,{id,format:"text"});
  return {body,digest:body.trim() ? Bun.SHA256.hash(body,"hex") : undefined};
}

function connectDrive({drive,driveSignal}:DriveServices) {
  driveSignal?.throwIfAborted();
  return drive?.(driveSignal) ?? summaryDrive(undefined,undefined,driveSignal);
}

type UploadRequest=SummaryExportRequests["uploadSummaryDrive"]["params"];

export async function uploadDrive(services:DriveServices,target:Omit<UploadRequest,"runId">,guard?:()=>SummaryTarget) {
  const signal=services.driveSignal;
  signal?.throwIfAborted();
  const validate=()=>{
    signal?.throwIfAborted();
    const saved=snapshot(services.store,guard?.() ?? target);
    if (saved.digest!==target.digest) {
      throw new Error("要約、画像、または Google アカウントが変わりました。もう一度確認してください。");
    }
    return saved;
  };
  const readTranscript=target.transcriptDigest===undefined ? undefined : ()=>{
    validate();
    const current=transcript(services.store,target.id);
    if (!current.digest || current.digest!==target.transcriptDigest) {
      throw new Error("文字起こしが変わりました。もう一度確認してください。");
    }
    return current.body;
  };
  const {body,title,images}=validate();
  const sources=new Map<string,string>();
  let size=0;
  for (const shot of images) {
    validateImage(services.store,target.id,shot);
    const data=services.store.imageBytes(target.id,shot.id);
    const format=imageFormat(data);
    const bytes=format==="webp" ? await services.png(data) : data;
    signal?.throwIfAborted();
    size+=bytes.length;
    if (size>36*1024*1024) throw new Error("画像が多すぎます。画像を減らしてから書き出してください。");
    sources.set(shot.id,`data:${screenshotFormats[format==="webp" ? "png" : format].mime};base64,${Buffer.from(bytes).toString("base64")}`);
  }
  const document=await driveHtml(body,sources,services.renderMermaid,signal);
  guard?.();
  const drive=await connectDrive(services);
  if (drive.email!==target.email) throw new Error("要約、画像、または Google アカウントが変わりました。もう一度確認してください。");
  if (readTranscript) readTranscript();
  else validate();
  return drive.upload(title,document.html,document.images,readTranscript);
}

// Both entry points share admission, ordering and the last accepted link for each saved version.
export function summaryDriveJobs(services:DriveServices,changed:(id:string)=>void) {
  const meetings=new Map<string,Record<string,SummaryDriveState>>();
  const seen=new Set<string>();
  let pending=0;
  let queue=Promise.resolve();
  function enqueue(files:DriveServices,target:SummaryTarget,runId:string,prepare:()=>Omit<UploadRequest,"runId">,allowed?:()=>boolean) {
    const {id}=target;
    if (services.driveSignal?.aborted || seen.has(runId)) return;
    const {version}=services.store.summaryExports.resolve(target);
    const versions=meetings.get(id) ?? {};
    const previous=versions[version];
    seen.add(runId);
    if (!allowed && previous?.pending) return;
    const earlierIssues=previous?.earlierIssues ?? [];
    function retainIssue({runId,result,error}:SummaryDriveState) {
      if (error || result && (!result.verified || result.transcriptVerified===false)) earlierIssues.push({runId,result,error});
    }
    if (previous && !previous.pending) retainIssue(previous);
    const state:SummaryDriveState={runId,pending:true,href:previous?.href,earlierIssues};
    versions[version]=state;
    meetings.set(id,versions);
    const guard=()=>{
      if (allowed && !allowed()) throw new Error("Google Drive の自動保存設定が変わりました。");
      return savedVersion(files.store,id,version);
    };
    let send:()=>ReturnType<typeof uploadDrive>;
    try {
      const request=prepare();
      send=()=>uploadDrive(files,request,guard);
    } catch (error) { send=()=>Promise.reject(error); }
    pending++;
    // One image-heavy document at a time, including identical generations of the same version.
    queue=queue.then(async()=>{
      try {
        state.result=await send();
        versions[version]!.href=state.result.href;
      } catch (error) {
        state.error=error instanceof Error ? error.message : "アップロードを確認できませんでした。再試行の前にマイドライブを確認してください。";
      } finally {
        pending--;
        state.pending=false;
        if (versions[version]!==state) retainIssue(state);
        notifyObserver("Summary export",()=>changed(id));
      }
    });
    notifyObserver("Summary export",()=>changed(id));
    return queue;
  }

  function start(id:string,current:string,email:string,runId:string,revision:number) {
    const preferences=services.store.preferences;
    const allowed=()=>revision===preferences.summaryDriveRevision && preferences.read().summaryDriveEmail===email;
    if (!email || !allowed()) return;
    const target={id,current};
    return enqueue(services,target,runId,()=>({
      ...target,email,digest:snapshot(services.store,target).digest,transcriptDigest:transcript(services.store,id).digest,
    }),allowed);
  }

  function manual(files:DriveServices,target:UploadRequest) {
    void enqueue(files,target,target.runId,()=>target);
  }
  return {start,manual,state:(id:string)=>meetings.get(id),get busy(){return pending>0;}};
}

// Only accepted saves own files. A folder picker still open when quitting cannot start one.
export function localFileSaves() {
  const pending=new Set<Promise<unknown>>();
  let closing=false;
  let deciding=false;
  let failed=false;
  return {
    get busy(){return pending.size>0;},
    beginQuit(){deciding=true;},
    async confirmQuit(ask:()=>Promise<boolean>) {
      deciding=true;
      try {
        const quit=await ask();
        if (!quit) deciding=failed=false;
        return quit;
      } catch (error) {
        deciding=failed=false;
        throw error;
      }
    },
    async run<T>(write:()=>Promise<T>) {
      if (closing) throw new Error("アプリを終了しています。");
      const saving=write();
      pending.add(saving);
      try { return await saving; }
      catch (error) {
        if (deciding || closing) failed=true;
        throw error;
      } finally { pending.delete(saving); }
    },
    shutdown() {
      closing=true;
      if (pending.size || failed) return Promise.allSettled(pending).then(()=>failed);
    },
  };
}

export function summaryExportRequests(services:SummaryFileServices,saves=localFileSaves()):Handlers<SummaryExportRequests> {
  const files=services.store.summaryExports;

  let login:AbortController|undefined;

  function requireDestination(target:SummaryTarget & {token:string}) {
    const file=files.destination(target);
    if (!file || fileInfo(file).token!==target.token) throw new Error("保存先が変わりました。要約を開き直してください。");
    return file;
  }

  return {
    summaryDriveAccount:async({loginUntil})=>{
      const shutdown=services.driveSignal;
      shutdown?.throwIfAborted();
      if (loginUntil!==undefined) {
        if (login) throw new Error("gcloud で認証中です。");
        const remaining=loginUntil-Date.now();
        const timeout="gcloud の認証が時間切れになりました。もう一度認証してください。";
        if (!Number.isSafeInteger(loginUntil) || remaining<=0 || remaining>viewRequestTimeoutMs) throw new Error(timeout);
        const deadline=AbortSignal.timeout(remaining);
        login=new AbortController();
        const signal=AbortSignal.any([login.signal,deadline,...(shutdown ? [shutdown] : [])]);
        try {
          if (!services.loginDrive) throw new Error("gcloud の認証をキャンセルしました。");
          await services.loginDrive(signal,loginUntil);
          signal.throwIfAborted();
          const email=await (services.driveAccount?.(signal) ?? summaryDriveAccount(undefined,undefined,signal));
          signal.throwIfAborted();
          return email;
        } catch (error) {
          if (deadline.aborted || Date.now()>=loginUntil) throw new Error(timeout);
          throw error;
        } finally { login=undefined; }
      }
      return services.driveAccount?.(shutdown) ?? summaryDriveAccount(undefined,undefined,shutdown);
    },
    cancelSummaryDriveLogin:()=>login?.abort(),
    previewSummaryDrive: async target=>{
      const {email}=await connectDrive(services);
      services.driveSignal?.throwIfAborted();
      const {title,imageCount,digest,mermaidBlocks}=snapshot(services.store,target,true);
      return {runId:crypto.randomUUID(),email,title,images:imageCount,mermaidBlocks,digest,transcriptDigest:transcript(services.store,target.id).digest};
    },
    uploadSummaryDrive:target=>{
      if (!services.manualDrive || !target.runId) throw new Error("保存先が変わりました。要約を開き直してください。");
      services.manualDrive(services,target);
    },
    summaryFile: target=>{
      const file=files.destination(target);
      return file ? fileInfo(file) : null;
    },
    saveSummaryFile: async target=>{
      const directory=exportDirectory(await services.chooseDirectory());
      if (!directory) return null;
      return saves.run(async()=>{
        const {references,store}=services;
        const release=target.referenceImages===true ? references?.retain() : undefined;
        try {
          const selection=localSelection(store,target);
          const previous=files.destination(target);
          const key=referenceKey(previous?.token);
          const linked=target.referenceImages===true ? selection.linked(references,key) : undefined;
          return await writeSummaryFile(directory,selection.title,linked?.body ?? selection.portable,({path,identity})=>{
            const latest=files.destination(selection.validate());
            if (latest?.token!==previous?.token || latest?.identity!==previous?.identity) throw new Error("保存先が変わりました。要約を開き直してください。");
            const token=files.remember(selection.version,path,identity,linked ? linked.key : key && key+":portable");
            return fileInfo({path,identity,token});
          });
        } finally { release?.(); }
      });
    },
    openSummaryFile: async target=>{
      const file=requireDestination(target);
      if (!await matchesSummaryFile(file)) throw new Error("元のファイルが見つかりません。もう一度書き出してください。");
      requireDestination(target);
      if (target.app==="finder") return services.showItemInFolder(file.path);
      if (file.token===referenceKey(file.token)) services.references?.start();
      if (target.app!=="obsidian" || !await services.openInObsidian(file.path).catch(()=>false)) {
        throw new Error("Obsidian で開けません。Finder でファイルを確認してください。");
      }
    },
    forgetSummaryFile: target=>{
      files.forget(target,requireDestination(target).token);
      services.references?.release();
    },
  };
}

export function driveShutdown(jobs:{readonly busy:boolean},confirm:()=>Promise<boolean>,quit:()=>void,controller:AbortController) {
  let confirming=false;
  return {
    get confirming(){return confirming;},
    get busy(){return confirming || jobs.busy;},
    holdQuit() {
      if (controller.signal.aborted) return false;
      if (confirming) return true;
      if (!this.busy) {controller.abort(); return false;}
      confirming=true;
      void confirm().then(interrupt=>{
        if (!interrupt) return;
        // Audio shutdown can keep the process alive after the user has stopped saving.
        controller.abort();
        quit();
      }).catch(()=>{}).finally(()=>{confirming=false;});
      return true;
    },
  };
}
