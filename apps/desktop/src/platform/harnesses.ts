import { resolveThinking } from "../contract/generation-models";
import { homedir } from "node:os";
import { waitForModels, type Completion, type Delta, type Turn, type Model } from "../contract/provider";
import type { Preferences } from "../contract/preferences";
import { codex } from "./codex";
import { claude } from "./claude";

const adapters={
  "Codex":{command:"codex",setting:"enableCodex",run:codex},
  "Claude":{command:"claude",setting:"enableClaude",run:claude},
} as const;
type Key=keyof typeof adapters;
type Launch={read():{binary?:string};environment():Promise<Record<string,string>>};

export function cliPath() {
  return [process.env.PATH,homedir()+"/.local/bin","/opt/homebrew/bin","/usr/local/bin"].filter(Boolean).join(":");
}

export class Harnesses {
  private cache=new Map<Key,Promise<Model[]>>();
  constructor(private settings:()=>Pick<Preferences,"enableCodex"|"enableClaude"|"enablePi">,private launches?:Record<Key,Launch>) {}

  get piEnabled() { return this.settings().enablePi; }

  invalidate(key:Key) { this.cache.delete(key); }

  private command(key:Key) {
    const {command,setting}=adapters[key];
    const path=this.settings()[setting] && Bun.which(this.launches?.[key].read().binary || command,{PATH:cliPath()});
    if (!path) throw new Error(`${command}: プロバイダーの設定と CLI を確認してください。`);
    return path;
  }

  private async run(key:Key,command:string,signal:AbortSignal,turn?:Turn) {
    if (turn?.input.background && turn.input.thinking) {
      const {input}=turn;
      const selected=(await waitForModels(signal,()=>this.catalog(key))).find(item=>item.model===input.model);
      signal.throwIfAborted();
      turn={...turn,input:{...input,thinking:resolveThinking(selected?.levels,turn.input.thinking)}};
    }
    const variables=await this.launches?.[key].environment();
    signal.throwIfAborted();
    turn?.check();
    if (command!==this.command(key)) throw new Error("実行設定が変更されました。");
    return adapters[key].run(command,signal,turn,{...process.env,PATH:cliPath(),...variables});
  }

  async catalog(key:Key,refresh=false):Promise<Model[]> {
    const command=this.command(key);
    let pending=this.cache.get(key);
    if (!pending || refresh) {
      pending=this.run(key,command,AbortSignal.timeout(15000)).then(result=>{
        if (typeof result==="string") throw new Error("モデルを取得できません。");
        return result;
      });
      this.cache.set(key,pending);
    }
    try { return await pending; }
    catch {
      if (this.cache.get(key)===pending) this.cache.delete(key);
      throw new Error(`${key} のモデルを取得できません。`);
    }
  }

  async models(refresh:boolean) {
    const settings=this.settings();
    return (await Promise.all((Object.keys(adapters) as Key[]).map(key=>{
      if (!settings[adapters[key].setting]) { this.cache.delete(key); return []; }
      return this.catalog(key,refresh).catch(()=>[]);
    }))).flat();
  }

  complete(input:Completion,signal:AbortSignal,delta?:Delta) {
    const key=input.provider as Key;
    if (!Object.hasOwn(adapters,key)) return;
    if (input.external) throw new Error("外部 MCP には Pi のモデルを選択してください。");
    const command=this.command(key);
    const check=()=>{
      signal.throwIfAborted();
      if (!this.settings()[adapters[key].setting]) throw new Error("プロバイダーが無効です。");
      input.beforeSend?.();
    };
    check();
    return this.run(key,command,signal,{
      input,delta,check,images:input.image ? [input.image] : input.images ?? [],
      async execute(name,args) {
        check();
        if (!input.tools?.definitions.some(tool=>tool.name===name)) return;
        const stopped=Promise.withResolvers<undefined>();
        const stop=()=>stopped.resolve(undefined);
        signal.addEventListener("abort",stop,{once:true});
        try { return await Promise.race([input.tools.execute(name,args),stopped.promise]); }
        catch { return; }
        finally { signal.removeEventListener("abort",stop); signal.throwIfAborted(); }
      },
    });
  }
}
