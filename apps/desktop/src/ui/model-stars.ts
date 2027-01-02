import type { Model } from "../contract/provider";
import { modelID } from "../contract/model-visibility";
import { sameModel } from "../contract/generation-models";

const key="dahlia.starredModels";
const changes=new EventTarget();
export function subscribeStars(refresh:()=>void) {
  changes.addEventListener("change",refresh);
  window.addEventListener("storage",refresh);
  return ()=>{
    changes.removeEventListener("change",refresh);
    window.removeEventListener("storage",refresh);
  };
}
export function starSnapshot() {
  try { return localStorage.getItem(key); } catch { return null; }
}
export function parseStars(raw:string|null) {
  try {
    const ids:unknown=JSON.parse(raw ?? "[]");
    if (Array.isArray(ids) && ids.every(id=>typeof id==="string")) return new Set<string>(ids);
  } catch {}
  return new Set<string>();
}

export function setStar(id:string,checked:boolean) {
  const next=parseStars(starSnapshot());
  if (checked) next.add(id);
  else next.delete(id);
  localStorage.setItem(key,JSON.stringify([...next]));
  changes.dispatchEvent(new Event("change"));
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
