import { expect, test } from "bun:test";
import { DocumentCore, documentTextLimit } from "../lib/documents/core";
import { archivedEdits, meetingEditKey, readEdit, removeEdit, setEditAside, updatePendingEdit } from "../src/ui/recovery/edit-journal";
import { applyEdit, queueEdit, remainingEdit } from "../src/ui/recovery/meeting-changes";
import { libraryRequests } from "../src/main/library";
import { Meetings } from "../src/main/meetings";
import { Media } from "../src/platform/media";
import { LibraryFixture } from "./fixtures/library";

class Journal {
  items = new Map<string, string>();
  get length() { return this.items.size; }
  key(index: number) { return [...this.items.keys()][index] ?? null; }
  getItem(key: string) { return this.items.get(key) ?? null; }
  setItem(key: string, value: string) { this.items.set(key, value); }
  removeItem(key: string) { this.items.delete(key); }
}

test("archives list keys from this workspace only, newest first, without parsing every note", () => {
  const storage = new Journal();
  const key = meetingEditKey("here");
  storage.setItem(`${key}:backup:100`, "broken {");
  storage.setItem(`${key}:backup:200`, "null");
  storage.setItem(`${key}:backup:200:noise`, "private");
  storage.setItem(`${key}-other:backup:300`, "private");
  storage.setItem(key, JSON.stringify({title:"旧版", note:"本文"}));
  const edit = readEdit(storage, key)!;
  setEditAside(storage, "here", edit);
  expect(readEdit(storage, key)).toBeUndefined();
  const [latest, older, first] = archivedEdits({length:storage.length, key:storage.key.bind(storage)}, "here");
  expect(latest.copyId).toHaveLength(36);
  expect(readEdit(storage, latest.key)?.page?.note).toBe("本文");
  expect([older.time, first.time]).toEqual([200, 100]);
  expect(readEdit(storage, first.key)).toEqual({key:first.key, raw:"broken {"});
  expect(readEdit(storage, older.key)?.page).toBeUndefined();
  expect(archivedEdits(storage,"here")).toHaveLength(3);
});

for (const only of ["title","note"] as const) {
  test(`retrying a ${only} recovery saves corrections to either field and preserves untouched SQLite data`,async()=>{
    using fixture=new LibraryFixture();
    const {store,id,other}=fixture;
    const storage=new Journal();
    const key=meetingEditKey(store.workspace);
    for (const meeting of [id,other]) {
      const page={id:meeting,created:1000,title:"退避時の会議",note:"退避時のメモ",only};
      storage.setItem(key,JSON.stringify(page));
      const title=only==="title" || meeting===id ? "修正した会議" : page.title;
      const note=only==="note" || meeting===id ? "修正したメモ" : page.note;
      updatePendingEdit(storage,store.workspace,readEdit(storage,key)!,title,note,false);
      await store.recover(store.workspace,readEdit(storage,key)!.page!);
    }
    const reopened=fixture.reopen();
    expect(reopened.details(id).meeting).toMatchObject({title:"修正した会議",note:"修正したメモ"});
    expect(reopened.details(other).meeting).toMatchObject(only==="title"
      ? {title:"修正した会議",note:""} : {title:"夕会",note:"修正したメモ"});
  });
}

test("queued fields survive failed saves but do not replay a committed title or note", () => {
  const page = {id:"meeting", created:1, title:"Morning", note:"First"};
  const title = queueEdit(undefined, {...page, title:"Renamed"}, "title");
  const both = queueEdit(title, {...page, note:"Second"}, "note");
  expect(applyEdit(page, both)).toEqual({...page, title:"Renamed", note:"Second"});
  const note = remainingEdit(both, title)!;
  expect(note.only).toBe("note");
  expect(applyEdit({...page, title:"Corrected"}, note)).toEqual({...page, title:"Corrected", note:"Second"});
  const next = queueEdit(note, {...page, title:"Final"}, "title");
  expect(next.note).toBe("Second");
  expect(remainingEdit(next, note)?.only).toBe("title");
  expect(remainingEdit(next, next)).toBeUndefined();
  expect(remainingEdit({...next, checkpoint:"format"}, next)?.only).toBe("note");
});

test("recovered note-only edits preserve a concurrent summary rename and vice versa", () => {
  using fixture = new LibraryFixture();
  const {store, id} = fixture;
  const page = store.details(id).meeting!;
  store.documents.save({id, kind:"summary", body:"Summary", base:null});
  const read = store.summaryDocuments.read(id);
  store.summaryDocuments.correct(id, read.summary_version!, {...read.structured_summary, title:"Corrected"});
  const storage = new Journal();
  const key = meetingEditKey(store.workspace);
  storage.setItem(key, JSON.stringify(queueEdit(undefined, {...page, note:"Unsaved"}, "note")));
  store.recover(store.workspace, readEdit(storage, key)!.page!);
  expect(store.details(id).meeting).toMatchObject({title:"Corrected", note:"Unsaved"});
  store.edit({...page, title:"Final", only:"title"});
  expect(store.details(id).meeting).toMatchObject({title:"Final", note:"Unsaved"});
});

test("quota exhaustion, a failed write and a replaced edit never clear the recoverable version", () => {
  const storage = new Journal();
  const key = meetingEditKey("here");
  storage.setItem(key, "original");
  const saved = readEdit(storage,key)!;
  expect(() => setEditAside(storage, "elsewhere", saved)).toThrow("保存先");
  storage.setItem = () => { throw new Error("QuotaExceeded"); };
  expect(() => setEditAside(storage, "here", saved)).toThrow("QuotaExceeded");
  storage.setItem = () => {};
  expect(() => setEditAside(storage, "here", saved)).toThrow("退避");
  expect(storage.getItem(key)).toBe("original");
  storage.items.set(key, "changed");
  expect(() => removeEdit(storage, saved)).toThrow("開き直し");
  expect(() => setEditAside(storage, "here", saved)).toThrow("開き直し");
  expect(storage.getItem(key)).toBe("changed");
});

test("recovering a copy is insert-only and a lost response is safe to retry after reopening", async () => {
  using fixture = new LibraryFixture();
  const {store, id} = fixture;
  const {workspace} = store;
  const core = new DocumentCore();
  const note = "退避した本文\n確認事項";
  core.insertText(note, () => crypto.randomUUID());
  const copy = {id:crypto.randomUUID(), title:"長".repeat(122), note, checkpoint:core.checkpoint()};
  core.destroy();
  const changes: unknown[] = [];
  const api = libraryRequests(store, new Meetings(store, new Media("unused"), () => {}), change => changes.push(change));
  expect(await api.restoreNoteCopy({workspace, copy:{...copy, id}})).toEqual({status:"conflict"});
  expect(await api.restoreNoteCopy({workspace, copy:{...copy, note:"別の本文"}})).toEqual({status:"invalidFormat"});
  expect(changes).toEqual([]);
  expect(store.details(copy.id).meeting).toBeNull();
  expect(await api.restoreNoteCopy({workspace, copy})).toEqual({status:"saved", id:copy.id});
  expect(changes).toEqual([{kind:"meeting",id:copy.id}]);
  const reopened = fixture.reopen();
  expect(reopened.restoreNoteCopy({workspace,copy})).toEqual({status:"saved",id:copy.id});
  expect(reopened.details(copy.id).meeting).toMatchObject(copy);
  expect(reopened.details(id).meeting?.note).toBe("予算");
  expect(reopened.library.recents().meetings[0]?.id).toBe(copy.id);
  expect(reopened.library.search({query:note.split("\n")[0]}).items).toHaveLength(1);
  expect(reopened.restoreNoteCopy({workspace, copy:{...copy,checkpoint:undefined}}).status).toBe("conflict");
  reopened.library.organize({id:copy.id,trashed:true});
  expect(reopened.restoreNoteCopy({workspace,copy}).status).toBe("conflict");
  expect(reopened.library.metadata(copy.id).trashed).toBeTrue();
});

test("only an explicit plain-text retry can recover a damaged checkpoint", () => {
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const {workspace} = store;
  const copy = {id:crypto.randomUUID(), title:"復旧", note:"本文"};
  expect(() => store.restoreNoteCopy({workspace:"other",copy})).toThrow("保存先");
  expect(() => store.restoreNoteCopy({workspace,copy:{...copy,id:""}})).toThrow();
  expect(() => store.restoreNoteCopy({workspace,copy:{...copy,note:"a".repeat(documentTextLimit+1)}})).toThrow();
  expect(store.restoreNoteCopy({workspace,copy:{...copy,checkpoint:""}}).status).toBe("invalidFormat");
  expect(store.details(copy.id).meeting).toBeNull();
  expect(store.restoreNoteCopy({workspace,copy}).status).toBe("saved");
  expect(fixture.reopen().details(copy.id).meeting).toMatchObject(copy);
});
