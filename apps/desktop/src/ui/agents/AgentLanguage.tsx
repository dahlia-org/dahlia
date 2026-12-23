import { useEffect, useId, useState } from "react";
import { automaticLanguage, outputLanguages } from "../../contract/agent-language";
import { translate } from "../language";

const languages=Object.values(outputLanguages);
type Props={value:string; change:(value:string)=>void; showHelp?:boolean};

export function AgentLanguage({value,change,showHelp=true}:Props) {
  const description=useId();
  const [custom,setCustom]=useState(()=>value!==automaticLanguage && !languages.includes(value));
  const [draft,setDraft]=useState(custom ? value : "");
  useEffect(()=>{
    if (value===draft && custom) return;
    const other=value!==automaticLanguage && !languages.includes(value);
    setCustom(other);
    if (other) setDraft(value);
  },[value]);
  const automatic=!custom && value===automaticLanguage;
  return <>
    <label className="agent-language" data-setting="agent.language">{translate("応答言語")}
      <select aria-describedby={description} value={custom ? "custom" : value} onChange={event=>{
        const selected=event.target.value;
        setCustom(selected==="custom");
        change(selected==="custom" ? draft : selected);
      }}>
        <option value={automaticLanguage}>{translate("自動")}</option>
        {languages.map(name=><option key={name} value={name}>{name}</option>)}
        <option value="custom">{translate("カスタム")}</option>
      </select>
    </label>
    {custom && <label className="agent-language-other">{translate("言語名")}
      <input required autoFocus value={draft} onChange={event=>{ setDraft(event.target.value); change(event.target.value); }}/>
    </label>}
    <small hidden={!showHelp} className="agent-language-hint" id={description}>{automatic
      ? translate("初回はアプリの表示言語で、その後は会話に合わせて応答します。")
      : translate("別の言語での応答を依頼したときだけ切り替えます。")}</small>
  </>;
}
