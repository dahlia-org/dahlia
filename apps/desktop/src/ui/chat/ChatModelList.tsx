import { HarnessIcon, useHarnessTabs } from "../HarnessTabs";
import { useLayoutEffect, useMemo, useRef, useState, type ReactNode, type KeyboardEvent } from "react";
import { Check, Search, X } from "lucide-react";
import { sameModel } from "../../contract/generation-models";
import { modelID, type ModelOption } from "../../contract/model-visibility";
import { harnessName, type ModelChoice } from "../../contract/provider";
import { translate } from "../language";
import { modelDisplayName } from "../model-name";
import { searchModels } from "../model-search";
import { modelLabel, modelName } from "../reasoning";
import { chatModelOptions, modelDisambiguation, modelPageSize } from "./chat-model-options";

type Props={
  current?:ModelChoice; custom?:ModelChoice; catalog?:ModelOption[]; error:string;
  children:ReactNode; retry:()=>void; choose:(item:ModelOption|null)=>void;
};

export function ChatModelList({current,custom,catalog,error,retry,choose,children}:Props) {
  const rows=useRef<HTMLDivElement>(null);
  const search=useRef<HTMLInputElement>(null);
  const [query,filter]=useState<string>();
  const [limit,show]=useState(modelPageSize);
  const available=useMemo(()=>chatModelOptions(catalog ?? [],custom),[catalog,custom]);
  const qualifier=useMemo(()=>{
    const details=new Map<string,ReturnType<typeof modelDisambiguation>>();
    for (const group of new Set(available.map(harnessName))) {
      details.set(group,modelDisambiguation(available.filter(item=>harnessName(item)===group)));
    }
    return details;
  },[available]);
  const chosen=custom ?? current;
  const {tabs,models,star,starred,error:starError}=useHarnessTabs(available,chosen,()=>update(query));
  const matches=searchModels(models,query ?? "");
  const selected=catalog?.find(item=>sameModel(item,chosen));
  const invalid=catalog && chosen && (!selected || chosen.thinking && !selected.levels?.includes(chosen.thinking));
  const searching=query!==undefined;

  useLayoutEffect(()=>{
    if (search.current) return search.current.focus({preventScroll:true});
    const active=rows.current?.querySelector<HTMLButtonElement>('button:not(.model-star)[aria-pressed="true"]') ?? rows.current?.querySelector("button");
    active?.focus({preventScroll:true});
    active?.scrollIntoView({block:"nearest"});
  },[catalog,searching]);

  function update(text?:string) {
    filter(text);
    show(modelPageSize);
    if (rows.current) rows.current.scrollTop=0;
  }
  function keyDown(event:KeyboardEvent) {
    if (event.nativeEvent.isComposing) return;
    if (searching && event.key==="Escape") {
      event.preventDefault();
      event.stopPropagation();
      update();
    } else if (event.target===search.current) {
      if (event.key==="Enter") {
        event.preventDefault();
        if (query?.trim() && matches[0]) choose(matches[0]);
      } else if (event.key==="ArrowDown") {
        event.preventDefault();
        rows.current?.querySelector("button")?.focus();
      }
    } else if (available.length && !event.altKey && !event.metaKey && !event.ctrlKey && event.key.length===1 && event.key.trim()) {
      event.preventDefault();
      update((query ?? "")+event.key);
      search.current?.focus();
    }
  }

  return <div className="chat-model-list" onKeyDown={keyDown}>
    {tabs}
    <div className="chat-model-heading">
      {searching ? <input ref={search} type="search" value={query} aria-label={translate("モデルを検索")}
        placeholder={translate("モデルを検索")} onChange={event=>update(event.target.value)}/> :
        <span>{translate("モデルを選択")}</span>}
      {!!available.length && <button type="button" className="quiet model-filter" aria-label={translate(searching ? "閉じる" : "モデルを検索")}
        onClick={()=>update(searching ? undefined : "")}>{searching ? <X/> : <Search/>}</button>}
    </div>
    <div className="chat-model-rows" ref={rows}>
      {starError}
      {!starred && current && !query?.trim() && <button className="quiet model-default" type="button" aria-description={modelLabel(current)} aria-pressed={!custom}
        onClick={()=>choose(null)}>{translate("デフォルト")}{!custom && <Check aria-hidden/>}</button>}
      {error ? <div role="alert">{error}<button type="button" onClick={retry}>{translate("再試行")}</button></div> :
        !catalog ? <p role="status">{translate("読み込み中…")}</p> : <>
          {invalid ? <p role="alert">{translate("利用できない組み合わせです。モデルか推論強度を選び直してください。")}</p> :
            selected?.hidden && <p>{translate("候補では非表示・選択は維持されます")}</p>}
          {matches.slice(0,limit).map(item=>{
            const checked=sameModel(item,custom);
            const group=harnessName(item);
            const detail=qualifier.get(group)?.(item);
            return <div key={modelID(item)} className="model-row"><button className="quiet model-option" type="button" aria-description={modelName(item)} aria-pressed={checked}
              onClick={()=>choose(item)}><HarnessIcon name={group}/><bdi>{modelDisplayName(item)}</bdi>{detail && <small><bdi>{detail}</bdi></small>}{checked && <Check aria-hidden/>}</button>{star(item)}</div>;
          })}
          {!matches.length && <p role="status">{translate(starred && !models.length ? "モデルの星を押すと、ここに表示されます。" : available.length ? "一致するモデルがありません。" : "「プロバイダー」で表示するモデルを選んでください。")}</p>}
          {limit<matches.length && <button type="button" className="quiet" onClick={()=>show(limit+modelPageSize)}>{translate("さらに表示")}</button>}
        </>}
    </div>
    {children}
  </div>;
}
