import { createSignal } from "solid-js";
import type { Client } from "../contract/api";
import type { MeetingField, MeetingPage, PendingMeetingEdit } from "../contract/library";
import { createTranslator } from "./language";
import { clearSavedEdit, meetingEditKey } from "./recovery/edit-journal";
import { applyEdit, queueEdit, remainingEdit } from "./recovery/meeting-changes";

export function createMeetingEdits(api:Pick<Client,"edit">,workspace:string,saved:(page:PendingMeetingEdit)=>void) {
  const t=createTranslator();
  const key=meetingEditKey(workspace);
  const [fields,display]=createSignal<PendingMeetingEdit>();
  const [error,fail]=createSignal("");
  let pending:PendingMeetingEdit|undefined,writing:Promise<boolean>|undefined;
  let journal:string|undefined;

  function stage(page:PendingMeetingEdit|undefined) {
    pending=page;
    display(page);
    if (!page) return;
    try {
      const current=localStorage.getItem(key);
      if (current!==null && current!==journal) {
        fail(t("一時保存の内容が変わりました。開き直してください。"));
        return;
      }
      const raw=JSON.stringify(page);
      localStorage.setItem(key,raw);
      journal=raw;
    } catch {fail(t("一時保存できません。保存が完了するまで閉じないでください。"));}
  }
  async function write() {
    while (pending) {
      const page=pending;
      try {await api.edit(page);}
      catch (reason) {
        if (pending!==page) continue;
        fail(t("保存できませんでした。 ")+String(reason));
        return false;
      }
      saved(page);
      stage(remainingEdit(pending,page));
    }
    // A cleanup retry must never submit a committed field again.
    try {
      if (journal!==undefined) clearSavedEdit(localStorage,{key,raw:journal});
    } catch {
      fail(t("会議は保存済みですが、一時保存を消去できません。閉じる前に再試行してください。"));
      return false;
    }
    journal=undefined;
    fail("");
    return true;
  }
  function flush() {
    return writing ??= write().finally(()=>{writing=undefined;});
  }
  function edit(page:MeetingPage,field:MeetingField) {
    if (field==="title" && pending?.only==="title" && pending.title===page.title) return;
    stage(queueEdit(pending,page,field));
    void flush();
  }
  function visible(page:MeetingPage) {
    const next=fields();
    return next?.id===page.id ? applyEdit(page,next) : page;
  }
  return {edit,visible,error,flush,pending:()=>!!pending || journal!==undefined,dirty:()=>!!fields() || !!error()};
}
