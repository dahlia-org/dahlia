import { createEffect, createMemo, createSignal, For, onCleanup, Show } from "solid-js";
import type { Client } from "../contract/api";
import { skills, type SkillDraft, type SkillEntry } from "../contract/agents";
import { createTranslator } from "./language";
import { requestError } from "./language-core";
import { latestRequest, observeWorkspace } from "./workspace-changes";
import { builtins } from "./skill-choices";
import { SkillEditor } from "./SkillEditor";

type API=Pick<Client,"mySkills"|"saveSkill"|"skillVersion"|"setSkillPolicy">;

export function Skills({api,changes}:{api:API;changes:EventTarget}) {
  const t=createTranslator();
  const included=createMemo(builtins);
  const [items,list]=createSignal<SkillEntry[]>([]);
  const [current,open]=createSignal<SkillDraft>();
  const [busy,lock]=createSignal(false);
  const [error,fail]=createSignal("");
  let active=true;
  onCleanup(()=>{active=false;});
  async function run(action:()=>Promise<void>) {
    lock(true);fail("");
    try {await action();}
    catch (reason) {if (active) fail(requestError(reason));}
    finally {if (active) lock(false);}
  }
  const read=latestRequest();
  function refresh() {
    return read.run(()=>api.mySkills({}),list,reason=>fail(requestError(reason)));
  }
  onCleanup(read.cancel);
  onCleanup(observeWorkspace(changes,event=>{
    if (event.kind==="skills") void refresh();
  }));
  createEffect(()=>true,()=>{void run(refresh);});
  function policy(item:SkillEntry,key:"pinned"|"locked",input:HTMLInputElement) {
    const {name,revision,pinned,locked}=item;
    const checked=input.checked;
    input.checked=item[key];
    void run(async()=>{
      await api.setSkillPolicy({name,revision,pinned,locked,[key]:checked});
      await refresh();
    });
  }
  const selected=()=>items().find(item=>item.name===current()?.name);
  return <fieldset class="details my-skills" disabled={busy()}>
    <legend>{t("マイスキル")}</legend>
    <small>{t("保存時にスキルの安全性をチェックします。会話をもとに手順を自動で書き換えることはありません。")}</small>
    <details><summary>{t("組み込みスキル")}</summary><For each={included()}>{item=>
      <p><b>{item.label} · /skill:{item.name}</b><br/>{skills[item.name].instructions}</p>}</For></details>
    <Show when={error()}><p role="alert">{error()} <button type="button" onClick={()=>run(refresh)}>{t("再読込")}</button></p></Show>
    <Show when={current()} keyed fallback={<>
      <For each={items()}>{item=><div class="skill-entry"><button type="button" onClick={()=>run(async()=>{
        const draft=await api.skillVersion({name:item.name,revision:item.revision});
        if (active) open(draft);
      })}>{item.archived ? t("保管済み · ") : ""}{item.name} · {t("第{0}版 · 使用{1}回",item.revision,item.uses)}</button> {item.description}
        <div class="actions">
          <label><input type="checkbox" checked={item.pinned} onChange={e=>policy(item,"pinned",e.currentTarget)}/>{t("固定")}</label>
          <label><input type="checkbox" checked={item.locked} onChange={e=>policy(item,"locked",e.currentTarget)}/>{t("ロック")}</label>
        </div></div>}</For>
      <button type="button" onClick={()=>open({name:"",description:"",instructions:"",revision:0})}>{t("スキルを作成")}</button>
    </>}>{draft=><SkillEditor api={api} initial={draft} history={input=>api.skillVersion(input)}
      locked={selected()?.locked} pinned={selected()?.pinned} done={saved=>{open(undefined);if (saved) void run(refresh);}}/>}</Show>
  </fieldset>;
}
