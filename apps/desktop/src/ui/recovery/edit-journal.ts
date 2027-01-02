import type { Client } from "../../contract/api";
import type { PendingMeetingEdit } from "../../contract/library";
import { translate } from "../language-core";

export type EditSnapshot = { key: string; raw: string; page?: PendingMeetingEdit };
export type ArchiveEntry = { key: string; time: number; copyId?: string };
type JournalStorage = Pick<Storage, "getItem" | "setItem" | "removeItem" | "key" | "length">;

export const meetingEditKey = (workspace: string) => `pending-edit:${workspace}`;
const archivePrefix = (workspace: string) => `${meetingEditKey(workspace)}:backup:`;

export function readEdit(storage: JournalStorage, key: string): EditSnapshot | undefined {
  const raw = storage.getItem(key);
  if (raw === null) return;
  try {
    const page = JSON.parse(raw);
    if (typeof page?.title === "string" && typeof page.note === "string") return {key, raw, page};
  } catch {}
  return {key, raw};
}

export function archivedEdits(storage: Pick<JournalStorage, "length" | "key">, workspace: string): ArchiveEntry[] {
  const prefix = archivePrefix(workspace);
  const entries: ArchiveEntry[] = [];
  for (let index = 0; index < storage.length; index++) {
    const key = storage.key(index);
    if (!key?.startsWith(prefix)) continue;
    const match = /^(\d{1,15})(?::([a-f0-9-]{36}))?$/.exec(key.slice(prefix.length));
    if (match) entries.push({key, time: Number(match[1]), copyId: match[2]});
  }
  return entries.sort((left, right) => right.time - left.time);
}

export function requireCurrentEdit(storage: JournalStorage, snapshot: EditSnapshot) {
  if (storage.getItem(snapshot.key) !== snapshot.raw) throw new Error(translate("一時保存の内容が変わりました。開き直してください。"));
}

export function removeEdit(storage: JournalStorage, snapshot: EditSnapshot) {
  requireCurrentEdit(storage, snapshot);
  storage.removeItem(snapshot.key);
}

export function clearSavedEdit(storage: JournalStorage, snapshot: EditSnapshot) {
  if (storage.getItem(snapshot.key)!==null) removeEdit(storage,snapshot);
}

export function setEditAside(storage: JournalStorage, workspace: string, snapshot: EditSnapshot, raw = snapshot.raw) {
  if (snapshot.key !== meetingEditKey(workspace)) throw new Error(translate("保存先が異なります。"));
  requireCurrentEdit(storage, snapshot);
  const key = `${archivePrefix(workspace)}${Date.now()}:${crypto.randomUUID()}`;
  storage.setItem(key, raw);
  if (storage.getItem(key) !== raw) throw new Error(translate("編集を退避できませんでした。"));
  removeEdit(storage, snapshot);
}

export function updatePendingEdit(storage:JournalStorage, workspace:string, saved:EditSnapshot, title:string, note:string, archive:boolean) {
  requireCurrentEdit(storage,saved);
  const {page}=saved;
  const edited=page && (title!==page.title || note!==page.note);
  const both=(page?.only==="title" && note!==page.note) || (page?.only==="note" && title!==page.title);
  const raw=edited ? JSON.stringify({...page,title,note,only:both ? undefined : page.only}) : saved.raw;
  if (archive) setEditAside(storage,workspace,saved,raw);
  else if (edited) storage.setItem(saved.key,raw);
}

export async function saveArchivedCopy(api:Pick<Client,"restoreNoteCopy">, workspace:string, snapshot:EditSnapshot,
  copyId:string, plain:boolean, title:string) {
  requireCurrentEdit(localStorage,snapshot);
  const {page,raw}=snapshot;
  const copy={id:copyId,title,note:page?.note ?? raw,checkpoint:plain ? undefined : page?.checkpoint};
  const result=await api.restoreNoteCopy({workspace,copy});
  if (result.status==="saved" && !plain) {
    try {removeEdit(localStorage,snapshot);}
    catch {return {status:"retained"} as const;}
  }
  return result;
}

export async function recoverPendingEdit(api:Pick<Client,"recover">,workspace:string) {
  const saved = readEdit(localStorage, meetingEditKey(workspace));
  if (saved) {
    try {
      if (!saved.page) throw new Error(translate("編集の形式を読み取れません。"));
      await api.recover({workspace, page:saved.page});
    } catch (error) {
      return {workspace, recovery:{saved, failure:String(error)}};
    }
    try {clearSavedEdit(localStorage,saved);}
    catch (error) {
      return {workspace, recovery:{saved, failure:String(error), committed:true}};
    }
  }
  return {workspace};
}
