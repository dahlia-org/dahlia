import { expect, test } from "bun:test";
import { Database } from "bun:sqlite";
import { readFileSync, realpathSync, renameSync, statSync, symlinkSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { exampleCanvas } from "../src/contract/canvas";
import { summaryExportRequests } from "../src/main/summary-export";
import { LibraryFixture } from "./fixtures/library";

function setup(fixture:LibraryFixture, chooseDirectory=async()=>[fixture.root]) {
  const finder:string[]=[];
  const obsidian:string[]=[];
  const api=summaryExportRequests({store:fixture.store,chooseDirectory,
    showItemInFolder:path=>{finder.push(path);},
    openInObsidian:async path=>{obsidian.push(path);return true;},
  });
  return {api,finder,obsidian};
}

test("a summary export includes only the selected Markdown and remembers its file only on this Mac",async()=>{
  using fixture=new LibraryFixture();
  const {id,store,root}=fixture;
  const body="# 要約\n\n- 決定事項\n";
  const current=store.documents.save({id,kind:"summary",base:null,body}).current!;
  const target={id,current};
  const {api,finder,obsidian}=setup(fixture);
  expect(await api.summaryFile(target)).toBeNull();
  const file=await api.saveSummaryFile(target);
  expect(file).toEqual({name:"Summary-朝会.md",token:expect.any(String)});
  const path=join(realpathSync(root),file!.name);
  expect(readFileSync(path,"utf8")).toBe(body);
  expect(statSync(path).mode & 0o077).toBe(0);
  expect(finder).toEqual([]);
  expect(obsidian).toEqual([]);
  const snapshot=await store.backups.create();
  const backup=new Database(join(root,"Backups",snapshot,"database.sqlite"),{readonly:true});
  try { expect(backup.query("SELECT name FROM sqlite_master WHERE name='summary_exports'").get()).toBeNull(); }
  finally { backup.close(); }
  fixture.reopen();
  const reopened=setup(fixture);
  expect(await reopened.api.summaryFile(target)).toEqual(file);
  const request={...target,token:file!.token};
  await reopened.api.openSummaryFile({...request,app:"finder"});
  await reopened.api.openSummaryFile({...request,app:"obsidian"});
  expect(reopened.finder).toEqual([path]);
  expect(reopened.obsidian).toEqual([path]);
  await reopened.api.forgetSummaryFile(request);
  expect(await reopened.api.summaryFile(target)).toBeNull();
  expect(readFileSync(path,"utf8")).toBe(body);
});

test("selecting a folder rechecks the current change token, meeting and revision, even after promotion",async()=>{
  using fixture=new LibraryFixture();
  const {id,other,store,root}=fixture;
  const key={id,kind:"summary"} as const;
  const first=store.documents.save({...key,base:null,body:"first"});
  const foreign=store.documents.save({...key,id:other,base:null,body:"foreign"});
  const cancelled=setup(fixture,async()=>[""]);
  expect(await cancelled.api.saveSummaryFile({id,current:"stale"})).toBeNull();
  const editing=setup(fixture,async()=>{
    const next=store.documents.save({...key,base:first.current,body:"next"});
    store.documents.save({...key,base:next.current,restoreFrom:first.currentVersion,body:first.body});
    return [root];
  });
  await expect(editing.api.saveSummaryFile({id,current:first.current!})).rejects.toThrow("保存済み");
  const {api}=setup(fixture);
  const current=store.documents.current(key)!;
  await expect(api.saveSummaryFile({id,current,revision:foreign.currentVersion})).rejects.toThrow("保存済み");
  const canvas=store.documents.save({id,kind:"canvas",base:null,body:JSON.stringify(exampleCanvas)});
  await expect(api.saveSummaryFile({id,current,revision:canvas.currentVersion})).rejects.toThrow("保存済み");
  expect(await Bun.file(join(root,"Summary-朝会.md")).exists()).toBeFalse();
});

test("older editions keep independent destinations and saving a copy never overwrites or opens a stale path",async()=>{
  using fixture=new LibraryFixture();
  const {id,store,root}=fixture;
  const key={id,kind:"summary"} as const;
  const first=store.documents.save({...key,base:null,body:"first"});
  const second=store.documents.save({...key,base:first.current,body:"second"});
  const {api,finder}=setup(fixture);
  const current={id,current:second.current!};
  const previous={...current,revision:first.currentVersion};
  const oldFile=(await api.saveSummaryFile(previous))!;
  expect(await api.summaryFile(current)).toBeNull();
  const file=(await api.saveSummaryFile(current))!;
  expect(readFileSync(join(root,oldFile.name),"utf8")).toBe("first");
  expect(readFileSync(join(root,file.name),"utf8")).toBe("second");
  expect(await api.summaryFile(previous)).toEqual(oldFile);
  const stale={...current,token:file.token};
  const copy=(await api.saveSummaryFile(current))!;
  expect(copy.name).not.toBe(file.name);
  await expect(api.openSummaryFile({...stale,app:"finder"})).rejects.toThrow("保存先");
  expect(()=>api.forgetSummaryFile(stale)).toThrow("保存先");
  expect(await api.summaryFile(current)).toEqual(copy);
  expect(finder).toEqual([]);
  const promoted=store.documents.save({...key,base:second.current,restoreFrom:first.currentVersion,body:first.body});
  expect(await api.summaryFile({id,current:promoted.current!})).toEqual(oldFile);
});

test("a moved, redirected or replaced summary cannot be opened, but can still be forgotten",async()=>{
  using fixture=new LibraryFixture();
  const {id,root,store}=fixture;
  const {api,finder,obsidian}=setup(fixture);
  const current=store.documents.save({id,kind:"summary",base:null,body:"one"}).current!;
  const file=(await api.saveSummaryFile({id,current}))!;
  const target={id,current,token:file.token};
  const path=join(root,file.name);
  renameSync(path,path+".old");
  await expect(api.openSummaryFile({...target,app:"finder"})).rejects.toThrow("元のファイル");
  symlinkSync(path+".old",path);
  await expect(api.openSummaryFile({...target,app:"obsidian"})).rejects.toThrow("元のファイル");
  renameSync(path,path+".link");
  writeFileSync(path,"one");
  await expect(api.openSummaryFile({...target,app:"finder"})).rejects.toThrow("元のファイル");
  expect(finder).toEqual([]);
  expect(obsidian).toEqual([]);
  await api.forgetSummaryFile(target);
  expect(readFileSync(path,"utf8")).toBe("one");
});
