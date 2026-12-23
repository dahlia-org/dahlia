import type { PendingMeetingEdit } from "../../contract/library";
import { translate } from "../language";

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

export function setEditAside(storage: JournalStorage, workspace: string, snapshot: EditSnapshot, raw = snapshot.raw) {
  if (snapshot.key !== meetingEditKey(workspace)) throw new Error(translate("保存先が異なります。"));
  requireCurrentEdit(storage, snapshot);
  const key = `${archivePrefix(workspace)}${Date.now()}:${crypto.randomUUID()}`;
  storage.setItem(key, raw);
  if (storage.getItem(key) !== raw) throw new Error(translate("編集を退避できませんでした。"));
  removeEdit(storage, snapshot);
}
