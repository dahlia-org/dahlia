import type { LibraryResults } from "../../contract/library";
import { applyLibraryUpdate, type LibraryPageRequests, type LibrarySlot } from "../../contract/library-page";
import type { RequestClient } from "../../contract/request";
import type { SearchFilter } from "./sidebar-scopes";

export function subscribeLibraryPage(api:RequestClient<LibraryPageRequests>, changes:EventTarget, slot:LibrarySlot, filter:SearchFilter,
  display:(page:LibraryResults)=>void, fail:(reason:unknown)=>void) {
  const reader = {slot, token:crypto.randomUUID()};
  let page:LibraryResults|undefined;
  let version = 0;
  let closed = false;
  let pending = false;
  let again = false;

  function refresh() {
    if (closed) return;
    if (pending) { again = true; return; }
    pending = true;
    void api.readLibraryPage({...reader,filter,version}).then(update => {
      if (closed || !update) return;
      if (!("snapshot" in update)) {
        if (update.version<=version) return;
        if (update.base!==version) { version = 0; again = true; return; }
      }
      page = applyLibraryUpdate(page,update);
      version = update.version;
      display(page);
    }).catch(reason => {
      version = 0;
      if (!closed) fail(reason);
    }).finally(() => {
      pending = false;
      if (again) { again = false; refresh(); }
    });
  }

  // A lost final window notification has no subsequent sequence gap to detect.
  // WebKit can still report hidden when the user opens search behind another window.
  function checkVisible() { if (!document.hidden) refresh(); }
  const timer = setInterval(checkVisible, 30_000);
  changes.addEventListener("library:"+reader.token,refresh);
  document.addEventListener("visibilitychange",checkVisible);
  window.addEventListener("focus",refresh);
  refresh();
  // Manual retries can join a pending read. Change notifications must still queue a follow-up.
  return {refresh:()=>{if (!pending) refresh();}, close() {
    closed = true;
    clearInterval(timer);
    changes.removeEventListener("library:"+reader.token,refresh);
    document.removeEventListener("visibilitychange",checkVisible);
    window.removeEventListener("focus",refresh);
    void api.releaseLibraryPage(reader).catch(() => {});
  }};
}
