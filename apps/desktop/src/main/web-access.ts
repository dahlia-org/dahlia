import type { Handlers } from "../contract/request";
import { webKeys, type WebChange, type WebRequests, type WebSettings } from "../contract/web-access";
import type { webPackageManager } from "../platform/web-package";
import type { OpenWebWorker, WebCall } from "../platform/web-worker";
import type { webSettingsStore } from "../storage/web-settings";

type Dependencies = {
  settings:ReturnType<typeof webSettingsStore>;
  packages:ReturnType<typeof webPackageManager>;
  node:(signal:AbortSignal)=>Promise<string>;
  open:OpenWebWorker;
};
export type WebSession = {search:boolean; signal:AbortSignal; call:WebCall};
export type WebSessionFactory = (signal:AbortSignal)=>Promise<WebSession | undefined>;

const conflict = "Web の設定が変更されました。再読み込みしてください。";
const invalid = "Web の設定を確認してください。";

export function webAccess({settings,packages,node,open}:Dependencies) {
  let revision = crypto.randomUUID();
  let generation = new AbortController();
  let saving = false;
  let installing:{id:string; controller:AbortController} | undefined;

  function revoke() {
    const previous = generation;
    revision = crypto.randomUUID();
    generation = new AbortController();
    previous.abort();
  }

  async function state():Promise<WebSettings> {
    const expected = revision;
    const installed = await packages.installed();
    if (expected !== revision) throw new Error(conflict);
    const {search,keys} = settings.read();
    return {revision,installed,search:installed && search,configured:webKeys.filter(key => !!keys[key])};
  }

  function edit(change:Exclude<WebChange,{action:"install"|"remove"}>, installed:boolean) {
    const config = settings.read();
    if (change.action === "search" && installed && typeof change.enabled === "boolean") {
      config.search = change.enabled;
    } else if (change.action === "key" && webKeys.includes(change.key)) {
      const {key,value} = change;
      if (value === null) delete config.keys[key];
      else if (installed && typeof value === "string" && value.trim() && !/[\p{Cc}\p{Cf}]/u.test(value) && Buffer.byteLength(value) <= 4096) {
        config.keys[key] = value.trim();
      } else throw new Error(invalid);
    } else throw new Error(invalid);
    settings.save(config);
  }

  const handlers:Handlers<WebRequests> = {
    async webSettings() {
      if (saving) throw new Error(conflict);
      return state();
    },
    async changeWebAccess({revision:expected,change}) {
      if (saving || revision !== expected) throw new Error(conflict);
      saving = true;
      if (change.action === "install") installing = {id:change.id,controller:new AbortController()};
      try {
        const installed = await packages.installed();
        if (change.action === "install" && installing) {
          if (installed || typeof change.id !== "string" || !change.id || change.id.length > 80) throw new Error(invalid);
          const {signal} = installing.controller;
          await node(signal);
          signal.throwIfAborted();
          settings.save({...settings.read(),search:false});
          await packages.install(signal);
        } else if (change.action === "remove" && installed) {
          revoke();
          await packages.remove();
        } else if (change.action === "key" || change.action === "search") edit(change,installed);
        else throw new Error(invalid);
        if (change.action !== "remove") revoke();
        return await state();
      } finally { installing = undefined; saving = false; }
    },
    cancelWebInstall({id}) { if (installing && installing.id === id) installing.controller.abort(); },
  };

  const session:WebSessionFactory = async turn => {
    if (saving || turn.aborted) return;
    const signal = AbortSignal.any([turn,generation.signal]);
    try {
      if (!await packages.installed() || saving || signal.aborted) return;
      const config = settings.read();
      let client:Promise<WebCall> | undefined;
      return {search:config.search,signal,async call(name,args,validate) {
        signal.throwIfAborted();
        if (!config.search && (name === "web_search" || name === "source_check")) throw new Error(invalid);
        client ??= packages.entry().then(entry => open(entry,signal));
        const execute = await client;
        const result = await execute(name,args,validate);
        signal.throwIfAborted();
        if (Object.values(config.keys).some(value => result.includes(value))) throw new Error(invalid);
        return result;
      }};
    } catch { return; }
  };

  return {handlers,session,get busy() { return saving; },shutdown() { installing?.controller.abort(); generation.abort(); }};
}
