import { managedPiVersion, type Harness } from "../contract/pi-launch";
import { externalPi } from "./external-pi";
import { copyFile, mkdir, rename, realpath, rm, symlink } from "node:fs/promises";
import { join } from "node:path";
import { subscriptions, type Subscription } from "../contract/assistant";
import { gatewayHost, isGateway, serviceName, type Gateway, type GatewayService, type IntakeConnection } from "../contract/gateway";
import { workerFiles } from "./pi-resources";
import { isModelFailure, modelError } from "./pi-failures";
import { connectedCatalog, type PiCatalog } from "./pi-models";
import type { ModelKeys } from "./pi-secrets";
import { PiSteering } from "./pi-steering";
import type { Harnesses } from "./harnesses";
import { PiVolumes } from "./pi-volumes";
import { PiReviews } from "./pi-reviews";
import { harnessName, RuntimeUnavailable, ModelFailure, ModelUnavailable, thinkingPreviewLimit, type GenerationScheduler, type IntakeProvider, type Completion, type Delta, type ExternalAccess, type Model, type ProviderRuntime, type ReadObservation, type RegisterSteering, type ToolAccess } from "../contract/provider";

function usesKeychain(provider:string) {
  return provider!=="openai-codex" && !isGateway(provider);
}

type Invocation = Pick<Completion,"tools"|"external"|"beforeSend"|"onDispatch"|"registerReviewer"> & {delta?:Delta;register?:RegisterSteering};
type Launch = {read?():{binary?:string;managed?:boolean;revision?:string}; registry(): string; environment(): Promise<Record<string, string>>};

export function browserLogin(provider:string, address:string) {
  const url = new URL(address);
  const gateway=isGateway(provider);
  const origin = gateway ? `https://${provider}` : provider==="anthropic" ? "https://claude.ai" : "https://auth.openai.com";
  if ((!gateway && !Object.hasOwn(subscriptions,provider)) || url.origin!==origin || url.pathname!==(gateway ? "/oidc/v1/authorize" : "/oauth/authorize") || url.username || url.password) {
    throw new Error("ログイン画面を確認できません。");
  }
  return url.href;
}

export async function readReply(stdout:ReadableStream<Uint8Array>, delta?:Delta, steering?:PiSteering) {
  if (!delta && !steering) return JSON.parse(await new Response(stdout).text());
  let pending = "", result:unknown;
  const reader = stdout.getReader();
  const decoder = new TextDecoder("utf-8",{fatal:true});
  while (true) {
    const {done,value} = await reader.read();
    pending += decoder.decode(value,{stream:!done});
    if (done) break;
    let end:number;
    while ((end=pending.indexOf("\n"))>=0) {
      const event = JSON.parse(pending.slice(0,end));
      pending = pending.slice(end+1);
      if (result!==undefined) throw new Error("応答の順序が不正です。");
      if (typeof event.delta==="string") delta?.(event.delta);
      else if (typeof event.thinking==="boolean") delta?.thinking?.(event.thinking,typeof event.summary==="string" ? event.summary : undefined);
      else if (typeof event.result==="string" || isModelFailure(event.result)) result=event.result;
      else if (!steering?.receive(event)) throw new Error("応答を読み取れません。");
    }
  }
  if (pending || result===undefined) throw new Error("応答が途中で終了しました。");
  return result;
}

export function toolBridge(tools:ToolAccess|undefined, signal:AbortSignal, external?:ExternalAccess, reviews?:PiReviews, beforeSend?:()=>void) {
  const pages=new Map<number,AbortController>();
  return async (message:unknown, child:{send(response:object):void})=>{
    if (signal.aborted || !message || typeof message!=="object" || reviews?.receive(message)) return;
    const {id,name,args,review}=message as Record<string,unknown>;
    if (typeof id!=="number" || !Number.isSafeInteger(id) || typeof name!=="string") return;
    if (review==="cancelPage") {
      pages.get(id)?.abort();
      return;
    }
    if (review==="page") {
      const request=new AbortController();
      if (pages.has(id)) return;
      pages.set(id,request);
      let allowed=false;
      try {
        if (external?.interactiveMcp && !external.intake && external.page) {
          allowed=await external.page(name,args,AbortSignal.any([signal,request.signal]));
        }
      } catch { allowed=false; }
      finally { pages.delete(id); }
      if (!signal.aborted && !request.signal.aborted) try { child.send({id,allowed}); } catch { return; }
      return;
    }
    if (review==="discover") {
      let names:string[]=[];
      try {
        if (external?.intake && Array.isArray(args) && args.every(item=>typeof item==="string")) names=external.intake.filterTools(args);
      } catch { names=[]; }
      if (!signal.aborted) try { child.send({id,names}); } catch { return; }
      return;
    }
    if (review===true || review==="observe") {
      let allowed=false;
      let denial:string|undefined;
      try {
        if (review===true) {
          beforeSend?.();
          allowed=await external?.review(name,args,reason=>{denial=reason;})===true;
          beforeSend?.();
        }
        else if (external?.intake) {
          external.intake.observe(name,args as ReadObservation);
          allowed=true;
        }
      } catch { allowed=false; }
      if (!signal.aborted) try { child.send({id,allowed:allowed===true,...(!allowed && denial && {denial})}); } catch { return; }
      return;
    }
    let text:string;
    try { text=await tools?.execute(name,args) ?? "Tool unavailable."; }
    catch { text="Tool unavailable. Check the arguments, scope or result size."; }
    if (signal.aborted) return;
    try { child.send({id,text}); } catch { return; }
  };
}

export class ManagedPi implements IntakeProvider, ProviderRuntime {
  readonly volumes=new PiVolumes((input,signal,options)=>this.invoke(input,signal,options),()=>this.accountGuard(),()=>this.installed());
  readonly version = managedPiVersion;
  private revision = 0;
  private revisions={Pi:0,Codex:0,Claude:0};
  get harnessRevisions() { return this.revisions; }
  private bump(harness:Harness="Pi") {
    this.revisions={...this.revisions,[harness]:++this.revision};
  }
  get connectionId() { return this.login || this.savingCredential ? undefined : this.connection?.id; }
  get accountRevision() { return this.revision; }
  private runtime: string;
  private activeManaged=0;
  private removing=false;
  private profile: string;
  private installation?: Promise<void>;
  private catalog?: Promise<PiCatalog>;
  private login?: AbortController;
  private savingCredential=false;

  constructor(private bun:string, private resources:string, private root:string, private slots:GenerationScheduler, private launch:Launch, private keys:ModelKeys,
    private accountChanged:()=>void=()=>{},private connection?:{readonly id:string|undefined;rotate():void},private harnesses?:Harnesses) {
    this.runtime = join(root,"runtime","pi",this.version);
    this.profile = join(root,"providers","pi");
  }

  async managedInstalled() {
    try {
      const manifest=await Bun.file(join(this.runtime,"node_modules/@earendil-works/pi-coding-agent/package.json")).json();
      return manifest.version===this.version && await Bun.file(join(this.runtime,"worker.mjs")).exists();
    } catch { return false; }
  }

  get managed() {
    try { return this.launch.read?.().managed ?? false; }
    catch { return true; }
  }

  async activeVersion() {
    try { return this.managed ? this.version : (await externalPi(this.launch.read?.().binary)).version; }
    catch { return ""; }
  }

  async installed() {
    return this.managed ? this.managedInstalled() : !!(await this.activeVersion());
  }

  async uninstall(revision:string) {
    const current=this.launch.read?.();
    if (current?.revision!==revision || current?.managed!==false || this.activeManaged || this.installation || this.removing)
      throw new Error("管理版の Pi をオフにし、実行中の処理が終わってから再試行してください。");
    const expected=join(await realpath(this.root),"runtime","pi",this.version);
    if (!await this.managedInstalled() || await realpath(this.runtime)!==expected ||
        (await Bun.file(join(this.runtime,"package.json")).json()).name!=="dahlia-managed-pi")
      throw new Error("管理版の Pi を確認できません。");
    if (this.removing || this.installation || this.activeManaged || this.launch.read?.().revision!==revision) throw new Error("実行設定が変更されました。");
    const retired=this.runtime+"-remove-"+crypto.randomUUID();
    this.removing=true;
    try {
      await rename(this.runtime,retired);
      await rm(retired,{recursive:true});
    } finally { this.removing=false; }
  }

  private async workerDirectory() {
    if (this.managed) {
      if (!await this.managedInstalled()) throw new RuntimeUnavailable("設定で Pi をインストールしてください。");
      await this.syncWorker(this.runtime);
      return this.runtime;
    }
    const {packages}=await externalPi(this.launch.read?.().binary);
    // Keep Dahlia's worker separate from both the user's package and the removable managed install.
    const directory=join(this.root,"runtime","pi-external",Bun.hash(JSON.stringify(packages)).toString(16));
    const scope=join(directory,"node_modules/@earendil-works");
    await mkdir(scope,{recursive:true,mode:0o700});
    for (const [name,target] of Object.entries(packages)) {
      const link=join(scope,name);
      try { await symlink(target,link); }
      catch (error) {
        if ((error as NodeJS.ErrnoException).code!=="EEXIST" || await realpath(link)!==target) throw error;
      }
    }
    await this.syncWorker(directory);
    return directory;
  }

  async webClient() { return join(await this.workerDirectory(),"web-client.mjs"); }

  install() {
    if (this.removing) throw new Error("アンインストール中…");
    return this.installation ??= this.prepare().finally(() => { this.installation = undefined; });
  }

  private async prepare() {
    await mkdir(this.runtime,{recursive:true,mode:0o700});
    for (const name of ["package.json","bun.lock"]) await copyFile(join(this.resources,name),join(this.runtime,name));
    const registry = this.launch.registry();
    const child = Bun.spawn([this.bun,"install","--ignore-scripts","--frozen-lockfile",...(registry ? [`--registry=${registry}`] : [])],{
      cwd:this.runtime, stdin:"ignore", stdout:"ignore", stderr:"ignore", signal:AbortSignal.timeout(180_000),
      env:{HOME:registry ? this.runtime : process.env.HOME,PATH:"/usr/bin:/bin"},
    });
    if (await child.exited !== 0) throw new Error("Pi のインストールに失敗しました。ネットワークを確認して再試行してください。");
    await this.syncWorker(this.runtime);
    this.catalog = undefined;
  }

  private async syncWorker(directory:string) {
    for (const name of workerFiles) {
      const path = join(directory,name), source=join(this.resources,name);
      if (await Bun.file(path).exists() && await Bun.file(path).text() === await Bun.file(source).text()) continue;
      const temporary=`${path}.${crypto.randomUUID()}`;
      await copyFile(source,temporary);
      await rename(temporary,path);
    }
  }

  private async invoke(input:object, signal:AbortSignal, {delta,tools,external,register,beforeSend,onDispatch,registerReviewer}:Invocation={}): Promise<unknown> {
    const revision=this.revisions.Pi;
    let environment,directory;
    try {
      await mkdir(this.profile,{recursive:true,mode:0o700});
      directory=await this.workerDirectory();
      environment=await this.launch.environment();
    } catch (error) {
      signal.throwIfAborted();
      if (error instanceof RuntimeUnavailable) throw error;
      throw new RuntimeUnavailable("Pi の実行設定を確認してください。");
    }
    signal.throwIfAborted();
    if (revision!==this.revisions.Pi) throw new RuntimeUnavailable("実行設定が変更されました。");
    beforeSend?.();
    const reviews:PiReviews|undefined=registerReviewer && new PiReviews(registerReviewer,message=>child.send(message),
      provider=>this.key(provider),()=>{ signal.throwIfAborted(); beforeSend?.(); });
    let child:Bun.Subprocess<Blob,"pipe","ignore">;
    try {
      child = Bun.spawn([this.bun,"--no-install",join(directory,"worker.mjs")],{
        cwd:this.profile, env:{...environment,HOME:this.profile,PI_CODING_AGENT_DIR:this.profile,PATH:"/usr/bin:/bin",
          PI_OFFLINE:"1",PI_SKIP_VERSION_CHECK:"1",PI_TELEMETRY:"0",
          DAHLIA_PI_AUTO_REVIEW:reviews && join(this.resources,"pi-auto-review","index.ts")},
        stdin:new Blob([JSON.stringify({...input,stream:!!delta || !!register,steering:!!register,tools:tools?.definitions,
          thinkingLimit:delta?.thinking && thinkingPreviewLimit+1,
          external:external && {host:external.host,service:external.service,registration:external.intake?.registration,server:external.intake?.server,
            interactiveMcp:!external.intake && external.interactiveMcp===true, pages:!!external.page && !external.intake}})]), stdout:"pipe", stderr:"ignore", signal,
        ipc:tools || external || register || reviews ? toolBridge(tools,signal,external,reviews,beforeSend) : undefined, serialization:"json",
      });
    } catch {
      reviews?.end();
      signal.throwIfAborted();
      throw new RuntimeUnavailable("実行ファイルを確認してください。");
    }
    if (directory===this.runtime) {
      this.activeManaged++;
      void child.exited.then(()=>{this.activeManaged--;});
    }
    const steering=register && new PiSteering(register,message=>child.send(message));
    let completed=false;
    try {
      try { onDispatch?.(); } catch (error) { child.kill(); throw error; }
      const [code, response] = await Promise.all([child.exited,readReply(child.stdout,delta,steering).catch(()=>{child.kill();})]);
      signal.throwIfAborted();
      if (code !== 0 || response===undefined) throw new Error("Pi の処理に失敗しました。モデル・認証・接続を確認してください。");
      completed=!isModelFailure(response);
      return response;
    } finally { reviews?.end(); steering?.end(completed); }
  }

  private listModels(refresh=false):Promise<PiCatalog> {
    if (refresh || !this.catalog) {
      const pending:Promise<PiCatalog> = Promise.all([this.invoke({},AbortSignal.timeout(30_000)),this.keys.accounts().catch(()=>undefined)])
        .then(([items,saved])=>this.catalog===pending ? connectedCatalog(items,saved) : this.listModels());
      this.catalog=pending;
      const invalidate=()=>{ if (this.catalog===pending) this.catalog=undefined; };
      void pending.then(result=>{ if (!result.keyProviders) invalidate(); },invalidate);
    }
    return this.catalog;
  }

  launchChanged(harness:Harness) {
    this.bump(harness);
    if (harness!=="Pi") { this.harnesses?.invalidate(harness); return; }
    this.catalog=undefined;
    this.volumes.invalidate();
    this.connection?.rotate();
    this.accountChanged();
  }

  private requirePi() {
    if (this.harnesses?.piEnabled===false) throw new RuntimeUnavailable("設定の「プロバイダー」で Pi を有効にしてください。");
  }

  async models(refresh=false,requiredProvider?:string,piOnly=false) {
    // A partial catalog is suitable for browsing only.
    if (requiredProvider) {
      const required=harnessName({provider:requiredProvider});
      if (required!=="Pi") {
        if (!this.harnesses) throw new RuntimeUnavailable("プロバイダーの設定を確認してください。");
        return this.harnesses.catalog(required,refresh);
      }
      this.requirePi();
      if (!await this.installed()) throw new RuntimeUnavailable(this.managed ? "設定で Pi をインストールしてください。" : "Pi の実行ファイルが見つかりません。");
      const catalog=await this.listModels(refresh);
      this.requirePi();
      if (!catalog.keyProviders && usesKeychain(requiredProvider)) throw new RuntimeUnavailable("キーチェーンを確認できません。");
      return catalog.models;
    }
    const [other,pi]=await Promise.all([piOnly ? [] : this.harnesses?.models(refresh) ?? [],
      this.harnesses?.piEnabled===false ? {models:[]} : this.installed().then(installed=>installed ? this.listModels(refresh) : {models:[]}).catch(error=>({error,models:[]}))]);
    if (this.harnesses?.piEnabled===false) return other;
    if (!other.length && "error" in pi) throw pi.error;
    return [...other,...pi.models];
  }

  async modelKeyProviders() {
    const {keyProviders}=await this.listModels();
    if (!keyProviders) throw new Error("キーチェーンを確認できません。");
    return keyProviders;
  }

  async signedIn() {
    const accounts=await this.invoke({account:"list"},AbortSignal.timeout(30_000));
    if (!Array.isArray(accounts)) throw new Error("接続を確認できません。");
    return accounts.filter((id):id is Subscription=>typeof id==="string" && Object.hasOwn(subscriptions,id));
  }

  private async accountOperation(request:object,delta?:Delta) {
    if (this.login || this.savingCredential) throw new Error("別の接続操作が進行中です。");
    this.volumes.invalidate();
    this.connection?.rotate();
    this.bump();
    const controller=this.login=new AbortController();
    try {
      return await this.invoke(request,AbortSignal.any([controller.signal,AbortSignal.timeout(190_000)]),{delta});
    } finally { this.login=undefined; this.catalog=undefined; this.bump(); this.accountChanged(); }
  }

  async signIn(provider:Subscription,open:(url:string)=>void) {
    if (!Object.hasOwn(subscriptions,provider)) throw new Error("ログインを開始できません。");
    await this.accountOperation({account:"login",provider},url=>open(browserLogin(provider,url)));
  }

  cancelSignIn() { this.login?.abort(); }

  async signOut(provider:Subscription) {
    if (!Object.hasOwn(subscriptions,provider)) throw new Error("接続を確認してください。");
    await this.accountOperation({account:"logout",provider});
  }

  async gateways() {
    if (!await this.installed()) return [];
    return await this.invoke({listGateways:true},AbortSignal.timeout(30_000)) as Gateway[];
  }

  async intakeConnections() {
    if (!await this.installed()) return [];
    return await this.invoke({listIntakeConnections:true},AbortSignal.timeout(30_000)) as IntakeConnection[];
  }

  async gatewayLogin(address:string,service:string|undefined,open:Delta,adding=false) {
    const host=gatewayHost(address);
    await this.accountOperation({gateway:"login",host,adding,service:service===undefined ? undefined : serviceName(service)},url=>open(browserLogin(host,url)));
  }

  async gatewayLogout(address:string) {
    await this.accountOperation({gateway:"logout",host:gatewayHost(address)});
  }

  async supportsTriage(address:string) {
    const check=this.accountGuard();
    const available=await this.invoke({gateway:"triage",host:gatewayHost(address)},AbortSignal.timeout(30_000),{beforeSend:check});
    check();
    return available===true;
  }

  async gatewayRefresh(address:string) {
    return await this.accountOperation({gateway:"refresh",host:gatewayHost(address)}) as GatewayService[];
  }

  async gatewayServices({host,services}:Gateway) {
    await this.accountOperation({gateway:"services",host:gatewayHost(host),services:services.map(serviceName)});
  }

  async credential(provider:string,key:string|null) {
    const checkAccount=this.accountGuard();
    if (key!==null && (typeof key!=="string" || !key.trim() || key.trim().startsWith("!") || /[\p{Cc}]/u.test(key) || key.length>8192)) {
      throw new Error("API キーを確認してください。");
    }
    if (!(await this.modelKeyProviders()).some(item=>item.provider===provider)) throw new Error("API キーの接続先を選択してください。");
    checkAccount();
    this.volumes.invalidate();
    this.connection?.rotate();
    this.savingCredential=true;
    this.bump();
    try {
      if (key===null) await this.keys.remove(provider);
      else await this.keys.set(provider,key.trim());
    } catch { throw new Error("キーチェーンを更新できませんでした。"); }
    finally { this.savingCredential=false; this.catalog=undefined; this.bump(); this.accountChanged(); }
  }

  private async key(provider:string) {
    if (!usesKeychain(provider)) return undefined;
    const key = await this.keys.get(provider);
    if (!key && !Object.hasOwn(subscriptions,provider)) throw new ModelUnavailable(`${provider}: 設定でモデルの API キーを登録してください。`);
    return key;
  }

  private accountGuard(harness:Harness="Pi") {
    const revision=this.revisions[harness];
    const checkAccount=()=>{
      if (harness==="Pi" && (this.login || this.savingCredential) || revision!==this.revisions[harness]) throw new Error("接続が変更されました。もう一度実行してください。");
    };
    checkAccount();
    return checkAccount;
  }

  async complete({tools,external,beforeSend,onDispatch,background,onWaiting,registerReviewer,...input}:Completion,signal:AbortSignal,delta?:Delta,register?:RegisterSteering) {
    if (external?.intake && !external.intake.registration) throw new Error("接続が変更されました。もう一度実行してください。");
    const harness=harnessName(input);
    const guard=this.accountGuard(harness);
    const checkAccount=()=>{
      if (harness==="Pi") this.requirePi();
      guard();
    };
    checkAccount();
    const active=AbortSignal.any([signal,AbortSignal.timeout(240_000)]);
    const result=await this.slots.run(active,{background,onWaiting},async()=>{
      checkAccount();
      const validate=()=>{ checkAccount(); beforeSend?.(); };
      const reply=this.harnesses?.complete({...input,background,tools,external,onDispatch,beforeSend:validate},active,delta);
      if (reply) return reply;
      const key=await this.key(input.provider);
      return this.invoke({...input,key},active,{delta,tools,external,register,registerReviewer,onDispatch,beforeSend:validate});
    });
    if (isModelFailure(result)) throw modelError(result);
    if (typeof result!=="string") throw new Error("応答を読み取れません。");
    if (!result.trim()) throw new ModelFailure("応答が空です。");
    return result;
  }
}
