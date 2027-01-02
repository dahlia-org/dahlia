import { createEffect, createMemo, createSignal, For, onCleanup, Show, untrack } from "solid-js";
import { Boxes, Check, ChevronDown, Star } from "@lucide/solid";
import { Popover } from "../../../lib/components/ui/popover";
import { sameModel } from "../../contract/generation-models";
import { modelID, type ModelOption } from "../../contract/model-visibility";
import type { ModelChoice } from "../../contract/provider";
import { createTranslator } from "../language";
import { modelDisplayName } from "../model-name";
import { searchModels } from "../model-search";
import { favoriteModels, parseStars, setStar, starSnapshot, subscribeStars } from "../model-stars";
import { modelName } from "../reasoning";
import { chatModelOptions, modelAccountLabel, modelAccounts, modelPageSize } from "./chat-model-options";
import "../harness-tabs.css";
import "./chat-model.css";

type Props={
  label:string;hint?:string;catalog?:ModelOption[];current?:ModelChoice;custom:boolean;empty?:string;review?:boolean;disabled:boolean;
  choose:(item:ModelOption|null)=>void;
};

function Choices(props:Props & {close:()=>void}) {
  const t=createTranslator();
  const [raw,refresh]=createSignal(starSnapshot());
  onCleanup(subscribeStars(()=>refresh(starSnapshot())));
  const ids=createMemo(()=>parseStars(raw()));
  const [failed,fail]=createSignal(false);
  const [tab,select]=createSignal(untrack(()=>props.empty ? "all" : "favorites"));
  const [query,filter]=createSignal("");
  const [limit,show]=createSignal(modelPageSize);
  const available=createMemo(()=>props.catalog?.filter(item=>!item.hidden) ?? []);
  const accounts=createMemo(()=>modelAccounts(available()));
  const account=()=>accounts().get(tab());
  const starred=()=>!account() && tab()!=="all";
  const matches=createMemo(()=>{
    const {models,count}=favoriteModels(account()?.models ?? available(),ids(),starred(),props.current);
    return searchModels(chatModelOptions(models,props.current,count),query());
  });
  let search!:HTMLInputElement,rows!:HTMLDivElement;
  createEffect(()=>true,()=>{search.focus({preventScroll:true});});
  function update(value:string) {
    filter(value);show(modelPageSize);rows.scrollTop=0;
  }
  function switchTo(id:string) {
    select(id);update("");search.focus();
  }
  function choose(item:ModelOption|null) {
    if (props.disabled) return;
    props.close();
    props.choose(item);
  }
  return <>
    <div class="model-accounts" role="group" aria-label={t("AI アカウント")}>
      <Show when={props.empty}><button type="button" class="quiet account-option" aria-pressed={tab()==="all" ? "true" : "false"}
        aria-label={t("すべてのモデルを表示")} onClick={()=>switchTo("all")}><Boxes aria-hidden="true"/></button></Show>
      <button type="button" class="quiet favorite-filter" aria-pressed={starred() ? "true" : "false"} aria-label={t("お気に入り")} onClick={()=>switchTo("favorites")}>
        <Star aria-hidden="true" fill={starred() ? "currentColor" : "none"}/>
      </button>
      <For each={[...accounts()]} keyed={pair=>pair[0]}>{pair=>{
        const info=()=>pair()[1];
        return <button type="button" class="quiet account-option" data-hint={info().short ?? info().label}
          aria-label={info().host ? info().label+" · "+info().host : info().label}
          aria-pressed={pair()[0]===tab() ? "true" : "false"} onClick={()=>switchTo(pair()[0])}>
          <Show when={info().logo} fallback={<Boxes/>}><i class="ai-logo" aria-hidden="true" data-provider={info().logo}/></Show>
        </button>;
      }}</For>
    </div>
    <div class="chat-model-list">
      <div class="chat-model-heading">
        <input ref={search} type="search" aria-label={t("モデルを検索")} placeholder={t("モデルを検索")} value={query()}
          onInput={event=>update(event.currentTarget.value)} onKeyDown={event=>{
            if (event.isComposing || event.keyCode===229) return;
            if (event.key==="Escape" && query()) {event.preventDefault();update("");}
            if (event.key==="ArrowDown") {event.preventDefault();rows.querySelector<HTMLButtonElement>("button")?.focus();}
            if (event.key==="Enter") {
              event.preventDefault();
              if (!event.repeat && query().trim() && matches()[0]) choose(matches()[0]);
            }
          }}/>
        <small class="model-source"><bdi>{account()?.short ?? account()?.label ?? t(starred() ? "お気に入り" : "すべて")}</bdi></small>
      </div>
      <div class="chat-model-rows" ref={rows}>
        <Show when={failed()}><p role="alert">{t("お気に入りを保存できませんでした。")}</p></Show>
        <Show when={!query().trim() && (props.empty || props.review || props.custom)}>
          <button type="button" class="quiet model-default" aria-pressed={!props.custom ? "true" : "false"} onClick={()=>choose(null)}>
            {props.empty ?? t(props.review ? "使わない（毎回手動で確認）" : "デフォルト")}<Show when={!props.custom}><Check/></Show>
          </button>
        </Show>
        <For each={matches().slice(0,limit())} keyed={modelID}>{item=>{
          const checked=()=>ids().has(modelID(item()));
          const selected=()=>sameModel(item(),props.current);
          return <div class="model-row">
            <button class="quiet model-option" type="button" aria-description={modelName(item())} aria-pressed={selected() ? "true" : "false"} onClick={()=>choose(item())}>
              <span class="model-identity"><bdi>{modelDisplayName(item())}</bdi>
                <small><bdi>{modelAccountLabel(item(),accounts())}</bdi></small></span>
              <Show when={selected()}><Check class="model-check"/></Show>
            </button>
            <button type="button" class="quiet model-star" aria-pressed={checked() ? "true" : "false"}
              aria-label={t(checked() ? "お気に入りから外す" : "お気に入りに追加")+" · "+modelName(item())}
              onClick={()=>{
                try {setStar(modelID(item()),!checked());fail(false);}
                catch {fail(true);}
              }}><Star aria-hidden="true" fill={checked() ? "currentColor" : "none"}/></button>
          </div>;
        }}</For>
        <Show when={!matches().length}><p role="status">{t(!props.catalog ? "読み込み中…" : !available().length ? "「AI アカウント」で表示するモデルを選んでください。" :
          starred() && !query() ? "モデルの星を押すと、ここに表示されます。" : "一致するモデルがありません。")}</p></Show>
        <Show when={limit()<matches().length}><button type="button" class="quiet" onClick={()=>show(limit()+modelPageSize)}>{t("さらに表示")}</button></Show>
      </div>
    </div>
  </>;
}

export function ChatModel(props:Props) {
  const t=createTranslator();
  const [open,toggle]=createSignal(false);
  const selected=createMemo(()=>props.catalog?.find(item=>sameModel(item,props.current)));
  const name=()=>selected() ? props.review ? modelName(selected()!) : modelDisplayName(selected()!) :
    props.current ? modelName(props.current)+" · "+t(props.catalog ? "利用不可" : "読み込み中…") :
    props.empty ?? t(props.review ? "使わない（毎回手動で確認）" : "モデルを選択");
  return <Popover label={t("{0}：{1}",props.label,name())} description={props.hint ?? (selected() && modelName(selected()!))} class="chat-model-popup"
    triggerClass="quiet chat-model" align="end" disabled={props.disabled} onOpenChange={toggle}
    trigger={<><Show when={props.empty}><span>{props.label}</span></Show><bdi>{name()}</bdi><ChevronDown aria-hidden="true"/></>}>
    {close=><Show when={open() && !props.disabled}><Choices {...props} close={close}/></Show>}
  </Popover>;
}
