import { BrowserView, BrowserWindow, Screen, Utils } from "electrobun/bun";
import type { CanvasAPI } from "../contract/api";
import type { Appearance } from "../contract/appearance";
import { canvasLink } from "../contract/canvas-link";
import type { Handlers } from "../contract/request";
import type { ViewRequests } from "../contract/agent-views";
import type { Store } from "../storage/store";
import { revealWindow } from "./reveal-window";

export function canvasWindows(store:Pick<Store,"documents"|"library"|"meetingTitle">, appearance:()=>Appearance, openViewLink:Handlers<ViewRequests>["openViewLink"]) {
  const windows = new Map<string,{view:BrowserWindow;refresh:()=>void}>();
  function titleFor(id:string) {
    const title = store.meetingTitle(id);
    if (title===undefined || store.library.metadata(id).trashed) throw new Error("会議が見つかりません。");
    return title.trim() ? `Dahlia Canvas – ${title.trim()}` : "Dahlia Canvas";
  }
  function copy(id:string) {
    titleFor(id);
    Utils.clipboardWriteText(canvasLink(id));
  }
  function show(id:string) {
    let title = titleFor(id);
    const existing = windows.get(id);
    if (existing) return revealWindow(existing.view);
    const key = {id,kind:"canvas"} as const;
    let version = store.documents.current(key);
    const rpc = BrowserView.defineRPC<CanvasAPI>({handlers:{requests:{
      appearance, openViewLink, copyCanvasLink:()=>copy(id),
      source:()=>{
        const title = titleFor(id);
        const page = store.documents.read(key);
        return {title,body:page.current ? page.body : null};
      },
    }}});
    const area=Screen.getPrimaryDisplay().workArea;
    const frame=area.width && area.height ? {x:area.x+Math.round(area.width*.05),y:area.y+Math.round(area.height*.05),
      width:Math.round(area.width*.9),height:Math.round(area.height*.9)} : {x:100,y:100,width:900,height:640};
    const view = new BrowserWindow({title,titleBarStyle:"hiddenInset",frame,
      url:"views://main/canvas.html",navigationRules:JSON.stringify(["^*","views://main/canvas.html","views://main/canvas/*"]),rpc});
    windows.set(id,{view,refresh:()=>{
      let nextTitle:string;
      try { nextTitle=titleFor(id); } catch { return view.close(); }
      const next = store.documents.current(key);
      if (next!==version || nextTitle!==title) {
        if (nextTitle!==title) view.setTitle(nextTitle);
        rpc.send.refresh({});
        version = next;
        title = nextTitle;
      }
    }});
    view.on("close",()=>windows.delete(id));
  }
  return {show,copy,changed:(id:string)=>{
    try { windows.get(id)?.refresh(); } catch { console.warn("Canvas refresh unavailable"); }
  },close:()=>{ for (const item of windows.values()) item.view.close(); }};
}
