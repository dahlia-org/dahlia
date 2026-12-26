import { useRef, useState } from "react";
import { EyeOff, RefreshCw, Search } from "lucide-react";
import { isGateway } from "../../contract/gateway";
import { setModelsVisible, modelID, toggleVisibility, type ModelOption, type ModelVisibility } from "../../contract/model-visibility";
import { language, translate } from "../language";
import { searchModels } from "../model-search";
import { modelDisplayName } from "../model-name";
import { useModelStars } from "../HarnessTabs";
import { modelDetail } from "../reasoning";
import "./model-visibility.css";

type Props = {
  catalog:ModelOption[]; visibility:ModelVisibility; disabled:boolean; loading:boolean;
  update:(visibility:ModelVisibility)=>void; refresh:()=>void;
};

export function ModelVisibilitySettings({catalog,visibility,disabled,loading,update,refresh}:Props) {
  const {star,error}=useModelStars();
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
  const locked = (item:ModelOption)=>!item.hidden && counts.get(item.provider)===1 && isGateway(item.provider);
  function start() {
    show(40);
    list.current!.scrollTop=0;
  }
  return <fieldset className="model-visibility" disabled={disabled} data-setting="agents.modelVisibility">
    <div className="visibility-heading">
      <h3>{language()==="ja" ? "モデル" : "Models"}</h3>
      <button type="button" className="quiet" aria-label={translate("一覧を再取得")} disabled={loading} onClick={refresh}><RefreshCw aria-hidden/></button>
    </div>
    <div className="visibility-actions">
      <label className="visibility-search"><Search aria-hidden="true"/><input type="search" aria-label={translate("モデルを検索")}
        placeholder={translate("モデルを検索")} value={query} onChange={event=>{search(event.target.value);start();}}
        onKeyDown={event=>{
          if (event.nativeEvent.isComposing) return;
          if (event.key==="Enter") event.preventDefault();
          if (event.key==="Escape" && query) { event.preventDefault();event.stopPropagation();search("");start(); }
        }}/></label>
      <small aria-live="polite">{loading ? translate("読み込み中…") : translate("検索結果：{0} 件",matches.length)}</small>
      <button type="button" className="quiet" disabled={loading || !matches.some(item=>item.hidden)}
        onClick={()=>update(setModelsVisible(visibility,group,matches,true))}>{translate("すべてオン")}</button>
      <button type="button" className="quiet" disabled={loading || !matches.some(item=>!item.hidden && !locked(item))}
        onClick={()=>update(setModelsVisible(visibility,group,matches,false))}>{translate("すべてオフ")}</button>
    </div>
    {(providers.length>1 || hiddenOnly) && <div className="visibility-filters">
      <select aria-label={translate("モデルプロバイダー")} value={scope} onChange={event=>{select(event.target.value);start();}}>
        <option value="">{translate("すべてのプロバイダー")}</option>
        {providers.map(name=><option value={name} key={name}>{name}</option>)}
      </select>
      <button className="quiet" type="button" aria-pressed={hiddenOnly} onClick={()=>{filter(!hiddenOnly);start();}}>
        <EyeOff aria-hidden="true"/>{translate("非表示のみ")}
      </button>
    </div>}
    {error}
    <div className="visibility-models" ref={list}>
      {matches.slice(0,limit).map(item=>{
        const required=locked(item);
        const name=modelDisplayName(item);
        const detail=modelDetail(item,name);
        return <div key={modelID(item)} className="model-row">{star(item,loading)}<label className="visibility-option">
          <span><bdi>{name}</bdi>{detail && <small><bdi>{detail}</bdi></small>}</span>
          <input type="checkbox" role="switch" aria-description={[item.workspace,required && translate("この接続では1件以上のモデルを表示します。")].filter(Boolean).join(" ") || undefined} checked={!item.hidden} disabled={loading || required} onChange={()=>update(toggleVisibility(visibility,group,item))}/>
        </label></div>;
      })}
      {!!catalog.length && !matches.length && <p>{translate("一致するモデルがありません。")}</p>}
      {limit<matches.length && <button type="button" className="quiet" onClick={()=>show(limit+40)}>{translate("さらに表示")}</button>}
    </div>
  </fieldset>;
}
