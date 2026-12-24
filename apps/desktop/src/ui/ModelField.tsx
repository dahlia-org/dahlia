import { useLayoutEffect, useRef, useState } from "react";
import { Check, ChevronsUpDown, Search, X } from "lucide-react";
import { sameModel } from "../contract/generation-models";
import { modelID, type ModelOption } from "../contract/model-visibility";
import { HarnessIcon, useHarnessTabs } from "./HarnessTabs";
import { harnessName, type Model, type ModelChoice } from "../contract/provider";
import { translate } from "./language";
import { searchModels } from "./model-search";
import { modelDisplayName } from "./model-name";
import { modelDetail, modelName } from "./reasoning";
import "./model-field.css";

type Props = {
  label:string; empty:string; value?:ModelChoice; choices:ModelOption[]; disabled?:boolean;
  onChange:(model?:Model)=>void;
};

export function ModelField(props:Props) {
  const [open,show] = useState(false);
  const {label,value,empty,disabled,choices} = props;
  const selected = choices.find(item=>sameModel(item,value));
  const title = value?.model ? modelName(value) : empty;
  return <div className="model-field">
    <button type="button" aria-haspopup="dialog" disabled={disabled || !value?.model && !choices.length} onClick={()=>show(true)}>
      <span>{label}</span>{value && <HarnessIcon name={harnessName(value)}/>}<bdi aria-description={title}>{value?.model ? modelDisplayName(selected ?? value) : empty}</bdi><ChevronsUpDown/>
    </button>
    {value?.model && !selected && <small>{translate("利用不可")}</small>}
    {selected?.hidden && <small>{translate("候補では非表示・選択は維持されます")}</small>}
    {open && <ModelSearch {...props} close={()=>show(false)}/>}
  </div>;
}

function ModelSearch({label,empty,value,choices,onChange,close}:Props & {close:()=>void}) {
  const dialog = useRef<HTMLDialogElement>(null);
  useLayoutEffect(()=>{
    const element = dialog.current!;
    element.showModal();
    element.querySelector("input")?.focus();
    return ()=>element.close();
  },[]);
  return <dialog ref={dialog} className="model-search" aria-label={label} onCancel={close}
    onClick={event=>{if (event.target===dialog.current) close();}}>
    <div>
      <header><h3>{label}</h3><button type="button" aria-label={translate("閉じる")} onClick={close}><X/></button></header>
      <ModelList empty={empty} value={value} choices={choices} choose={item=>{onChange(item);close();}}/>
    </div>
  </dialog>;
}

type ListProps = Pick<Props,"choices"|"value"> & {empty?:string;choose:Props["onChange"]};

export function ModelList({empty,value,choices,choose}:ListProps) {
  const search = useRef<HTMLInputElement>(null);
  const list = useRef<HTMLDivElement>(null);
  const [query,filter] = useState("");
  const [limit,show] = useState(40);
  const available = choices.filter(item=>!item.hidden);
  const {tabs,models,star,starred,error}=useHarnessTabs(available,value,()=>update(query));
  const matches = searchModels(models,query);
  function update(text:string) {
    filter(text);
    show(40);
    list.current!.scrollTop=0;
  }
  return <div className="model-list" onKeyDown={event=>{
      if (event.nativeEvent.isComposing) return;
      const target = event.target;
      if (event.key==="Escape" && query) {
        event.preventDefault();
        update("");
        search.current?.focus();
        return;
      }
      if (event.key==="Enter" && target===search.current) {
        event.preventDefault();
        if (query.trim() && matches[0]) choose(matches[0]);
      }
      if (event.key!=="ArrowDown" && event.key!=="ArrowUp") return;
      const rows = Array.from(list.current!.querySelectorAll<HTMLButtonElement>("button:not(.model-star)"));
      const index = rows.findIndex(row=>row===target);
      event.preventDefault();
      if (event.key==="ArrowDown") rows[Math.min(index+1,rows.length-1)]?.focus();
      else (rows[index-1] ?? search.current)?.focus();
    }}>
      {tabs}
      <label><Search/><input type="search" ref={search} autoFocus aria-label={translate("モデルを検索")} placeholder={translate("モデル名またはプロバイダーで検索")}
        value={query} onChange={event=>update(event.target.value)}/></label>
      <div ref={list} className="model-results">
        {error}
        {!starred && empty && !query.trim() && <button type="button" aria-pressed={!value?.model} onClick={()=>choose()}>{empty}{!value?.model && <Check/>}</button>}
        {matches.slice(0,limit).map(item=>{
          const selected = sameModel(value,item);
          const name=modelDisplayName(item);
          return <div key={modelID(item)} className="model-row"><button type="button" aria-description={modelName(item)} aria-pressed={selected} onClick={()=>choose(item)}>
            <HarnessIcon name={harnessName(item)}/><span><bdi>{name}</bdi><small>{modelDetail(item,name)}{item.vision && translate(" · 画像対応")}{item.levels?.some(level=>level!=="off") && translate(" · 推論対応")}</small></span>{selected && <Check/>}
          </button>{star(item)}</div>;
        })}
        {!matches.length && <p>{translate(starred && !models.length ? "モデルの星を押すと、ここに表示されます。" : !available.length ? "「プロバイダー」で表示するモデルを選んでください。" : "一致するモデルがありません。")}</p>}
        {limit<matches.length && <button type="button" onClick={()=>show(limit+40)}>{translate("さらに表示")}</button>}
      </div>
  </div>;
}
