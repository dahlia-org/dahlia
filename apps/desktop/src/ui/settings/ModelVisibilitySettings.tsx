import { createMemo, createSignal, For, onCleanup, Show } from "solid-js";
import { EyeOff, RefreshCw, Search, Star } from "@lucide/solid";
import { isGateway } from "../../contract/gateway";
import { setModelsVisible, modelID, type ModelOption, type ModelVisibility } from "../../contract/model-visibility";
import { createLanguage, createTranslator } from "../language";
import { searchModels } from "../model-search";
import { modelDisplayName } from "../model-name";
import { modelName } from "../reasoning";
import { favoriteModels, parseStars, setStar, starSnapshot, subscribeStars } from "../model-stars";
import "./model-visibility.css";

export type ModelSettings={
  catalog:ModelOption[];visibility:ModelVisibility;loading:boolean;
  update:(visibility:ModelVisibility)=>void;refresh:()=>void;
};

export function ModelVisibilitySettings(props:ModelSettings) {
  const t=createTranslator(),language=createLanguage();
  const [ids,read]=createSignal(parseStars(starSnapshot()));
  onCleanup(subscribeStars(()=>read(parseStars(starSnapshot()))));
  const [failed,fail]=createSignal(false);
  const [query,search]=createSignal("");
  const [hiddenOnly,filter]=createSignal(false);
  const [limit,show]=createSignal(40);
  let list!:HTMLDivElement;
  const counts=createMemo(()=>{
    const result=new Map<string,number>();
    for (const item of props.catalog) if (!item.hidden) result.set(item.provider,(result.get(item.provider) ?? 0)+1);
    return result;
  });
  const matches=createMemo(()=>favoriteModels(searchModels(hiddenOnly() ? props.catalog.filter(item=>item.hidden) : props.catalog,query()),ids(),false).models);
  const locked=(item:ModelOption)=>!item.hidden && counts().get(item.provider)===1 && isGateway(item.provider);
  function start() {show(40);list.scrollTop=0;}
  function change(items:ModelOption[],visible:boolean) {
    props.update(setModelsVisible(props.visibility,props.catalog,items,visible));
  }
  return <fieldset class="model-visibility" data-setting="agents.modelVisibility">
    <div class="visibility-heading">
      <h3>{language()==="ja" ? "モデル" : "Models"}</h3>
      <button type="button" class="quiet" aria-label={t("一覧を再取得")} disabled={props.loading} onClick={props.refresh}><RefreshCw aria-hidden="true"/></button>
    </div>
    <div class="visibility-actions">
      <label class="visibility-search"><Search aria-hidden="true"/><input type="search" aria-label={t("モデルを検索")}
        placeholder={t("モデルを検索")} value={query()} onInput={event=>{search(event.currentTarget.value);start();}}
        onKeyDown={event=>{
          if (event.isComposing || event.keyCode===229) return;
          if (event.key==="Enter") event.preventDefault();
          if (event.key==="Escape" && query()) {event.preventDefault();event.stopPropagation();search("");start();}
        }}/></label>
      <small aria-live="polite">{props.loading ? t("読み込み中…") : t("検索結果：{0} 件",matches().length)}</small>
      <button type="button" class="quiet" disabled={props.loading || !matches().some(item=>item.hidden)}
        onClick={()=>change(matches(),true)}>{t("すべてオン")}</button>
      <button type="button" class="quiet" disabled={props.loading || !matches().some(item=>!item.hidden && !locked(item))}
        onClick={()=>change(matches(),false)}>{t("すべてオフ")}</button>
      <button class="quiet" type="button" aria-pressed={hiddenOnly() ? "true" : "false"} onClick={()=>{filter(!hiddenOnly());start();}}>
        <EyeOff aria-hidden="true"/>{t("非表示のみ")}
      </button>
    </div>
    <Show when={failed()}><p role="alert">{t("お気に入りを保存できませんでした。")}</p></Show>
    <div class="visibility-models" ref={list}>
      <For each={matches().slice(0,limit())} keyed={modelID}>{item=>{
        const starred=()=>ids().has(modelID(item()));
        const name=()=>modelDisplayName(item());
        const detail=()=>item().service ?? item().model;
        return <div class="model-row">
          <button type="button" class="quiet model-star" disabled={props.loading} aria-pressed={starred() ? "true" : "false"}
            aria-label={t(starred() ? "お気に入りから外す" : "お気に入りに追加")+" · "+modelName(item())}
            onClick={()=>{try {setStar(modelID(item()),!starred());fail(false);} catch {fail(true);}}}>
            <Star aria-hidden="true" fill={starred() ? "currentColor" : "none"}/>
          </button>
          <label class="visibility-option">
            <span><bdi>{name()}</bdi><Show when={detail()!==name()}><small><bdi>{detail()}</bdi></small></Show></span>
            <input type="checkbox" role="switch" aria-description={[item().workspace,locked(item()) && t("この接続では1件以上のモデルを表示します。")].filter(Boolean).join(" ") || undefined}
              checked={!item().hidden} disabled={props.loading || locked(item())}
              onChange={event=>{event.currentTarget.checked=!item().hidden;change([item()],!!item().hidden);}}/>
          </label>
        </div>;
      }}</For>
      <Show when={!props.loading && !matches().length}><p>{t("一致するモデルがありません。")}</p></Show>
      <Show when={limit()<matches().length}><button type="button" class="quiet" onClick={()=>show(limit()+40)}>{t("さらに表示")}</button></Show>
    </div>
  </fieldset>;
}
