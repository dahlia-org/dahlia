import { useMemo, useState, useSyncExternalStore } from "react";
import { Star } from "lucide-react";
import type { Harness } from "../contract/pi-launch";
import { harnessName, type Model } from "../contract/provider";
import { modelID } from "../contract/model-visibility";
import { modelName } from "./reasoning";
import { translate } from "./language";
import "./harness-tabs.css";

export function HarnessIcon({name}:{name:Harness}) {
  return <i aria-hidden className="harness-icon" data-name={name}/>;
}

const key="dahlia.starredModels";
const changes=new EventTarget();
function subscribe(refresh:()=>void) {
  changes.addEventListener("change",refresh);
  window.addEventListener("storage",refresh);
  return ()=>{
    changes.removeEventListener("change",refresh);
    window.removeEventListener("storage",refresh);
  };
}
function snapshot() {
  try { return localStorage.getItem(key); } catch { return null; }
}
function parse(raw:string|null) {
  try {
    const ids:unknown=JSON.parse(raw ?? "[]");
    if (Array.isArray(ids) && ids.every(id=>typeof id==="string")) return new Set<string>(ids);
  } catch {}
  return new Set<string>();
}

export function useModelStars() {
  const raw=useSyncExternalStore(subscribe,snapshot);
  const ids=useMemo(()=>parse(raw),[raw]);
  const [failed,fail]=useState(false);
  function star(item:Model,disabled=false) {
    const id=modelID(item);
    const checked=ids.has(id);
    function toggle() {
      const next=parse(snapshot());
      if (checked) next.delete(id);
      else next.add(id);
      try {
        localStorage.setItem(key,JSON.stringify([...next]));
        changes.dispatchEvent(new Event("change"));
        fail(false);
      } catch { fail(true); }
    }
    return <button type="button" className="quiet model-star" disabled={disabled} aria-pressed={checked} onClick={toggle}
      aria-label={translate(checked ? "お気に入りから外す" : "お気に入りに追加")+" · "+modelName(item)}>
      <Star aria-hidden fill={checked ? "currentColor" : "none"}/>
    </button>;
  }
  return {star,ids,error:failed && <p role="alert">{translate("お気に入りを保存できませんでした。")}</p>};
}

export function useHarnessTabs<T extends Model>(models:T[],current:Model|undefined,reset:()=>void) {
  const {star,ids,error}=useModelStars();
  const favorites=models.filter(item=>ids.has(modelID(item)));
  const groups=[...new Set(models.map(harnessName))];
  const [selected,select]=useState<Harness|"favorites">();
  if (!selected && groups.length) select(favorites.length ? "favorites" : current ? harnessName(current) : groups[0]);
  const active=selected==="favorites" || selected && groups.includes(selected) ? selected : groups[0];
  const tabs=!!groups.length && <div className="harness-tabs" role="group" aria-label={translate("プロバイダー")}>
    {(["favorites",...groups] as const).map(name=><button type="button" key={name} className="quiet"
      aria-label={name==="favorites" ? translate("お気に入り") : name}
      aria-pressed={active===name} onClick={()=>{select(name);reset();}}>
      {name==="favorites" ? <Star aria-hidden fill="currentColor" className="harness-icon"/> : <HarnessIcon name={name}/>}
    </button>)}
  </div>;
  const starred=active==="favorites";
  return {tabs,star,error,starred,models:starred ? favorites : models.filter(item=>harnessName(item)===active)};
}
