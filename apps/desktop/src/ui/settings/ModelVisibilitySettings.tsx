import { useRef, useState } from "react";
import { ChevronRight, EyeOff, RefreshCw, RotateCcw, Search } from "lucide-react";
import { isGateway } from "../../contract/gateway";
import { modelID, toggleVisibility, type ModelOption, type ModelVisibility } from "../../contract/model-visibility";
import { translate } from "../language";
import { searchModels } from "../model-search";
import { modelDisplayName } from "../model-name";
import { modelName } from "../reasoning";
import "./model-visibility.css";

type Props = {
  catalog:ModelOption[]; visibility:ModelVisibility; disabled:boolean;
  update:(visibility:ModelVisibility)=>void; refresh:()=>void;
};

export function ModelVisibilitySettings(props:Props) {
  const [open,expand] = useState(false);
  const {catalog,disabled} = props;
  const count = catalog.filter(item=>!item.hidden).length;
  return <div className="model-visibility" data-setting="agents.modelVisibility">
    <button type="button" className="quiet visibility-heading" aria-expanded={open} disabled={disabled} onClick={()=>expand(!open)}>
      <ChevronRight aria-hidden="true"/>{translate("モデルの表示設定")}
      <span>{translate("{0} / {1} 件を表示",count,catalog.length)}</span>
    </button>
    {open && <VisibilityEditor {...props}/>}
  </div>;
}

function VisibilityEditor({catalog,visibility,disabled,update,refresh}:Props) {
  const [query,search] = useState("");
  const [provider,select] = useState("");
  const [hiddenOnly,filter] = useState(false);
  const [limit,show] = useState(40);
  const list = useRef<HTMLDivElement>(null);
  const providers = [...new Set(catalog.map(item=>item.provider))].sort();
  const scope = providers.includes(provider) ? provider : "";
  const group = scope ? catalog.filter(item=>item.provider===scope) : catalog;
  const counts = new Map<string,number>();
  for (const item of group) if (!item.hidden) counts.set(item.provider,(counts.get(item.provider) ?? 0)+1);
  const matches = searchModels(hiddenOnly ? group.filter(item=>item.hidden) : group,query);
  const keep = Object.entries(visibility).filter(([key])=>scope && !key.startsWith(`${scope}/`));
  function start() {
    show(40);
    list.current!.scrollTop=0;
  }
  return <fieldset className="visibility-controls" disabled={disabled}>
    <small>{translate("非表示にしても、選択済みのモデルや接続は変わりません。変更は保存後に反映されます。")}</small>
    <div className="visibility-filters">
      <select aria-label={translate("モデルプロバイダー")} value={scope} onChange={event=>{select(event.target.value);start();}}>
        <option value="">{translate("すべてのプロバイダー")}</option>
        {providers.map(name=><option value={name} key={name}>{name}</option>)}
      </select>
      <button className="quiet" type="button" aria-pressed={hiddenOnly} onClick={()=>{filter(!hiddenOnly);start();}}>
        <EyeOff aria-hidden="true"/>{translate("非表示のみ")}
      </button>
    </div>
    <label className="visibility-search"><Search aria-hidden="true"/><input type="search" autoFocus aria-label={translate("モデルを検索")}
      placeholder={translate("モデル名またはプロバイダーで検索")} value={query} onChange={event=>{search(event.target.value);start();}}
      onKeyDown={event=>{
        if (event.nativeEvent.isComposing) return;
        if (event.key==="Enter") event.preventDefault();
        if (event.key==="Escape" && query) { event.preventDefault();event.stopPropagation();search("");start(); }
      }}/></label>
    <div className="visibility-models" ref={list}>
      {matches.slice(0,limit).map(item=>{
        const locked = !item.hidden && counts.get(item.provider)===1 && isGateway(item.provider);
        const name=modelDisplayName(item);
        return <label key={modelID(item)} className="visibility-option">
          <span><bdi>{name}</bdi><small><bdi>{name===item.model ? item.provider : modelName(item)}</bdi>{item.vision && translate(" · 画像対応")}
            {item.levels?.some(level=>level!=="off") && translate(" · 推論対応")}</small>
            {locked && <small>{translate("この接続では1件以上のモデルを表示します。")}</small>}
          </span>
          <input type="checkbox" role="switch" checked={!item.hidden} disabled={locked} onChange={()=>update(toggleVisibility(visibility,group,item))}/>
        </label>;
      })}
      {!matches.length && <p>{translate("一致するモデルがありません。")}</p>}
      {limit<matches.length && <button type="button" className="quiet" onClick={()=>show(limit+40)}>{translate("さらに表示")}</button>}
    </div>
    <div className="visibility-actions">
      <small aria-live="polite">{translate("検索結果：{0} 件",matches.length)}</small>
      <button type="button" className="quiet" onClick={refresh}><RefreshCw aria-hidden="true"/>{translate("一覧を再取得")}</button>
      <button type="button" className="quiet" disabled={keep.length===Object.keys(visibility).length} onClick={()=>update(Object.fromEntries(keep))}>
        <RotateCcw aria-hidden="true"/>{translate(scope ? "接続の表示を戻す" : "すべて既定に戻す")}
      </button>
    </div>
  </fieldset>;
}
