import { translate } from "./language";
import { useEffect, useState } from "react";
import type { Client } from "../contract/api";
import { skills, type BuiltinSkill, type Skill, type SkillDraft, type SkillEntry } from "../contract/agents";

const blank:SkillDraft={name:"",description:"",instructions:"",revision:0};
const builtins=()=>(Object.keys(skills) as BuiltinSkill[]).map(name=>({key:name,name,label:translate(skills[name].name)}));

export function useSkills(api:Pick<Client,"mySkills">,onError:(message:string)=>void) {
  const [items,setItems]=useState<SkillEntry[]>([]);
  const [revision,reload]=useState(0);
  useEffect(()=>{
    let active=true;
    api.mySkills({}).then(data=>{if(active) setItems(data);}).catch(reason=>{if(active) onError(String(reason));});
    return ()=>{active=false;};
  },[api,onError,revision]);
  const choices:{key:Skill;name:string;label:string}[]=[...builtins(),...items.filter(item=>!item.archived)
    .map(item=>({key:`user:${item.name}` as const,name:item.name,label:`${item.name} · ${item.description}`}))];
  return {items,choices,refresh:()=>reload(value=>value+1)};
}

type EditorProps={api:Pick<Client,"saveSkill"|"skillVersion">;initial:SkillDraft;done:(saved:boolean)=>void;locked?:boolean;pinned?:boolean};

export function SkillEditor({api,initial,done,locked,pinned}:EditorProps) {
  const [draft,edit]=useState(initial);
  const [busy,setBusy]=useState(false);
  const [error,setError]=useState("");
  const [version,choose]=useState(initial.revision);
  async function perform(action:()=>Promise<void>) {
    setBusy(true); setError("");
    try {await action();} catch(reason) {setError(String(reason));} finally {setBusy(false);}
  }
  function save(archived:boolean) {
    void perform(async()=>{await api.saveSkill({...draft,archived});done(true);});
  }
  return <fieldset disabled={busy} className="details skill-editor" onKeyDown={event=>{
    if (event.target instanceof HTMLInputElement && event.key==="Enter" && !event.nativeEvent.isComposing) event.preventDefault();
  }}><legend>{translate("スキルの確認")}</legend>
    <small>{translate("呼び出したときに手順をモデルに送信します。秘密や個人情報、意図しない指示がないことを確認してください。")}</small>
    {initial.revision>1 && <label>{translate("参照する版")}<select value={version} onChange={event=>{
      const revision=Number(event.target.value);
      void perform(async()=>{
        const item=await api.skillVersion({name:initial.name,revision});
        edit({...initial,...item,revision:initial.revision});choose(revision);
      });
    }}>{Array.from({length:initial.revision},(_,index)=>initial.revision-index).map(number=><option key={number} value={number}>{translate("第{0}版", number)}</option>)}</select></label>}
    <label>{translate("スキル名")}<input disabled={!!initial.revision} placeholder="meeting-prep" value={draft.name} onChange={event=>edit({...draft,name:event.target.value})}/></label>
    <label>{translate("スキルの説明")}<input readOnly={locked} aria-label={translate("スキルの説明")} value={draft.description} onChange={event=>edit({...draft,description:event.target.value})}/></label>
    <label>{translate("手順")}<textarea readOnly={locked} rows={7} value={draft.instructions} onChange={event=>edit({...draft,instructions:event.target.value})}/></label>
    {error && <p role="alert">{error}</p>}
    <div className="actions"><button disabled={locked} type="button" onClick={()=>save(false)}>{version===initial.revision ? translate("スキルを保存") : translate("新しい版として復元")}</button>
      {initial.revision>0 && <button disabled={locked || pinned} type="button" onClick={()=>save(true)}>{translate("保管")}</button>}
      <button type="button" onClick={()=>done(false)}>{translate("キャンセル")}</button></div>
  </fieldset>;
}

export function Skills({api}:{api:Client}) {
  const [error,setError]=useState("");
  const [current,open]=useState<SkillDraft>();
  const [loading,setLoading]=useState(false);
  const {items,refresh}=useSkills(api,setError);
  const selected=items.find(item=>item.name===current?.name);
  function policy({name,revision,pinned,locked}:SkillEntry) {
    setLoading(true);setError("");
    api.setSkillPolicy({name,revision,pinned,locked}).then(refresh)
      .catch(reason=>setError(String(reason))).finally(()=>setLoading(false));
  }
  return <fieldset className="details" disabled={loading}><legend>{translate("マイスキル")}</legend>
    <small>{translate("保存時にスキルの安全性をチェックします。会話をもとに手順を自動で書き換えることはありません。")}</small>
    <details><summary>{translate("組み込みスキル")}</summary>{builtins().map(({name,label})=><p key={name}><b>{label} · /skill:{name}</b><br/>{skills[name].instructions}</p>)}</details>
    {error && <p role="alert">{error}</p>}
    {current ? <SkillEditor api={api} initial={current} locked={selected?.locked} pinned={selected?.pinned} done={saved=>{open(undefined);if(saved) refresh();}}/> : <>
      {items.map(item=><div key={item.name}><button type="button" onClick={()=>{
        setLoading(true);setError("");
        api.skillVersion({name:item.name,revision:item.revision}).then(open).catch(reason=>setError(String(reason))).finally(()=>setLoading(false));
      }}>{item.archived ? translate("保管済み · ") : ""}{item.name} · {translate("第{0}版 · 使用{1}回", item.revision, item.uses)}</button> {item.description}
        <div className="actions">
          <label><input type="checkbox" checked={item.pinned} onChange={event=>policy({...item,pinned:event.target.checked})}/>{translate("固定")}</label>
          <label><input type="checkbox" checked={item.locked} onChange={event=>policy({...item,locked:event.target.checked})}/>{translate("ロック")}</label>
        </div></div>)}
      <button type="button" onClick={()=>open(blank)}>{translate("スキルを作成")}</button>
    </>}
  </fieldset>;
}
