import { ChevronDown, ChevronRight, RefreshCw } from "lucide-react";
import { useState } from "react";
import { calendarLimits, type CalendarChoice } from "../../contract/calendar-selection";
import { calendarName } from "../calendar/coverage";
import { translate } from "../language";
import "./calendar-selection.css";

type Props = {load:()=>Promise<CalendarChoice[]>} & (
  | {provider:"mac";selected:string[]|null;change:(ids:string[]|null)=>void}
  | {provider:"google";selected:string[];change:(ids:string[])=>void}
);

function CalendarChoices({options,scope}:{options:CalendarChoice[];scope:Props}) {
  const {selected,provider,change}=scope;
  const limit=calendarLimits[provider];
  const ids=new Set(selected);
  const available=options.filter(item=>ids.has(item.id)).map(item=>item.id);
  const missing=ids.size-available.length;
  function toggle(id:string) {
    if (ids.has(id)) ids.delete(id); else ids.add(id);
    if (ids.size && ids.size<=limit) change([...ids].sort());
  }
  return <>
    <small>{selected===null ? translate("個別に選ぶと、選んだ予定表だけを使います。")
      : translate("選択した予定表だけを使います。最大 {0} 件です。",limit)}</small>
    {missing>0 && <div className="calendar-unavailable">
      <small>{translate("選択した予定表のうち {0} 件が見つかりません。",missing)}</small>
      {available.length>0 && <button type="button" onClick={()=>change(available.sort())}>{translate("見つからない予定表を外す")}</button>}
    </div>}
    {!options.length && <small>{translate("予定表が見つかりません。")}</small>}
    <div className="calendar-choices">{options.map(item=>{
      const checked=ids.has(item.id);
      const primary=provider==="google" && item.id==="primary";
      return <label key={item.id}>
        <input type="checkbox" checked={checked} disabled={checked ? ids.size===1 : ids.size>=limit} onChange={()=>toggle(item.id)}/>
        <span><bdi>{primary ? translate("メイン カレンダー") : item.title}</bdi>
          {item.account && <small dir="auto">{item.account}</small>}</span>
        {item.primary && <small>{translate("標準")}</small>}
      </label>;
    })}</div>
    {scope.provider==="mac" && selected!==null && <button type="button" onClick={()=>scope.change(null)}>{translate("すべての予定表に戻す")}</button>}
    {scope.provider==="google" && missing>0 && !available.length && <button type="button" onClick={()=>change(["primary"])}>{translate("メイン カレンダーに戻す")}</button>}
  </>;
}

export function CalendarSelection(scope:Props) {
  const [options,setOptions]=useState<CalendarChoice[]>();
  const [expanded,setExpanded]=useState(false);
  const [loading,setLoading]=useState(false);
  const [failed,setFailed]=useState(false);
  const {selected,provider}=scope;
  const name=calendarName(provider);
  const summary=selected===null ? translate("すべての予定表") : selected.length===1 && provider==="google" && selected[0]==="primary"
    ? translate("メイン カレンダー") : translate("{0} 件を選択中",selected.length);
  async function refresh() {
    setLoading(true);
    setFailed(false);
    try {setOptions(await scope.load());}
    catch {setOptions(undefined);setFailed(true);}
    finally {setLoading(false);}
  }
  function toggle() {
    if (!expanded && !options && !loading) void refresh();
    setExpanded(!expanded);
  }
  return <div className="calendar-picker" data-provider={provider} role="group" aria-label={name}>
    <div className="calendar-picker-header">
      <button type="button" aria-expanded={expanded} onClick={toggle}>
        {expanded ? <ChevronDown/> : <ChevronRight/>}<span>{name}<small>{summary}</small></span>
        {!expanded && <strong>{translate("予定表を選ぶ")}</strong>}
      </button>
      {expanded && <button type="button" className="icon" aria-label={translate("再読込")} disabled={loading} onClick={refresh}><RefreshCw/></button>}
    </div>
    {expanded && <div className="calendar-picker-body" aria-busy={loading}>
      {loading ? <small role="status">{translate("読み込み中…")}</small> : failed ? <small role="alert">{translate("予定表を取得できません。接続とアクセス権を確認してください。")}</small>
        : options && <CalendarChoices options={options} scope={scope}/>}
    </div>}
  </div>;
}
