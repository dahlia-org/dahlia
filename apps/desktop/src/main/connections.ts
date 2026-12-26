import { dirname, join } from "node:path";
import { connectionStore, withTokenLock } from "../storage/connections";
import { homedir } from "node:os";
import { destinations, type Connection, type ConnectionAction, type Connections, type ConnectionRequests } from "../contract/connections";
import type { Harness } from "../contract/pi-launch";
import { checkedWorkspaceName, gatewayHost, serviceName } from "../contract/gateway";
import type { Handlers } from "../contract/request";
import { Databricks, toolCredentials } from "../platform/databricks";
import { piSecrets } from "../platform/pi-secrets";
import { supportsPiModel } from "../platform/pi-resources";
import { importable, type Imported } from "../platform/mcp-import";

export function changesModelCredential(input:ConnectionAction) {
  return input.action==="login" ? !input.tools && !input.service : input.action==="logout" && !input.tools;
}

export function connections(root:string,cli:string,open:(url:string)=>boolean,home=homedir(),
  auth=new Databricks(root,withTokenLock,undefined,undefined,join(dirname(cli),"databricks-client.json")),keys=piSecrets(join(root,"mcp")),
  toolAuth=new Databricks(root,withTokenLock,toolCredentials(root),undefined,join(dirname(cli),"databricks-client.json"))) {
  const store=connectionStore(root,home,cli);
  const failures=new WeakMap<Connection,Set<Harness>>();
  let state:Connections={accounts:[],toolAccounts:[],servers:[],models:[]};
  let unreadable=false;
  try {
    const saved=store.read();
    if (!Object.hasOwn(saved,"toolAccounts")) {
      saved.toolAccounts=[...new Set(saved.servers.flatMap(row=>row.source==="Unity" ? [row.host] : []))];
      for (const row of saved.servers) if (row.source==="Unity") row.enabled=[];
    }
    if (![saved.accounts,saved.toolAccounts,saved.servers,saved.models].every(Array.isArray) ||
        [...saved.accounts,...saved.toolAccounts].some(host=>gatewayHost(host)!==host) ||
        saved.models.some(row=>!saved.accounts.includes(row.host) || !["Pi","Claude","Codex"].includes(row.harness) || !serviceName(row.service)) ||
        saved.servers.some(row=>!Array.isArray(row.enabled) || (row.source==="Unity" && !saved.toolAccounts.includes(row.host)))) {
      throw new Error("Invalid connections");
    }
    if (saved.workspaceNames!==undefined) {
      if (!saved.workspaceNames || typeof saved.workspaceNames!=="object" || Array.isArray(saved.workspaceNames)) throw new Error("Invalid workspace names");
      for (const [host,name] of Object.entries(saved.workspaceNames))
        if (!saved.accounts.includes(host) || !name || checkedWorkspaceName(name)!==name) throw new Error("Invalid workspace name");
    }
    state=saved;
  } catch { unreadable=true; }
  let busy=false,login:AbortController|undefined;
  const suspended=new Set<Connection>();
  function suspendTools(host:string,service?:string) {
    // Replacing the registration invalidates pending approvals even after cancellation.
    state={...state,servers:state.servers.map(row=>{
      if (row.source!=="Unity" || row.host!==host || service && row.name!==service) return row;
      const next={...row};
      const failed=failures.get(row);
      if (failed) failures.set(next,new Set(failed));
      suspended.add(next);
      return next;
    })};
  }
  function save(next:Connections) {
    store.save(next);
    state=next;
  }
  function account(address:string,accounts=state.accounts) {
    const host=gatewayHost(address);
    if (!accounts.includes(host)) throw new Error("Unknown Databricks workspace");
    return host;
  }
  function named(host:string,name:string) {
    const workspaceNames={...state.workspaceNames};
    if (name) workspaceNames[host]=name;
    else delete workspaceNames[host];
    return {...state,workspaceNames};
  }
  async function change(input:ConnectionAction) {
    const {accounts,toolAccounts,servers,models}=state;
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
        const tools=!changesModelCredential(input);
        const host=input.service ? account(input.host,toolAccounts) : gatewayHost(input.host);
        if (tools) suspendTools(host,input.service);
        login=new AbortController();
        await (tools ? toolAuth : auth).login(host,open,AbortSignal.any([login.signal,AbortSignal.timeout(240000)]),input.service);
        if (tools && !input.service) save({...state,toolAccounts:[...new Set([...toolAccounts,host])],
          servers:servers.map(row=>row.source==="Unity" && row.host===host ? {...row,enabled:[]} : row)});
        else if (!tools && !accounts.includes(host)) save({...named(host,name),accounts:[...accounts,host]});
        return;
      }
      case "logout": {
        const host=account(input.host,input.tools ? toolAccounts : accounts);
        if (input.tools) suspendTools(host);
        await (input.tools ? toolAuth : auth).logout(host);
        if (input.tools) save({...state,toolAccounts:toolAccounts.filter(item=>item!==host),
          servers:servers.filter(row=>row.source!=="Unity" || row.host!==host)});
        else save({...named(host,""),accounts:accounts.filter(item=>item!==host),models:models.filter(row=>row.host!==host)});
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
        const host=account(input.host,toolAccounts),name=serviceName(input.service);
        if (!servers.some(row=>row.source==="Unity" && row.host===host && row.name===name))
          save({...state,servers:[...servers,{source:"Unity",host,name,id,enabled:[]}]});
        return;
      }
      case "import": {
        const selected=(await importable(input.source,home)).find(item=>item.candidate.digest===input.digest);
        if (!selected) throw new Error("Reload MCP settings before importing.");
        const {name,source,endpoint}=selected.candidate;
        if (servers.some(row=>row.source===source && row.name===name)) throw new Error("MCP already imported.");
        await keys.set(id,JSON.stringify(selected.config));
        try { save({...state,servers:[...servers,{id,name,source,endpoint,enabled:[]}]}); }
        catch (error) { await keys.remove(id); throw error; }
        return;
      }
      case "remove": {
        const server=servers.find(row=>row.id===input.id);
        if (!server) return;
        if (server.source!=="Unity") await keys.remove(server.id);
        save({...state,servers:servers.filter(row=>row!==server)});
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
  const handlers:Handlers<ConnectionRequests>={
    discoverMcp:async({host})=>[...(await toolAuth.services(account(host,state.toolAccounts))).keys()].sort(),
    importCandidates:async({source})=>(await importable(source,home)).map(item=>item.candidate),
    async connections(input) {
      if (unreadable) throw new Error("Cannot read connections.json. Existing settings were preserved.");
      if (input.action==="cancel") login?.abort();
      else if (input.action!=="read") {
        if (busy) throw new Error("Connection settings are busy.");
        busy=true;
        try { await change(input); }
        finally { suspended.clear(); busy=false; login=undefined; }
      }
      const unavailable=Object.fromEntries(state.servers.map(row=>[row.id,[...failures.get(row) ?? []]]));
      return {...state,linked:store.linked(),link:store.link,unavailable};
    },
  };
  return {handlers,auth,toolAuth,workspaceNames:()=>state.workspaceNames,models:()=>state.models,servers:()=>suspended.size ? state.servers.filter(row=>!suspended.has(row)) : state.servers,
    report(row:Connection,harness:Harness,success:boolean) {
      const failed=failures.get(row) ?? new Set<Harness>();
      if (success) failed.delete(harness);
      else failed.add(harness);
      failures.set(row,failed);
    },
    async config(id:string):Promise<Imported> {
      const value=await keys.get(id);
      if (!value) throw new Error("Reimport the MCP server.");
      return JSON.parse(value);
    },
  };
}
