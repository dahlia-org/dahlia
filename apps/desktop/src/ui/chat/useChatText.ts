import { useLayoutEffect, useRef, useState } from "react";
import type { DraftText } from "../../contract/chat-draft";
import type { DraftController } from "./useChatDraft";
import { readDraftText, writeDraftText } from "./draft-text";
import { translate } from "../language";

export function lastChat(prefix:string) {
  try { return localStorage.getItem(prefix) ?? undefined; }
  catch { return undefined; }
}

const empty:DraftText={prompt:"",fresh:false};

export function useChatText(prefix:string,thread:string|undefined,materials:DraftController,standalone:boolean,fail:(reason:string)=>void) {
  const key=`${prefix}:${thread}`;
  const [text,display]=useState(empty);
  const [temporary,warn]=useState(false);
  const current=useRef<{key:string;text:DraftText;temporary:boolean} | undefined>(undefined);
  const unavailable=()=>fail(translate("下書きを保存できません。画面を切り替える前にコピーしてください。"));
  useLayoutEffect(()=>{
    if (thread===undefined || materials.loading) {
      current.current=undefined;
      display(empty);
      warn(false);
      return;
    }
    const recovery=materials.value.recovery;
    let saved=empty;
    try { saved=recovery ?? readDraftText(localStorage,key); }
    catch { fail(translate("下書きを読み込めません。送信前に内容とセッションを確認してください。")); }
    current.current={key,text:saved,temporary:!!recovery};
    display(saved);
    warn(!!recovery);
    if (standalone) return;
    try {localStorage.setItem(prefix,thread);} catch {fail(translate("選択した会話を記憶できません。"));}
  },[prefix,key,thread,materials.loading,standalone]);

  function update(change:Partial<DraftText>) {
    const draft=current.current;
    if (!draft || draft.key!==key) return;
    const next={...draft.text,...change};
    draft.text=next;
    display(next);
    let failed=false;
    try {writeDraftText(localStorage,key,next);} catch {failed=true;}
    if (failed || draft.temporary) {
      void materials.change({action:"recovery",text:failed ? next : null}).then(saved=>{
        if (!saved && current.current===draft && draft.text===next) unavailable();
      });
    }
    draft.temporary=failed;
    warn(failed);
  }
  function edit(prompt:string) {update({prompt});}
  function newSession(fresh:boolean) {update({fresh});}
  function accepted() {
    if (current.current?.text===text) update(empty);
  }
  return {...text,edit,newSession,accepted,temporary};
}
