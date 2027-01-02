import { createEffect, createMemo, createSignal, For, onCleanup, Show, untrack } from "solid-js";
import { CalendarDays, Check, Folder, List, ListX, Repeat2, Search, SlidersHorizontal, Star, Tag, Trash2, X } from "@lucide/solid";
import type { Client } from "../../contract/api";
import type { Filter, Project, SearchPage } from "../../contract/library";
import { searchFacetLimit } from "../../contract/search";
import { projectLabel, requestError } from "../language-core";
import { createLanguage, createTranslator } from "../language";
import { observeWorkspace } from "../workspace-changes";
import { chips, facetOptions, navigateFacets, positionFilters } from "./filter-controls";
import { currentPreset, datePresets, dayBoundary, localDate, presetNames, recentDays } from "./search-dates";
import { hasFilters, selectedProjects } from "./search-qualifiers";
import "./filters.css";

type Props={
  api:Pick<Client,"searchTags">;changes:EventTarget;projects:Project[];series?:string;
  filter:Filter;update:(patch:Filter,clear?:boolean)=>void;focus:()=>void;
};
const icons={trash:Trash2,favorite:Star,series:Repeat2,date:CalendarDays,project:Folder,tag:Tag};

export function FilterChips(props:Pick<Props,"filter"|"projects"|"update"|"focus">) {
  const t=createTranslator(),language=createLanguage();
  const items=createMemo(()=>{language();return chips(props.filter,props.projects);});
  return <Show when={items().length}><div class="active-filters" role="group" aria-label={t("適用中の条件")}>
    <div class="filter-chips">
      <For each={items()} keyed={item=>item.key}>{item=>{
        const title=()=>t("{0} の絞り込みを解除",item().label);
        const Icon=untrack(()=>icons[item().kind]);
        return <button class="filter-tag" aria-description={title()} aria-label={items().length===1 ? t("絞り込みを解除") : title()}
          onClick={()=>{props.update(item().remove);props.focus();}}><Icon/><bdi class="truncate">{item().label}</bdi><X/></button>;
      }}</For>
    </div>
    <Show when={items().length>1}><button class="clear-filters" aria-label={t("絞り込みを解除")}
      onClick={()=>{props.update({query:props.filter.query},true);props.focus();}}><ListX/></button></Show>
  </div></Show>;
}

export function SearchFilters(props:Props) {
  const t=createTranslator();
  const [open,setOpen]=createSignal(false);
  let trigger!:HTMLButtonElement,panel!:HTMLDivElement;
  createEffect(open,visible=>{if (visible) return positionFilters(trigger,panel);});
  function close() {panel.hidePopover();props.focus();}
  const active=()=>hasFilters(props.filter);
  const preset=()=>currentPreset(props.filter);
  const invalid=()=>props.filter.from!=null && props.filter.until!=null && props.filter.from>=props.filter.until;
  return <>
    <button class="icon filter-trigger" ref={trigger} popovertarget="meeting-filters" data-active={String(active())}
      aria-label={t("絞り込み")} aria-controls="meeting-filters" aria-expanded={open() ? "true" : "false"}><SlidersHorizontal/></button>
    <div id="meeting-filters" popover="auto" role="group" aria-label={t("会議を絞り込む")} ref={panel}
      onToggle={event=>setOpen(event.newState==="open")} onKeyDown={event=>{
        if (event.key!=="Escape" || event.isComposing || event.keyCode===229) return;
        event.preventDefault();event.stopPropagation();close();
      }}>
      <Show when={open()}>
        <div class="filter-header"><strong>{t("会議を絞り込む")}</strong>
          <button disabled={!active()} onClick={()=>props.update({query:props.filter.query},true)}>{t("すべて解除")}</button>
          <button class="icon" aria-label={t("閉じる")} onClick={close}><X/></button>
        </div>
        <div class="filter-categories">
          <button aria-pressed={!props.filter.trash && !props.filter.favorite ? "true" : "false"} onClick={()=>props.update({trash:false,favorite:false})}><List/>{t("すべて")}</button>
          <button aria-pressed={props.filter.favorite ? "true" : "false"} onClick={()=>props.update({trash:false,favorite:true})}><Star/>{t("お気に入り")}</button>
          <button aria-pressed={props.filter.trash ? "true" : "false"} onClick={()=>props.update({trash:true,favorite:false})}><Trash2/>{t("ゴミ箱")}</button>
        </div>
        <Show when={props.filter.series || props.series}><label class="filter-series">
          <input type="checkbox" checked={!!props.filter.series} onChange={event=>props.update({series:event.currentTarget.checked ? props.series : undefined})}/>
          {t("同じ定期予定のみ")}</label></Show>
        <div class="filter-dates" role="group" aria-label={t("期間指定")}>
          <div class="date-presets"><CalendarDays/>
            <For each={datePresets}>{days=><button aria-pressed={preset()===days ? "true" : "false"}
              onClick={()=>props.update(preset()===days ? {from:undefined,until:undefined} : recentDays(days))}>{t(presetNames[days])}</button>}</For>
          </div>
          <div class="date-fields">
            <label>{t("開始日")}<input type="date" value={localDate(props.filter.from)} aria-invalid={invalid() ? "true" : "false"}
              onChange={event=>props.update({from:dayBoundary(event.currentTarget.value)})}/></label>
            <label>{t("終了日")}<input type="date" value={localDate(props.filter.until==null ? undefined : props.filter.until-1)} aria-invalid={invalid() ? "true" : "false"}
              onChange={event=>props.update({until:dayBoundary(event.currentTarget.value,true)})}/></label>
          </div>
          <Show when={invalid()}><p role="alert">{t("終了日は開始日以降にしてください。")}</p></Show>
        </div>
        <FacetPicker {...props}/>
        <div class="filter-footer"><span>{t("同じ種類の条件は、いずれかに一致する会議を表示します。")}</span>
          <button onClick={close}>{t("完了")}</button></div>
      </Show>
    </div>
  </>;
}

function FacetPicker(props:Props) {
  const t=createTranslator();
  const [byTag,choose]=createSignal(untrack(()=>!!props.filter.tags?.length && !selectedProjects(props.filter).length));
  const [query,search]=createSignal("");
  const [page,display]=createSignal<SearchPage<string>>();
  const [error,fail]=createSignal("");
  const [revision,refresh]=createSignal(0);
  onCleanup(observeWorkspace(props.changes,({kind})=>{
    if (byTag() && (kind==="meeting" || kind==="meetings")) refresh(value=>value+1);
  }));
  const trash=createMemo(()=>props.filter.trash);
  createEffect(()=>[byTag(),query(),trash(),revision()] as const,([tags,query,trash])=>{
    display(undefined);fail("");
    if (!tags) return;
    let active=true;
    const timer=setTimeout(()=>{
      void props.api.searchTags({query,trash}).then(result=>{if (active) display(result);},reason=>{if (active) fail(requestError(reason));});
    },query ? 120 : 0);
    return ()=>{active=false;clearTimeout(timer);};
  });
  const options=createMemo(()=>facetOptions(props.filter,props.projects,byTag(),query(),page()));
  const prompt=()=>t(byTag() ? "タグを検索" : "プロジェクトを検索");
  return <div class="facet-picker" onKeyDown={event=>navigateFacets(event,event.isComposing)}>
    <div class="facet-switch">
      <button aria-pressed={!byTag() ? "true" : "false"} onClick={()=>{choose(false);search("");}}>
        <Folder/>{t("プロジェクト")}<Show when={options().ids.length}>{n=><span>{n()}</span>}</Show></button>
      <button aria-pressed={byTag() ? "true" : "false"} onClick={()=>{choose(true);search("");}}>
        <Tag/>{t("タグ")}<Show when={options().tags.length}>{n=><span>{n()}</span>}</Show></button>
    </div>
    <label class="facet-query"><Search/><input type="search" aria-label={prompt()} placeholder={prompt()} maxlength={120}
      value={query()} onInput={event=>search(event.currentTarget.value)}/></label>
    <div class="facet-options" aria-busy={!options().choices && !error() ? "true" : "false"}>
      <For each={options().choices} keyed={item=>item.id}>{item=>{
        const checked=()=>options().checked(item().id);
        const label=()=>byTag() ? item().name : projectLabel(item().name);
        return <button aria-description={label()} aria-pressed={checked() ? "true" : "false"} disabled={!checked() && options().full}
          onClick={()=>{const patch=options().toggle(item().id);if (patch) props.update(patch);}}>
          {byTag() ? <Tag/> : <Folder/>}<bdi class="truncate">{label()}</bdi><Show when={checked()}><Check/></Show></button>;
      }}</For>
      <Show when={error()} fallback={!options().choices ? <p role="status">{t("検索中…")}</p> :
        !options().choices?.length ? <p role="status">{t(byTag() ? "該当するタグがありません。" : "一致するプロジェクトはありません。")}</p> :
        byTag() && page()?.more && <p>{t("続きはタグ名で絞り込めます。")}</p>}><p role="alert">{error()}</p></Show>
    </div>
    <Show when={options().full}><p role="status">{t("各条件は{0}件まで選べます。",searchFacetLimit)}</p></Show>
  </div>;
}
