import { favoriteModels, useModelStars } from "../HarnessTabs";
import { useLayoutEffect, useMemo, useRef, useState, type KeyboardEvent } from "react";
import { Boxes, Check, Search, Star, X } from "lucide-react";
import { sameModel } from "../../contract/generation-models";
import { modelID, type ModelOption } from "../../contract/model-visibility";
import type { ModelChoice } from "../../contract/provider";
import { translate } from "../language";
import { modelDisplayName } from "../model-name";
import { searchModels } from "../model-search";
import { destinationLabel, modelName } from "../reasoning";
import { accountID, chatModelOptions, modelAccounts, modelAccountLabel, modelPageSize } from "./chat-model-options";

function AccountIcon({logo}:{logo?:string}) {
  return logo ? <i aria-hidden className="ai-logo" data-provider={logo}/> : <Boxes aria-hidden/>;
}

type Props={
  current?:ModelChoice; custom?:ModelChoice; catalog?:ModelOption[]; error:string;
  allowReset?:boolean; retry:()=>void; choose:(item:ModelOption|null)=>void;
};

export function ChatModelList({current,custom,catalog,error,retry,choose,allowReset}:Props) {
  const rows=useRef<HTMLDivElement>(null);
  const search=useRef<HTMLInputElement>(null);
  const [query,filter]=useState<string>();
  const [limit,show]=useState(modelPageSize);
  const [tab,select]=useState("favorites");
  const [preview,showPreview]=useState<ModelOption>();
  const [tabPreview,previewTab]=useState<string>();
  const available=useMemo(()=>catalog?.filter(item=>!item.hidden) ?? [],[catalog]);
  const accounts=useMemo(()=>modelAccounts(available),[available]);
  const chosen=custom ?? current;
  const {star,ids,error:starError}=useModelStars();
  const account=accounts.get(tab);
  const starred=!account;
  const group=account?.models ?? available;
  const {models:ordered,count}=favoriteModels(group,ids,starred,chosen);
  const models=chatModelOptions(ordered,chosen,count);
  const matches=searchModels(models,query ?? "");
  const selected=catalog?.find(item=>sameModel(item,chosen));
  const context=preview ?? (selected && group.includes(selected) ? selected : matches[0]);
  const source=context && modelAccountLabel(context,accounts);
  const heading=account?.label ?? translate("お気に入り");
  const ambiguous=starred && context && matches.some(item=>
    !sameModel(item,context) && modelDisplayName(item)===modelDisplayName(context));
  const detail=tabPreview ?? (source!==heading && (!starred || ambiguous) ? source : undefined);
  const invalid=catalog && chosen && (!selected || chosen.thinking && !selected.levels?.includes(chosen.thinking));
  const searching=query!==undefined;

  useLayoutEffect(()=>{
    if (search.current) return search.current.focus({preventScroll:true});
    const active=rows.current?.querySelector<HTMLButtonElement>('button:not(.model-star)[aria-pressed="true"]')
      ?? rows.current?.querySelector("button") ?? rows.current?.closest(".chat-model-popup")?.querySelector<HTMLButtonElement>(".favorite-filter");
    active?.focus({preventScroll:true});
    active?.scrollIntoView({block:"nearest"});
  },[catalog,searching]);

  function update(text?:string) {
    showPreview(undefined);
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

  function switchTab(id:string) {
    previewTab(undefined);
    select(id);
    update();
  }
  return <>
    <div className="model-accounts" role="group" aria-label={translate("AI アカウント")}>
      <button type="button" className="quiet favorite-filter" aria-label={translate("お気に入り")} aria-pressed={starred} onClick={()=>switchTab("favorites")}>
        <Star aria-hidden fill={starred ? "currentColor" : "none"}/>
      </button>
      {[...accounts].map(([id,{label,host,logo}])=><button type="button" key={id} className="quiet account-option"
        aria-label={host ? `${label} · ${host}` : label}
        onMouseEnter={()=>previewTab(host ?? label)} onMouseLeave={()=>previewTab(undefined)}
        onFocus={()=>previewTab(host ?? label)} onBlur={()=>previewTab(undefined)}
        aria-pressed={id===tab} onClick={()=>switchTab(id)}>
        <AccountIcon logo={logo}/>
      </button>)}
    </div>
    <div className="chat-model-list" onKeyDown={keyDown}>
    <div className="chat-model-heading">
      {searching ? <input ref={search} type="search" value={query} aria-label={translate("モデルを検索")}
        placeholder={translate("モデルを検索")} onChange={event=>update(event.target.value)}/> :
        <span>{account ? <AccountIcon logo={account.logo}/> : <Star aria-hidden fill="currentColor"/>}<bdi>{heading}</bdi></span>}
      {detail && <small className="model-source"><bdi>{detail}</bdi></small>}
      {!!available.length && <button type="button" className="quiet model-filter" aria-label={translate(searching ? "閉じる" : "モデルを検索")}
        onClick={()=>update(searching ? undefined : "")}>{searching ? <X/> : <Search/>}</button>}
    </div>
    <div className="chat-model-rows" ref={rows}>
      {starError}
      {allowReset && (current || custom) && !query?.trim() && <button className="quiet model-default" type="button" aria-description={current && destinationLabel(current,catalog)} aria-pressed={!custom}
        onClick={()=>choose(null)}>{translate("デフォルト")}{!custom && <Check aria-hidden/>}</button>}
      {error ? <div role="alert">{error}<button type="button" onClick={retry}>{translate("再試行")}</button></div> :
        !catalog ? <p role="status">{translate("読み込み中…")}</p> : <>
          {invalid ? <p role="alert">{translate("利用できない組み合わせです。モデルか推論強度を選び直してください。")}</p> :
            selected?.hidden && <p>{translate("候補では非表示・選択は維持されます")}</p>}
          {matches.slice(0,limit).map(item=>{
            const checked=sameModel(item,allowReset ? custom : chosen);
            const origin=starred ? accounts.get(accountID(item)) : undefined;
            return <div key={modelID(item)} className="model-row"
              onMouseEnter={()=>showPreview(item)} onMouseLeave={()=>showPreview(undefined)}
              onFocus={()=>showPreview(item)} onBlur={()=>showPreview(undefined)}>
              <button className="quiet model-option" type="button" aria-description={modelName(item)} aria-pressed={checked}
                onClick={()=>choose(item)}>
                {origin && <AccountIcon logo={origin.logo}/>}
                <span className="model-identity">
                  <bdi>{modelDisplayName(item)}</bdi>
                  {origin?.host && <small><bdi dir="ltr">{origin.host}</bdi></small>}
                </span>
                {checked && <Check aria-hidden className="model-check"/>}
              </button>
              {star(item,false,()=>update(query))}
            </div>;
          })}
          {!matches.length && <p role="status">{translate(starred && !models.length ? "モデルの星を押すと、ここに表示されます。" : available.length ? "一致するモデルがありません。" : "「AI アカウント」の詳細設定で表示するモデルを選んでください。")}</p>}
          {limit<matches.length && <button type="button" className="quiet" onClick={()=>show(limit+modelPageSize)}>{translate("さらに表示")}</button>}
        </>}
    </div>
    </div>
  </>;
}
