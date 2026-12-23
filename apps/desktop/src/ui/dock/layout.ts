import type { Place } from "../navigation";

export const dockWidth={minimum:320,preferred:380,maximum:520};
const minimumPage=400;
export type DockKind="chat" | "agent";

export function dockKind(place:Place,tab:string):DockKind | undefined {
  if (place.page==="ai") return place.agent && (!place.section || place.section==="chat" || place.section==="view" || place.section==="views") ? "agent" : undefined;
  return place.page==="meeting" && tab==="chat" ? undefined : "chat";
}

export function clampDockWidth(width:number,maximum=dockWidth.maximum) {
  return Math.max(dockWidth.minimum,Math.min(maximum,Number.isFinite(width) ? Math.round(width) : dockWidth.preferred));
}

export function dockLayout(available:number,requested:number) {
  const maximum=Math.min(dockWidth.maximum,Math.floor(available)-minimumPage);
  if (maximum<dockWidth.minimum) return {overlay:true,width:Math.min(available,clampDockWidth(requested)),maximum:dockWidth.maximum};
  return {overlay:false,width:clampDockWidth(requested,maximum),maximum};
}

export function readDockWidth(kind:DockKind) {
  try {return clampDockWidth(Number(localStorage.getItem(`${kind}-dock-width`) ?? dockWidth.preferred));}
  catch {return dockWidth.preferred;}
}

export function storeDockWidth(kind:DockKind,width:number) {
  try {localStorage.setItem(`${kind}-dock-width`,String(width));} catch {}
}
