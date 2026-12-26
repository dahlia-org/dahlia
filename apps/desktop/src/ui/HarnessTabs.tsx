import { useMemo, useState, useSyncExternalStore } from "react";
import { Star } from "lucide-react";
import type { Harness } from "../contract/pi-launch";
import type { Model } from "../contract/provider";
import { modelID } from "../contract/model-visibility";
import { sameModel } from "../contract/generation-models";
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
  function star(item:Model,disabled=false,onAdded?:()=>void) {
    const id=modelID(item);
    const checked=ids.has(id);
    function toggle() {
      const next=parse(snapshot());
      if (checked) next.delete(id);
      else next.add(id);
      try {
        localStorage.setItem(key,JSON.stringify([...next]));
        changes.dispatchEvent(new Event("change"));
        if (!checked) onAdded?.();
        fail(false);
      } catch { fail(true); }
    }
    const label=translate(checked ? "お気に入りから外す" : "お気に入りに追加");
    return <button type="button" className="quiet model-star" disabled={disabled} aria-pressed={checked} onClick={toggle}
      aria-label={label+" · "+modelName(item)}>
      <Star aria-hidden fill={checked ? "currentColor" : "none"}/>
    </button>;
  }
  return {star,ids,error:failed && <p role="alert">{translate("お気に入りを保存できませんでした。")}</p>};
}

export function favoriteModels<T extends Model>(models:T[],ids:ReadonlySet<string>,only:boolean,current?:Model) {
  const favorites:T[]=[],others:T[]=[];
  for (const item of models) (ids.has(modelID(item)) ? favorites : others).push(item);
  const count=favorites.length;
  if (!only) return {models:favorites.concat(others),count};
  const selected=current && others.find(item=>sameModel(item,current));
  if (selected) favorites.unshift(selected);
  return {models:favorites,count};
}

export function useModelFilter<T extends Model>(models:T[],reset:()=>void) {
  const {star,ids,error}=useModelStars();
  const [starred,setStarred]=useState(false);
  const ordered=favoriteModels(models,ids,starred);
  const filter=<button type="button" className="quiet favorite-filter" aria-label={translate("お気に入り")}
    aria-description={translate(starred ? "すべてのモデルを表示" : "お気に入りだけを表示")}
    aria-pressed={starred} onClick={()=>{setStarred(!starred);reset();}}>
    <Star aria-hidden fill={starred ? "currentColor" : "none"}/>
  </button>;
  return {filter,star:(item:Model)=>star(item,false,reset),error,starred,...ordered};
}
