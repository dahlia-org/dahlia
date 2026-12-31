import { dirname, join } from "node:path";
import { connectionStore, withTokenLock } from "../storage/connections";
import { homedir } from "node:os";
import { destinations, type Connection, type ConnectionAction, type Connections, type ConnectionRequests, type Source } from "../contract/connections";
import type { Harness } from "../contract/pi-launch";
import { checkedWorkspaceName, gatewayHost, intakeKind, restrictDiscovery, serviceName } from "../contract/gateway";
import type { Handlers } from "../contract/request";
import { Databricks } from "../platform/databricks";
import { piSecrets } from "../platform/pi-secrets";
import { supportsPiModel } from "../platform/pi-resources";
import { editImport, endpoint, importable, importDraft, type Imported } from "../platform/mcp-import";

export function changesModelCredential(input:ConnectionAction) {
  return input.action==="logout" || input.action==="login" && !input.service;
}

export function connections(root:string,cli:string,open:(url:string)=>boolean,home=homedir(),
  auth=new Databricks(root,withTokenLock,undefined,undefined,join(dirname(cli),"databricks-client.json")),keys=piSecrets(join(root,"mcp"))) {
  const store=connectionStore(root,home,cli);
  const failures=new WeakMap<Connection,Set<Harness>>();
  let state:Connections={accounts:[],servers:[],models:[]};
  let unreadable=false;
  try {
    const saved=store.read();
    if ("toolAccounts" in saved) {
      if (!Array.isArray(saved.toolAccounts) || !Array.isArray(saved.servers)) throw new Error("Invalid connections");
      // Keep model identities, but never reuse MCP grants from a separate sign-in.
      delete saved.toolAccounts;
      saved.servers=[];
    }
    if (![saved.accounts,saved.servers,saved.models].every(Array.isArray) ||
        saved.accounts.some(host=>gatewayHost(host)!==host) ||
        saved.models.some(row=>!saved.accounts.includes(row.host) || !["Pi","Claude","Codex"].includes(row.harness) || !serviceName(row.service)) ||
        saved.servers.some(row=>!Array.isArray(row.enabled) || (row.source==="Unity" ? !saved.accounts.includes(row.host) :
          row.source!=="Dahlia" || typeof row.intakeService!=="string" || typeof row.restrictDiscovery!=="boolean"))) {
      throw new Error("Invalid connections");
    }
    if (saved.serviceRevisions!==undefined && (!saved.serviceRevisions || typeof saved.serviceRevisions!=="object" ||
        Array.isArray(saved.serviceRevisions) || Object.values(saved.serviceRevisions).some(value=>typeof value!=="string" || !value))) {
      throw new Error("Invalid service registrations");
    }
    if (saved.workspaceNames!==undefined) {
      if (!saved.workspaceNames || typeof saved.workspaceNames!=="object" || Array.isArray(saved.workspaceNames)) throw new Error("Invalid workspace names");
      for (const [host,name] of Object.entries(saved.workspaceNames))
        if (!saved.accounts.includes(host) || !name || checkedWorkspaceName(name)!==name) throw new Error("Invalid workspace name");
    }
    // The legacy Pi switch covered manual chat only.
    if (saved.automationScope!==true) for (const row of saved.servers) row.enabled=row.enabled.filter(name=>name!=="Pi");
    state=saved;
  } catch { unreadable=true; }
  let busy=false,login:AbortController|undefined;
  const suspended=new Set<Connection>();
  let pendingService:string|undefined;
  const activeServices=new Map<string,AbortController>();
  function suspendTools(host:string,service?:string) {
    // Replacing the registration invalidates pending approvals even after cancellation.
    state={...state,servers:state.servers.map(row=>{
      if (row.source!=="Unity" || row.host!==host || service && row.name.toLowerCase()!==service.toLowerCase()) return row;
      const next={...row};
      const failed=failures.get(row);
      if (failed) failures.set(next,new Set(failed));
      suspended.add(next);
      return next;
    })};
  }
  function save(next:Connections) {
    next.automationScope=true;
    store.save(next);
    state=next;
  }
  // Both login surfaces can change the same per-user service consent.
  function revokeTools(host:string,service:string|undefined,serviceChanged?: (host:string,name:string)=>void) {
    const serviceRevisions=service ? {...state.serviceRevisions,[host+"/"+service.toLowerCase()]:crypto.randomUUID()} : state.serviceRevisions;
    save({...state,serviceRevisions,servers:state.servers.map(row=>row.source==="Unity" && row.host===host &&
      (!service || row.name.toLowerCase()===service.toLowerCase()) ? {...row,id:crypto.randomUUID(),enabled:[]} : row)});
    suspendTools(host,service);
    if (service) {
      const key=host+"/"+service.toLowerCase();
      pendingService=key;
      for (const [registration,controller] of activeServices) {
        if (registration.toLowerCase()!==key) continue;
        activeServices.delete(registration);
        controller.abort();
      }
      serviceChanged?.(host,service);
    }
  }
  let signingKey:Promise<string>|undefined;
  async function loadKey() {
    const name="intake-environment-key";
    const current=await keys.get(name);
    if (current) return current;
    const key=crypto.randomUUID()+crypto.randomUUID();
    await keys.set(name,key);
    return key;
  }
  async function intakeRegistration(id:string,values:string[]) {
    if (!values.length) return id;
    signingKey??=loadKey().catch(error=>{ signingKey=undefined; throw error; });
    return id+":"+new Bun.CryptoHasher("sha256",await signingKey).update(JSON.stringify([id,...values])).digest("hex");
  }
  function account(address:string) {
    const host=gatewayHost(address);
    if (!state.accounts.includes(host)) throw new Error("Unknown Databricks workspace");
    return host;
  }
  function named(host:string,name:string) {
    const workspaceNames={...state.workspaceNames};
    if (name) workspaceNames[host]=name;
    else delete workspaceNames[host];
    return {...state,workspaceNames};
  }
  async function saveServers(servers:Connection[],removed?:Connection) {
    const next={...state,servers,automationScope:true as const};
    if (!removed || removed.source==="Unity") return save(next);
    // Persist before deleting the key, but keep the registration suspended until commit.
    store.save(next);
    suspended.add(removed);
    try { await keys.remove(removed.id); }
    catch (error) {
      try { store.save(state); }
      catch (rollbackError) { state=next; throw rollbackError; }
      throw error;
    }
    state=next;
  }
  async function selectedImport({source,digest}:{source:Source;digest:string}) {
    const selected=(await importable(source,home)).find(item=>item.candidate.digest===digest);
    if (!selected) throw new Error("コピー元が変わりました。一覧を更新してください。");
    return selected;
  }
  async function config(id:string):Promise<Imported> {
    const value=await keys.get(id);
    if (!value) throw new Error("Reimport the MCP server.");
    return JSON.parse(value);
  }
  async function savedImport(id:string) {
    const candidate=state.servers.find(row=>row.id===id);
    if (!candidate || candidate.source==="Unity") throw new Error("この MCP サーバーは変更または削除されました。");
    return {candidate,config:await config(id)};
  }
  async function change(input:ConnectionAction,resetGateway?:(host:string)=>Promise<void>,serviceChanged?:(host:string,name:string)=>void) {
    const {accounts,servers,models}=state;
    const id=crypto.randomUUID();
    switch (input.action) {
      case "link":
        store.setLink(input.enabled);
        return;
      case "rename":
        save(named(account(input.host),checkedWorkspaceName(input.workspaceName)));
        return;
      case "login": {
        const name=input.workspaceName===undefined ? "" : checkedWorkspaceName(input.workspaceName);
        const host=input.service ? account(input.host) : gatewayHost(input.host);
        suspendTools(host,input.service);
        login=new AbortController();
        await auth.login(host,open,AbortSignal.any([login.signal,AbortSignal.timeout(240000)]),input.service,async()=>{
          if (!accounts.includes(host)) return;
          if (!input.service) await resetGateway?.(host);
          revokeTools(host,input.service,serviceChanged);
        });
        if (!accounts.includes(host)) save({...named(host,name),accounts:[...accounts,host]});
        return;
      }
      case "logout": {
        const host=account(input.host);
        suspendTools(host);
        await resetGateway?.(host);
        await auth.logout(host);
        save({...named(host,""),accounts:accounts.filter(item=>item!==host),models:models.filter(row=>row.host!==host),
          servers:servers.filter(row=>row.source!=="Unity" || row.host!==host)});
        return;
      }
      case "removeModel":
        save({...state,models:models.filter(row=>row.id!==input.id)});
        return;
      case "syncModels": {
        const host=account(input.host);
        login=new AbortController();
        const listing=await auth.services(host,"model",login.signal);
        login.signal.throwIfAborted();
        if (!listing.size) throw new Error("利用できるモデルがありません。ワークスペースの権限を確認してください。");
        const refreshed=models.map(row=>{
          if (row.host!==host || row.harness!=="Pi" || !listing.has(row.service)) return row;
          const vision=listing.get(row.service) ?? row.vision;
          listing.delete(row.service);
          return vision===row.vision ? row : {...row,vision};
        });
        const added=[...listing.keys()].sort().map(service=>({
          id:`unity-${crypto.randomUUID()}`,host,service,harness:"Pi" as const,vision:listing.get(service),
        }));
        if (added.length || refreshed.some((row,i)=>row!==models[i])) save({...state,models:[...refreshed,...added]});
        return;
      }
      case "model": {
        const host=account(input.host),service=serviceName(input.service),harness=input.harness;
        if (!destinations.includes(harness)) throw new Error("Invalid harness");
        if (!supportsPiModel(service)) throw new Error("このモデルに対応する Pi のテンプレートがありません。");
        if (!models.some(row=>row.host===host && row.service===service && row.harness===harness))
          save({...state,models:[...models,{host,service,harness,id:`unity-${id}`}]});
        return;
      }
      case "add": {
        const host=account(input.host),name=serviceName(input.service);
        if (!servers.some(row=>row.source==="Unity" && row.host===host && row.name===name))
          save({...state,servers:[...servers,{source:"Unity",host,name,id,enabled:[]}]});
        return;
      }
      case "create":
      case "edit":
      case "import": {
        const saved=input.action==="edit" ? await savedImport(input.id) : undefined;
        const copy=input.action==="import" ? await selectedImport(input) : undefined;
        const prior=saved?.candidate;
        const draft=input.action==="import" ? input.draft ?? importDraft(copy!) : input.draft;
        const edited=editImport(saved?.config ?? copy?.config,draft);
        const name=draft.name;
        const copiedFrom=prior?.copiedFrom ?? copy?.candidate.source;
        const sourceName=prior?.sourceName ?? prior?.name ?? copy?.candidate.name ?? name;
        if (servers.some(row=>row!==prior && row.source==="Dahlia" &&
            (row.name===name || copiedFrom && row.copiedFrom===copiedFrom && (row.sourceName ?? row.name)===sourceName)))
          throw new Error("この MCP サーバーは登録済みです。");
        if (saved && JSON.stringify(importDraft(saved))===JSON.stringify(draft)) return;
        // A different definition must not inherit pending approvals or a Bot's intake registration.
        // Even a server excluded from intake can acquire stricter automation limits.
        const previous=prior?.intakeService ?? sourceName;
        const row:Connection={id,name,source:"Dahlia",
          intakeService:intakeKind(previous)==="other" ? name : previous,
          restrictDiscovery:prior?.restrictDiscovery || restrictDiscovery(sourceName) || restrictDiscovery(name),
          copiedFrom,sourceName:name===sourceName ? undefined : sourceName,
          type:edited.type,endpoint:endpoint(edited),enabled:prior?.enabled ?? []};
        await keys.set(id,JSON.stringify(edited));
        try { await saveServers(prior ? servers.map(item=>item===prior ? row : item) : [...servers,row],prior); }
        catch (error) {
          if (!state.servers.includes(row)) await keys.remove(id);
          throw error;
        }
        return;
      }
      case "remove": {
        const server=servers.find(row=>row.id===input.id);
        if (!server) return;
        await saveServers(servers.filter(row=>row!==server),server);
        return;
      }
      case "enable": {
        const {harness,enabled}=input;
        if (!destinations.includes(harness) || typeof enabled!=="boolean") throw new Error("Invalid MCP destination");
        save({...state,servers:servers.map(row=>{
          if (row.id!==input.id) return row;
          const next:Harness[]=row.enabled.filter(name=>name!==harness);
          if (enabled) next.push(harness);
          return {...row,enabled:next};
        })});
        return;
      }
      default: throw new Error("Invalid connection operation");
    }
  }
  const handlers={
    discoverMcp:async({host})=>[...(await auth.services(account(host))).keys()].sort(),
    importDraft:async input=>importDraft("id" in input ? await savedImport(input.id) : await selectedImport(input)),
    importCandidates:async({source})=>(await importable(source,home)).map(item=>item.candidate),
    async connections(input,resetGateway?:(host:string)=>Promise<void>,serviceChanged?:(host:string,name:string)=>void) {
      if (unreadable) throw new Error("Cannot read connections.json. Existing settings were preserved.");
      if (input.action==="cancel") login?.abort();
      else if (input.action!=="read") {
        if (busy) throw new Error("Connection settings are busy.");
        busy=true;
        try { await change(input,resetGateway,serviceChanged); }
        finally { suspended.clear(); pendingService=undefined; busy=false; login=undefined; }
      }
      const unavailable=Object.fromEntries(state.servers.map(row=>[row.id,[...failures.get(row) ?? []]]));
      return {...state,linked:store.linked(),link:store.link,unavailable};
    },
  } satisfies Handlers<ConnectionRequests>;
  return {handlers,auth,accounts:()=>state.accounts,workspaceNames:()=>state.workspaceNames,models:()=>state.models,
    suspending:()=>suspended.size>0,
    servicesSaved(address:string,services:string[]) {
      const prefix=gatewayHost(address)+"/";
      const enabled=new Set(services.map(name=>prefix+serviceName(name)));
      for (const [key,controller] of activeServices) {
        if (!key.startsWith(prefix) || enabled.has(key)) continue;
        activeServices.delete(key);
        controller.abort();
      }
    },
    serviceSignal(host:string,service:string) {
      // Gateway registrations are case-sensitive, service consent is shared across spellings.
      const key=host+"/"+service;
      if (pendingService===key.toLowerCase()) return AbortSignal.abort();
      let controller=activeServices.get(key);
      if (!controller) activeServices.set(key,controller=new AbortController());
      return controller.signal;
    },
    servers(selected?:string) {
      if (selected && unreadable) throw new Error("Cannot verify MCP registrations");
      if (!suspended.size) return state.servers;
      // A poll during a registration change must retry, not permanently disable the source.
      if (selected && state.servers.some(row=>row.id===selected && suspended.has(row))) throw new Error("Connection settings unavailable");
      return state.servers.filter(row=>!suspended.has(row));
    },
    intakeRegistration,
    serviceRevisions:()=>{
      if (unreadable) throw new Error("Cannot verify MCP registrations");
      return state.serviceRevisions;
    },
    async serviceLogin(address:string,name:string,authorize:()=>Promise<void>,serviceChanged:(host:string,name:string)=>void) {
      if (busy || unreadable) throw new Error("Connection settings unavailable");
      busy=true;
      try {
        revokeTools(gatewayHost(address),serviceName(name),serviceChanged);
        await authorize();
      } finally { suspended.clear(); pendingService=undefined; busy=false; }
    },
    report(row:Connection,harness:Harness,success:boolean) {
      const failed=failures.get(row) ?? new Set<Harness>();
      if (success) failed.delete(harness);
      else failed.add(harness);
      failures.set(row,failed);
    },
    config,
  };
}
