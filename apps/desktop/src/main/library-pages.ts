import type { LibraryResults } from "../contract/library";
import { libraryUpdate, type LibraryPageRequests, type LibrarySlot } from "../contract/library-page";
import type { Handlers } from "../contract/request";
import type { WorkspaceChange } from "../contract/workspace";
import { notifyObserver } from "./notify-observer";
import type { Store } from "../storage/store";

type Page = {
  token:string;
  version:number;
  dirty:boolean;
  reminder?:ReturnType<typeof setTimeout>;
  searching:boolean;
  result?:LibraryResults;
  active?:AbortController;
};

// The main window has at most two simultaneous readers, the sidebar and the search dialog.
export function libraryPages(store:Pick<Store,"library"|"preferences">, notify:(token:string)=>void) {
  const pages = new Map<LibrarySlot,Page>();
  function cancel(page:Page) {
    clearTimeout(page.reminder);
    page.reminder = undefined;
    page.active?.abort();
  }

  function invalidate(kind:WorkspaceChange["kind"]) {
    const all = kind==="meeting" || kind==="meetings" || kind==="projects" || kind==="recordings";
    if (!all && kind!=="content" && kind!=="canvas" && kind!=="ranking" && kind!=="preferences") return;
    for (const page of pages.values()) {
      if (page.reminder || !(all || page.searching)) continue;
      page.dirty = true;
      // A read acknowledges delivery. Retry once without polling SQLite or blocking the writer.
      const send = () => notifyObserver("Library page",()=>notify(page.token));
      page.reminder = setTimeout(()=>{
        page.reminder = undefined;
        send();
      },1000);
      send();
    }
  }

  const requests:Handlers<LibraryPageRequests> = {
    async readLibraryPage({slot,token,filter,version}) {
      if ((slot!=="directory" && slot!=="search") || typeof token!=="string" || !token ||
          !Number.isSafeInteger(version) || version<0) throw new Error("検索条件を確認してください。");
      let page = pages.get(slot);
      if (!page || page.token!==token) {
        if (page) cancel(page);
        page = {token, version:0, dirty:true, searching:!!filter.query};
        pages.set(slot,page);
      }
      if (page.result && !page.dirty && page.version===version) return null;
      cancel(page);
      const controller = new AbortController();
      page.active = controller;
      // An edit while searchInteractive yields must leave this reader dirty.
      page.dirty = false;
      try {
        const {imageOffset,projectOffset,...terms} = filter;
        const settings = terms.query && store.preferences.read();
        const result = await store.library.searchInteractive(terms, settings && settings.customRanking ? settings.searchWeights : undefined,
          controller.signal, slot==="search" ? {imageOffset,projectOffset} : undefined);
        controller.signal.throwIfAborted();
        const change = libraryUpdate(version===page.version ? page.result : undefined, result, page.version);
        page.result = result;
        if (change) page.version = change.version;
        return change;
      } catch (reason) {
        if (!controller.signal.aborted) page.dirty = true;
        throw reason;
      } finally {
        if (page.active===controller) page.active = undefined;
      }
    },
    releaseLibraryPage({slot,token}) {
      const page = pages.get(slot);
      if (page && page.token===token) {
        cancel(page);
        pages.delete(slot);
      }
    },
  };
  function close() {
    for (const page of pages.values()) cancel(page);
    pages.clear();
  }
  return {requests, invalidate, close};
}
