import { useLayoutEffect, useRef, useState } from "react";
import { CalendarDays, List, SlidersHorizontal, Star, Trash2, X } from "lucide-react";
import type { Client, State } from "../../contract/api";
import type { Filter } from "../../contract/library";
import { translate } from "../language";
import { FacetPicker } from "./FacetPicker";
import { currentPreset, datePresets, dayBoundary, localDate, presetNames, recentDays } from "./search-dates";
import { hasFilters } from "./search-qualifiers";

type Props = {api: Client; state?: State; filter: Filter; update: (patch: Filter, clear?: boolean) => void; focus: () => void};

function DateRange({filter, update}: Pick<Props, "filter" | "update">) {
  const preset = currentPreset(filter);
  const {from, until} = filter;
  const invalid = from != null && until != null && from >= until;
  return <div className="filter-dates" role="group" aria-label={translate("期間指定")}>
    <div className="date-presets">
      <CalendarDays aria-hidden/>
      {datePresets.map(days => <button type="button" key={days} aria-pressed={days === preset}
        onClick={() => update(days === preset ? {from: undefined, until: undefined} : recentDays(days))}>
        {translate(presetNames[days])}</button>)}
    </div>
    <div className="date-fields">
      <label>{translate("開始日")}<input type="date" value={localDate(from)} aria-invalid={invalid}
        onChange={event => update({from: dayBoundary(event.target.value)})}/></label>
      <label>{translate("終了日")}<input type="date" value={localDate(until == null ? undefined : until - 1)} aria-invalid={invalid}
        onChange={event => update({until: dayBoundary(event.target.value, true)})}/></label>
    </div>
    {invalid && <p role="alert">{translate("終了日は開始日以降にしてください。")}</p>}
  </div>;
}

const categories = [
  {key: "all", label: "すべて", Icon: List}, {key: "favorite", label: "お気に入り", Icon: Star}, {key: "trash", label: "ゴミ箱", Icon: Trash2},
] as const;

export function SearchFilters({api, state, filter, update, focus}: Props) {
  const [open, setOpen] = useState(false);
  const trigger = useRef<HTMLButtonElement>(null);
  const panel = useRef<HTMLDivElement>(null);
  const category = filter.trash ? "trash" : filter.favorite ? "favorite" : "all";
  const series = state?.metadata?.event?.series;
  const active = hasFilters(filter);
  useLayoutEffect(() => {
    const element = panel.current, button = trigger.current;
    if (!open || !element || !button) return;
    function position() {
      const anchor = button!.getBoundingClientRect();
      const left = Math.min(anchor.right - element!.offsetWidth, innerWidth - element!.offsetWidth - 12);
      element!.style.left = `${Math.max(12, left)}px`;
      element!.style.top = `${Math.max(32, Math.min(anchor.bottom+10, innerHeight - element!.offsetHeight - 12))}px`;
    }
    position();
    element.querySelector<HTMLButtonElement>(".filter-categories [aria-pressed=true]")?.focus({preventScroll: true});
    const observer = new ResizeObserver(position);
    observer.observe(element);
    window.addEventListener("resize", position);
    return () => { observer.disconnect(); window.removeEventListener("resize", position); };
  }, [open]);
  function close() {
    panel.current?.hidePopover();
    focus();
  }
  return <>
    <button type="button" className="icon filter-trigger" ref={trigger} popoverTarget="meeting-filters" data-active={active} aria-label={translate("絞り込み")} aria-controls="meeting-filters" aria-expanded={open}>
      <SlidersHorizontal aria-hidden/></button>
    <div id="meeting-filters" popover="auto" role="group" aria-label={translate("会議を絞り込む")} ref={panel}
      onToggle={event => setOpen(event.newState === "open")} onKeyDown={event => {
        if (event.key !== "Escape" || event.nativeEvent.isComposing || event.keyCode === 229) return;
        event.preventDefault();
        event.stopPropagation();
        close();
      }}>
      {open && <>
        <div className="filter-header"><strong>{translate("会議を絞り込む")}</strong>
          <button type="button" disabled={!active} onClick={() => update({query: filter.query}, true)}>{translate("すべて解除")}</button>
          <button type="button" className="icon" aria-label={translate("閉じる")} onClick={close}><X aria-hidden/></button>
        </div>
        <div className="filter-categories">
          {categories.map(({key, label, Icon}) => <button type="button" key={key} aria-pressed={category === key}
            onClick={() => update({favorite: key === "favorite", trash: key === "trash"})}><Icon aria-hidden/>{translate(label)}</button>)}
        </div>
        {(filter.series || series) && <label className="filter-series"><input type="checkbox" checked={!!filter.series}
          onChange={event => update({series: event.target.checked ? series : undefined})}/>{translate("同じ定期予定のみ")}</label>}
        <DateRange filter={filter} update={update}/>
        <FacetPicker api={api} projects={state?.projects ?? []} revision={state?.libraryRevision} filter={filter} update={update}/>
        <div className="filter-footer"><span>{translate("同じ種類の条件は、いずれかに一致する会議を表示します。")}</span>
          <button type="button" onClick={close}>{translate("完了")}</button></div>
      </>}
    </div>
  </>;
}
