import { ChevronDown, ChevronRight, RefreshCw } from "@lucide/solid";
import { createMemo, createSignal, For, onCleanup, Show } from "solid-js";
import { calendarLimits, type CalendarChoice } from "../../contract/calendar-selection";
import { calendarName } from "../calendar/coverage";
import { createLanguage, createTranslator } from "../language";
import { latestRequest } from "../workspace-changes";
import "./calendar-selection.css";

type Props = {load:()=>Promise<CalendarChoice[]>} & (
  | {provider:"mac";selected:string[]|null;change:(ids:string[]|null)=>void}
  | {provider:"google";selected:string[];change:(ids:string[])=>void}
);

export function CalendarSelection(props:Props) {
  const t=createTranslator(),language=createLanguage();
  const [options,setOptions]=createSignal<CalendarChoice[]>();
  const [expanded,expand]=createSignal(false);
  const [failed,fail]=createSignal(false);
  const request=latestRequest();
  onCleanup(request.cancel);
  const limit=calendarLimits[props.provider];
  const ids=createMemo(()=>new Set(props.selected));
  const available=createMemo(()=>options()?.filter(item=>ids().has(item.id)).map(item=>item.id).sort() ?? []);
  const missing=()=>ids().size-available().length;
  const name=()=>{language();return calendarName(props.provider);};
  const summary=()=>props.selected===null ? t("すべての予定表") : ids().size===1 && props.provider==="google" && ids().has("primary")
    ? t("メイン カレンダー") : t("{0} 件を選択中",ids().size);
  function toggle(id:string) {
    const next=new Set(ids());
    if (!next.delete(id)) next.add(id);
    if (next.size && next.size<=limit) props.change([...next].sort());
  }
  function refresh() {
    fail(false);setOptions(undefined);
    void request.run(props.load,setOptions,()=>fail(true));
  }
  function disclose() {
    if (!expanded() && !options()) refresh();
    expand(!expanded());
  }
  return <div class="calendar-picker" data-provider={props.provider} role="group" aria-label={name()}>
    <div class="calendar-picker-header">
      <button type="button" aria-expanded={expanded() ? "true":"false"} onClick={disclose}>
        {expanded() ? <ChevronDown/> : <ChevronRight/>}<span>{name()}<small>{summary()}</small></span>
        {!expanded() && <strong>{t("予定表を選ぶ")}</strong>}
      </button>
      <Show when={expanded()}><button type="button" class="icon" aria-label={t("再読込")} disabled={!options() && !failed()} onClick={refresh}><RefreshCw/></button></Show>
    </div>
    <Show when={expanded()}><div class="calendar-picker-body" aria-busy={!options() && !failed() ? "true":"false"}>
      <Show when={options()} fallback={failed() ? <small role="alert">{t("予定表を取得できません。接続とアクセス権を確認してください。")}</small> :
        <small role="status">{t("読み込み中…")}</small>}>
        <small>{props.selected===null ? t("個別に選ぶと、選んだ予定表だけを使います。") : t("選択した予定表だけを使います。最大 {0} 件です。",limit)}</small>
        <Show when={missing()>0}><div class="calendar-unavailable">
          <small>{t("選択した予定表のうち {0} 件が見つかりません。",missing())}</small>
          <Show when={available().length>0}><button type="button" onClick={()=>props.change(available())}>{t("見つからない予定表を外す")}</button></Show>
        </div></Show>
        <div class="calendar-choices"><For each={options()} fallback={<small>{t("予定表が見つかりません。")}</small>}>{item=>
          <label>
            <input type="checkbox" checked={ids().has(item.id)} disabled={ids().has(item.id) ? ids().size===1 : ids().size>=limit} onChange={()=>toggle(item.id)}/>
            <span><bdi>{props.provider==="google" && item.id==="primary" ? t("メイン カレンダー") : item.title}</bdi>
              {item.account && <small dir="auto">{item.account}</small>}</span>
            {item.primary && <small>{t("標準")}</small>}
          </label>}
        </For></div>
        <Show when={props.provider==="mac" && props.selected!==null}>
          <button type="button" onClick={()=>props.provider==="mac" && props.change(null)}>{t("すべての予定表に戻す")}</button>
        </Show>
        <Show when={props.provider==="google" && missing()>0 && !available().length}>
          <button type="button" onClick={()=>props.change(["primary"])}>{t("メイン カレンダーに戻す")}</button>
        </Show>
      </Show>
    </div></Show>
  </div>;
}
