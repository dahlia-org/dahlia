import { useEffect, useState } from "react";
import { Archive, ChevronDown, ChevronRight, FileText } from "lucide-react";
import type { Client } from "../../contract/api";
import { translate } from "../language";
import { date } from "../time";
import { archivedEdits, readEdit, type ArchiveEntry, type EditSnapshot } from "./edit-journal";
import { ReviewEdit } from "./ReviewEdit";

type Props = { workspace: string; api: Pick<Client, "restoreNoteCopy">; openNote: (id: string) => void };
const pageSize = 5;

export function ArchivedEdits({workspace, api, openNote}: Props) {
  const [entries, setEntries] = useState<ArchiveEntry[]>([]);
  const [expanded, setExpanded] = useState(false);
  const [offset, setOffset] = useState(0);
  const [selected, setSelected] = useState<{entry: ArchiveEntry; snapshot: EditSnapshot}>();
  const [error, setError] = useState("");

  function reload() {
    try {
      const next = archivedEdits(localStorage, workspace);
      setEntries(next);
      setOffset(start => start < next.length ? start : 0);
      setError("");
    } catch (reason) { setError(String(reason)); }
  }
  useEffect(reload, [workspace]);

  function review(entry: ArchiveEntry) {
    try {
      const snapshot = readEdit(localStorage, entry.key);
      if (snapshot) setSelected({entry, snapshot});
      else reload();
    } catch (reason) { setError(String(reason)); }
  }

  if (error) return <p role="alert">{error} <button onClick={reload}>{translate("再試行")}</button></p>;
  if (!entries.length) return null;
  return <section className="archived-edits" aria-label={translate("退避した編集")}>
    <button className="archive-toggle" aria-expanded={expanded} onClick={() => setExpanded(!expanded)}>
      <Archive/>{translate("退避した編集")}<span>{entries.length}</span><ChevronDown/>
    </button>
    {expanded && <>
      {entries.slice(offset, offset + pageSize).map(entry => <ArchiveRow key={entry.key} entry={entry} review={review}/>)}
      {entries.length > pageSize && <div className="paging">
        <button disabled={!offset} onClick={() => setOffset(offset - pageSize)}>{translate("前へ")}</button>
        <button disabled={offset + pageSize >= entries.length} onClick={() => setOffset(offset + pageSize)}>{translate("次へ")}</button>
      </div>}
    </>}
    {selected && <ReviewEdit {...selected} workspace={workspace} api={api} close={id => {
      setSelected(undefined);
      reload();
      if (id) openNote(id);
    }}/>}
  </section>;
}

function ArchiveRow({entry, review}: {entry: ArchiveEntry; review: (entry: ArchiveEntry) => void}) {
  const [title] = useState(() => {
    try { return readEdit(localStorage, entry.key)?.page?.title.trim(); }
    catch { return undefined; }
  });
  return <button className="row" onClick={() => review(entry)}>
    <FileText/><span className="truncate">{title || translate("未保存の編集")}</span><small>{date(entry.time)}</small><ChevronRight/>
  </button>;
}
