import { FolderInput, Sparkles, Trash2, Undo2, X } from "lucide-react";
import { translate } from "../language";
import type { Selection } from "../list-selection";
import "./selection.css";

export type ReviewMode = "projects" | "favorites" | "summary" | "trash" | "restore";
export type Review = {ids: string[]; mode: ReviewMode};
type Props = {
  page: string[];
  ids: string[];
  trash: boolean;
  select: (selection?: Selection) => void;
  review: (review: Review) => void;
};

export function SelectionBar({page, ids, trash, select, review}: Props) {
  const all = page.length > 0 && page.length === ids.length;
  return <section className="meeting-selection" aria-label={translate("会議を選択")}>
    <div>
      <label aria-description={translate("このページをすべて選択")}>
        <input type="checkbox" checked={all} aria-label={translate("このページをすべて選択")} disabled={!page.length}
          ref={input => { if (input) input.indeterminate = !all && !!ids.length; }}
          onChange={() => select({ids:all ? [] : page, anchor:page[0]})}/>
        <span role="status">{translate("{0} 件を選択中", ids.length)}</span>
      </label>
      <button className="icon" aria-label={translate("選択を解除")} aria-description={translate("選択を解除")+" (Esc)"} onClick={() => select()}><X/></button>
    </div>
    <div>
      {trash ? <button disabled={!ids.length} onClick={() => review({ids, mode:"restore"})}><Undo2/>{translate("ゴミ箱から戻す")}</button> : <>
        <button disabled={!ids.length} onClick={() => review({ids, mode:"projects"})}><FolderInput/>{translate("整理…")}</button>
        <button disabled={!ids.length} onClick={() => review({ids, mode:"summary"})} aria-label={translate("一括要約")}><Sparkles/>{translate("要約")}</button>
        <button className="icon to-trash" disabled={!ids.length} onClick={() => review({ids, mode:"trash"})}
          aria-label={translate("ゴミ箱に移動")}><Trash2/></button>
      </>}
    </div>
  </section>;
}
