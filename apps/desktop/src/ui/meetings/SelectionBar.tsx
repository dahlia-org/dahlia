import { createEffect, Show } from "solid-js";
import { FolderInput, Sparkles, Trash2, Undo2, X } from "@lucide/solid";
import { createTranslator } from "../language";
import type { Selection } from "../list-selection";
import type { Review } from "./MeetingReview";

type Props={
  page:string[];ids:string[];trash:boolean;
  select:(selection?:Selection)=>void;review:(mode:Review["mode"])=>void;
};

export function SelectionBar(props:Props) {
  const t=createTranslator();
  const all=()=>!!props.page.length && props.ids.length===props.page.length;
  let check!:HTMLInputElement;
  createEffect(()=>!all() && !!props.ids.length,partial=>{check.indeterminate=partial;});
  return <section class="meeting-selection" aria-label={t("会議を選択")}>
    <div>
      <label>
        <input ref={check} type="checkbox" checked={all()} aria-label={t("このページをすべて選択")} disabled={!props.page.length}
          onChange={()=>props.select({ids:all() ? [] : props.page,anchor:props.page[0]})}/>
        <span role="status">{t("{0} 件を選択中",props.ids.length)}</span>
      </label>
      <button class="icon" aria-label={t("選択を解除")} aria-keyshortcuts="Escape" onClick={()=>props.select()}><X/></button>
    </div>
    <div>
      <Show when={props.trash} fallback={<>
        <button disabled={!props.ids.length} onClick={()=>props.review("projects")}><FolderInput/>{t("整理…")}</button>
        <button disabled={!props.ids.length} onClick={()=>props.review("summary")} aria-label={t("一括要約")}><Sparkles/>{t("要約")}</button>
        <button class="icon to-trash" disabled={!props.ids.length} onClick={()=>props.review("trash")} aria-label={t("ゴミ箱に移動")}><Trash2/></button>
      </>}>
        <button disabled={!props.ids.length} onClick={()=>props.review("restore")}><Undo2/>{t("ゴミ箱から戻す")}</button>
      </Show>
    </div>
  </section>;
}
