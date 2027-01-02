import { expect, test } from "bun:test";
import { Database } from "bun:sqlite";
import { unlinkSync, readdirSync, readFileSync, realpathSync, renameSync, statSync, symlinkSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { driveHtml, summaryMedia } from "../src/platform/summary-drive";
import { exampleCanvas } from "../src/contract/canvas";
import { writeSummaryFile } from "../src/platform/summary-file";
import { withSummaryImages } from "../src/platform/summary-attachments";
import { localFileSaves, localSelection, summaryExportRequests, summaryReferences } from "../src/main/summary-export";
import { LibraryFixture, testImage } from "./fixtures/library";

function portableSummary({store,id,root}:LibraryFixture,current:string) {
  const selection=localSelection(store,{id,current});
  return withSummaryImages(root,async (write,verify)=>{
    const body=await selection.portable(write);
    await verify();
    selection.validate();
    return {body};
  });
}

function setup(fixture:LibraryFixture, chooseDirectory=async()=>[fixture.root], references?:ReturnType<typeof summaryReferences>,saves=localFileSaves()) {
  const finder:string[]=[];
  const obsidian:string[]=[];
  const api=summaryExportRequests({store:fixture.store,chooseDirectory,references,png:async data=>data,
    showItemInFolder:path=>{finder.push(path);},
    openInObsidian:async path=>{obsidian.push(path);return true;},
  },saves);
  return {api,finder,obsidian};
}

test("a summary export includes only the selected Markdown and remembers its file only on this Mac",async()=>{
  using fixture=new LibraryFixture();
  const {id,store,root}=fixture;
  const body="# 要約\n\n- 決定事項\n\n```mermaid\nflowchart LR\nA[企画] --> B[承認]\n```\n";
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

test("embedded screenshots use the saved crop, share portable files and leave literal Markdown alone",async()=>{
  using fixture=new LibraryFixture();
  const {id,other,store,root}=fixture;
  const shot=store.addShot(id,testImage("jpeg"),1);
  const hidden=store.addShot(id,testImage("png",1),2);
  const foreign=store.addShot(other,testImage("png",2),3);
  store.documents.annotate({id,shot:hidden,hidden:true,caption:""});
  const crop=testImage("webp",7);
  store.editImage(id,shot,0,{left:0,top:0,right:.5,bottom:1},crop,"");
  const url=`dahlia://images/${shot}`;
  const literal=`\`![code](${url})\`\n\n~~~md\n![sample](${url})\n~~~`;
  const body=`\uFEFF図 5![左](${url} "切り抜き")\n\n![再掲][図]\n\n[図]: ${url}\n\n${literal}\n\n![hidden](dahlia://images/${hidden}) ![other](dahlia://images/${foreign})`;
  const current=store.documents.save({id,kind:"summary",body,base:null}).current!;
  const {api}=setup(fixture);
  const save=async()=>readFileSync(join(root,(await api.saveSummaryFile({id,current}))!.name),"utf8");
  const result=await save();
  const path=result.match(/Dahlia-Images\/[a-f0-9]+\.webp/)![0];
  expect(result).toContain(`\uFEFF図 5![左](${path} "切り抜き")`);
  expect(result).toContain(`[図]: ${path}`);
  expect(result).toContain(literal);
  expect(result).not.toContain(hidden);
  expect(result).not.toContain(foreign);
  expect(readFileSync(join(root,path))).toEqual(Buffer.from(crop));
  const before=statSync(join(root,path));
  expect(await save()).toBe(result);
  expect(statSync(join(root,path)).mtimeMs).toBe(before.mtimeMs);
  expect(readdirSync(join(root,"Dahlia-Images"))).toHaveLength(1);
  writeFileSync(join(root,path),testImage("webp",8));
  await expect(save()).rejects.toThrow("Dahlia-Images");
  expect(readFileSync(join(root,path))).toEqual(Buffer.from(testImage("webp",8)));
  const folder=join(root,"Dahlia-Images");
  renameSync(folder,folder+".old");
  symlinkSync(folder+".old",folder);
  await expect(save()).rejects.toThrow("Dahlia-Images");
  await store.backups.restore(await store.backups.create());
  const restored=store.library.search({query:"朝会"}).items.find(item=>item.id!==id)!.id;
  const restoredShot=store.shots(restored).find(item=>!item.hidden)!;
  const restoredBody=store.documents.read({id:restored,kind:"summary"}).body;
  expect(restoredBody).toContain(`\uFEFF図 5![左](dahlia://images/${restoredShot.id} "切り抜き")`);
  expect(restoredBody).toContain(literal);
});

test.each(["![](URL)","![][pic]\n\n[pic]: URL"])("URL-only image fallback is preserved without fetching it %s",async source=>{
  using fixture=new LibraryFixture();
  const {store,id,root}=fixture;
  const key={id,kind:"summary"} as const;
  const {api}=setup(fixture);
  const safe=["https://example.invalid/chart.png?a=1&b=2","figures/chart.png","a/b:c","?a:b","#a:b",
    "MAILTO:user@example.org","irc://example.org","ircs://example.org","xmpp:user@example.org"];
  for (const url of [...safe,"javascript:bad","data:image/png;base64,AA==","FiLe:///tmp/example","custom:foo/bar"]) {
    const body=source.replace("URL",url);
    const page=store.documents.save({...key,body,base:store.documents.current(key)});
    const target={id,current:page.current!};
    const html=(await driveHtml(body,new Map())).html;
    expect(html).not.toContain("<img");
    if (safe.includes(url)) {
      expect(store.summaryDocuments.forDisplay(page).summaryOnlyImages).toBeUndefined();
      expect(html).toContain(url.replace("&","&amp;"));
      const file=await api.saveSummaryFile(target);
      expect(readFileSync(join(root,file!.name),"utf8")).toBe(body);
    } else {
      expect(html).not.toContain(url);
      await expect(api.saveSummaryFile(target)).rejects.toThrow("保存済み");
    }
  }
  expect(readdirSync(root)).not.toContain("Dahlia-Images");
});

test.each([
  "[^a]\n\n[^a]: ![](IMAGE)", "[^a]\n\n[^a]: [^b]\n\n[^b]: [^a] ![](IMAGE)",
  "![](IMAGE)", "![][pic]\n\n[pic]: IMAGE", "**![][pic]**\n\n[pic]: IMAGE",
  "~~![](IMAGE)~~", "> ![][pic]\n\n[pic]: IMAGE\n\n<!-- note -->",
])("the linked file remains manageable when deletion leaves an empty summary %s",async source=>{
  using fixture=new LibraryFixture();
  const {id,store}=fixture;
  const shot=store.addShot(id,testImage("jpeg"),1);
  const current=store.documents.save({id,kind:"summary",body:source.replace("IMAGE",`dahlia://images/${shot}`),base:null}).current!;
  const refs=summaryReferences(store);
  try {
    const {api}=setup(fixture,undefined,refs);
    const page=()=>store.summaryDocuments.forDisplay(store.documents.read({id,kind:"summary"}));
    expect(page().summaryOnlyImages).toEqual([shot]);
    store.documents.annotate({id,shot,hidden:true,caption:""});
    await expect(api.saveSummaryFile({id,current})).rejects.toThrow("保存済み");
    await expect(api.saveSummaryFile({id,current,referenceImages:true})).rejects.toThrow("保存済み");
    store.documents.annotate({id,shot,hidden:false,caption:""});
    const file=(await api.saveSummaryFile({id,current,referenceImages:true}))!;
    store.documents.deleteShots({id,shots:[{id:shot,version:0}]});
    const target={id,current:store.documents.current({id,kind:"summary"})!};
    expect(await api.summaryFile(target)).toEqual(file);
    await expect(api.saveSummaryFile(target)).rejects.toThrow("保存済み");
    await expect(api.saveSummaryFile({...target,referenceImages:true})).rejects.toThrow("保存済み");
    expect(page().summaryOnlyImages).toEqual([]);
    expect(()=>store.summaryExports.markdown(target)).toThrow("保存済み");
    await api.forgetSummaryFile({...target,token:file.token});
    expect(store.summaryExports.referencePort()).toBeUndefined();
  } finally { refs.close(); }
});

test("linked Markdown streams only the approved crop on loopback across restarts and revokes access",async()=>{
  using fixture=new LibraryFixture();
  const {id,store,root}=fixture;
  const shot=store.addShot(id,testImage("jpeg"),1);
  const other=store.addShot(id,testImage("png"),2);
  const crop=testImage("webp",42);
  store.editImage(id,shot,0,{left:0,top:0,right:0.5,bottom:1},crop,"");
  const body=`![資料](dahlia://images/${shot})`;
  const current=store.documents.save({id,kind:"summary",body,base:null}).current!;
  const target={id,current,referenceImages:true};
  const refs=summaryReferences(store);
  const first=setup(fixture,undefined,refs);
  const file=(await first.api.saveSummaryFile(target))!;
  const markdown=readFileSync(join(root,file.name),"utf8");
  const url=markdown.match(/\((http:\/\/127\.0\.0\.1:\d+\/images\/[^)]+)\)/)![1]!;
  expect(readdirSync(root)).not.toContain("Dahlia-Images");
  expect(file.referenceImages).toBeTrue();
  expect(markdown).not.toContain(file.token);
  try {
    const response=await fetch(url);
    expect(response.headers.get("cache-control")).toBe("no-store");
    expect(response.headers.get("content-type")).toBe("image/webp");
    expect(await response.bytes()).toEqual(crop);
    expect((await fetch(url.replace(shot,other))).status).toBe(404);
    expect((await fetch(url,{method:"POST"})).status).toBe(404);
  } finally {refs.close();}
  const reopened=fixture.reopen();
  const resumed=summaryReferences(reopened);
  try {
    const {api}=setup(fixture,undefined,resumed);
    expect(await (await fetch(url)).bytes()).toEqual(crop);
    const duplicate=(await api.saveSummaryFile(target))!;
    expect(duplicate.token).not.toBe(file.token);
    expect(readFileSync(join(root,duplicate.name),"utf8")).toBe(markdown);
    expect(()=>api.forgetSummaryFile({...target,token:file.token})).toThrow("保存先");
    expect((await fetch(url)).status).toBe(200);
    reopened.documents.annotate({id,shot,hidden:true,caption:""});
    expect((await fetch(url)).status).toBe(404);
    reopened.documents.annotate({id,shot,hidden:false,caption:""});
    reopened.library.organize({id,trashed:true});
    expect((await fetch(url)).status).toBe(404);
    reopened.library.organize({id,trashed:false});
    reopened.editImage(id,shot,1,{left:0,top:0,right:.5,bottom:1},crop,"OCR");
    expect(await (await fetch(url)).bytes()).toEqual(crop);
    reopened.editImage(id,shot,2,null,null,"");
    expect((await fetch(url)).status).toBe(404);
    const copy=(await api.saveSummaryFile(target))!;
    const fresh=readFileSync(join(root,copy.name),"utf8").split("(")[1]!.slice(0,-1);
    expect((await fetch(fresh)).status).toBe(200);
    await api.forgetSummaryFile({...target,token:copy.token});
    expect(reopened.summaryExports.referencePort()).toBeUndefined();
    expect(await fetch(fresh).then(r=>r.ok,()=>false)).toBeFalse();
  } finally {resumed.close();}
});

test("both Markdown modes detach unavailable images and opening a portable copy needs no listener",async()=>{
  using fixture=new LibraryFixture();
  const {id,store,root}=fixture;
  const shot=store.addShot(id,testImage("jpeg"),1);
  const hidden=store.addShot(id,testImage("png"),2);
  store.documents.annotate({id,shot:hidden,hidden:true,caption:""});
  const example="`![例](dahlia://images/"+hidden+")`";
  const body=`![資料](dahlia://images/${shot})\n\n![非表示][図] ![直接](dahlia://images/${hidden})\n\n[図]: dahlia://images/${hidden}\nhttps://example.invalid/path\n\n${example}`;
  const current=store.documents.save({id,kind:"summary",body,base:null}).current!;
  const refs=summaryReferences(store);
  try {
    const {api}=setup(fixture,undefined,refs);
    const linked=(await api.saveSummaryFile({id,current,referenceImages:true}))!;
    const portable=(await api.saveSummaryFile({id,current}))!;
    const read=(name:string)=>readFileSync(join(root,name),"utf8");
    for (const file of [linked,portable]) {
      const text=read(file.name);
      expect(text).toContain("非表示 直接");
      expect(text).toContain("[図]: <>");
      expect(text).toContain("\nhttps://example.invalid/path");
      expect(text).toContain(example);
    }
    const url=read(linked.name).split("(")[1]!.split(")")[0]!;
    expect((await fetch(url)).status).toBe(200);
    refs.close();
    const offline=setup(fixture,undefined,{...refs,start(){throw new Error("port busy");}});
    const target={id,current,token:portable.token};
    await offline.api.openSummaryFile({...target,app:"obsidian"});
    expect(offline.obsidian).toEqual([join(realpathSync(root),portable.name)]);
    await offline.api.forgetSummaryFile(target);
    expect(store.summaryExports.referencePort()).toBeUndefined();
  } finally {refs.close();}
});

test("quit drains an accepted linked save and registration follows its version across regeneration",async()=>{
  using fixture=new LibraryFixture();
  const {store,id,root}=fixture;
  const key={id,kind:"summary"} as const;
  const shot=store.addShot(id,testImage("jpeg"),1);
  const current=store.documents.save({...key,base:null,body:`![A](dahlia://images/${shot})`}).current!;
  const refs=summaryReferences(store);
  const saves=localFileSaves();
  const started=Promise.withResolvers<void>();
  const {api}=setup(fixture,undefined,{...refs,start(){
    const port=refs.start();
    started.resolve();
    return port;
  }},saves);
  try {
    const saving=api.saveSummaryFile({id,current,referenceImages:true});
    await started.promise;
    const next=store.documents.save({...key,base:current,body:"別の版"}).current!;
    expect(saves.busy).toBeTrue();
    const draining=saves.shutdown();
    expect(draining).toBeDefined();
    await expect(api.saveSummaryFile({id,current:next})).rejects.toThrow("終了");
    await draining;
    expect(saves.shutdown()).toBeUndefined();
    const saved=(await saving)!;
    expect(await api.summaryFile({id,current:next})).toBeNull();
    expect(await api.summaryFile({id,current:next,revision:current})).toEqual(saved);
    const url=readFileSync(join(root,saved.name),"utf8").split("(")[1]!.split(")")[0]!;
    expect((await fetch(url)).status).toBe(200);
  } finally {refs.close();}
});

test("portable saves keep the selected revision when a new summary arrives during attachment writing",async()=>{
  using fixture=new LibraryFixture();
  const {store,id,root}=fixture;
  const shot=store.addShot(id,testImage("jpeg"),1);
  const key={id,kind:"summary"} as const;
  const current=store.documents.save({...key,base:null,body:`![図](dahlia://images/${shot})`}).current!;
  const started=Promise.withResolvers<void>();
  const read=store.imageBytes.bind(store);
  store.imageBytes=(...args)=>{started.resolve();return read(...args);};
  const {api}=setup(fixture);
  const saving=api.saveSummaryFile({id,current});
  await started.promise;
  const next=store.documents.save({...key,base:current,body:"別の版"}).current!;
  const saved=(await saving)!;
  expect(await api.summaryFile({id,current:next})).toBeNull();
  expect(await api.summaryFile({id,current:next,revision:current})).toEqual(saved);
  expect(readFileSync(join(root,saved.name),"utf8")).toContain("![図](Dahlia-Images/");
});

test("a linked save winning registration leaves no losing portable Markdown or new images",async()=>{
  using fixture=new LibraryFixture();
  const {store,id,root}=fixture;
  const existing=testImage("jpeg",1);
  const reused=await withSummaryImages(root,write=>write(existing,()=>{}));
  const shots=[existing,testImage("png",2)].map((bytes,i)=>store.addShot(id,bytes,i+1));
  const body=shots.map(shot=>`![図](dahlia://images/${shot})`).join("\n");
  const current=store.documents.save({id,kind:"summary",base:null,body}).current!;
  const refs=summaryReferences(store);
  const {api}=setup(fixture,undefined,refs);
  const gate=Promise.withResolvers<void>();
  const queue=withSummaryImages(root,()=>gate.promise);
  try {
    const losing=api.saveSummaryFile({id,current});
    const winner=await api.saveSummaryFile({id,current,referenceImages:true});
    gate.resolve();
    await expect(losing).rejects.toThrow("保存先");
    expect(await api.summaryFile({id,current})).toEqual(winner);
    expect(readdirSync(root).filter(name=>name.endsWith(".md"))).toEqual([winner!.name]);
    expect(readdirSync(join(root,"Dahlia-Images"))).toHaveLength(1);
    expect(readFileSync(join(root,reused))).toEqual(Buffer.from(existing));
  } finally {gate.resolve();await queue;refs.close();}
});

test.each(["edit","replace"])("a changed Markdown reservation is never overwritten or registered (%s)",async change=>{
  using fixture=new LibraryFixture();
  const path=join(fixture.root,"Summary-確認.md");
  let registered=false;
  const saving=writeSummaryFile(fixture.root,"確認",async write=>{
    await write(testImage("png"),()=>{});
    if (change==="replace") renameSync(path,path+".old");
    writeFileSync(path,"編集");
    return "要約";
  },()=>{registered=true;});
  await expect(saving).rejects.toThrow("保存先");
  expect(registered).toBeFalse();
  expect(readFileSync(path,"utf8")).toBe("編集");
  expect(readdirSync(join(fixture.root,"Dahlia-Images"))).toEqual([]);
});

test("a same-length Markdown edit during attachment verification prevents registration",async()=>{
  using fixture=new LibraryFixture();
  const path=join(fixture.root,"Summary-確認.md");
  let registered=false;
  let finished=false;
  const saving=writeSummaryFile(fixture.root,"確認",async write=>{
    await write(testImage("png"),()=>{});
    function sync() {
      if (finished) return;
      if (!statSync(path).size) return void setImmediate(sync);
      writeFileSync(path,"編集");
    }
    setImmediate(sync);
    return "要約";
  },()=>{registered=true;}).finally(()=>{finished=true;});
  await expect(saving).rejects.toThrow("保存先");
  expect(registered).toBeFalse();
  expect(readFileSync(path,"utf8")).toBe("編集");
  expect(readdirSync(join(fixture.root,"Dahlia-Images"))).toEqual([]);
});

test.each(["edit","truncate","replace"])("failed registration preserves external changes to new files (%s)",async change=>{
  using fixture=new LibraryFixture();
  const {root}=fixture;
  const body="文字";
  let image="";
  const save=writeSummaryFile(root,"確認",async write=>{
    image=join(root,await write(testImage("jpeg"),()=>{}));
    return body;
  },({path})=>{
    for (const file of [image,path]) {
      if (change==="replace") renameSync(file,file+".old");
      writeFileSync(file,change==="truncate" ? "" : change==="edit" ? "編集" : readFileSync(file+".old"));
    }
    throw new Error("conflict");
  });
  await expect(save).rejects.toThrow("conflict");
  for (const file of [image,join(root,"Summary-確認.md")]) {
    expect(readFileSync(file)).toEqual(change==="replace" ? readFileSync(file+".old") : Buffer.from(change==="edit" ? "編集" : ""));
  }
});

test.each(["new","reused","removed"])("portable publication rejects a synced attachment (%s) and preserves edits",async mode=>{
  using fixture=new LibraryFixture();
  const {root}=fixture;
  const initial=testImage("jpeg",1);
  const changed=testImage("jpeg",2);
  if (mode==="reused") await withSummaryImages(root,write=>write(initial,()=>{}));
  let registered=false;
  const saving=writeSummaryFile(root,"同期",async write=>{
    const path=await write(initial,()=>{});
    const later=await write(testImage("png"),()=>{});
    if (mode==="removed") unlinkSync(join(root,path));
    else writeFileSync(join(root,path),changed);
    return `![](${path}) ![](${later})`;
  },()=>{registered=true;});
  await expect(saving).rejects.toThrow("Dahlia-Images");
  expect(registered).toBeFalse();
  expect(readdirSync(root).filter(name=>name.endsWith(".md"))).toEqual([]);
  const folder=join(root,"Dahlia-Images");
  const files=readdirSync(folder);
  expect(files).toHaveLength(mode==="removed" ? 0 : 1);
  if (files.length) expect(readFileSync(join(folder,files[0]!))).toEqual(Buffer.from(changed));
});

test("a linked save cannot register a stale crop and can be retried",async()=>{
  using fixture=new LibraryFixture();
  const {store,id,root}=fixture;
  const shot=store.addShot(id,testImage("jpeg"),1);
  const current=store.documents.save({id,kind:"summary",base:null,body:`![図](dahlia://images/${shot})`}).current!;
  const refs=summaryReferences(store);
  const target={id,current,referenceImages:true};
  const started=Promise.withResolvers<void>();
  const {api}=setup(fixture,undefined,{...refs,start(){started.resolve();return refs.start();}});
  try {
    const saving=api.saveSummaryFile(target);
    await started.promise;
    const crop=testImage("jpeg",2);
    store.editImage(id,shot,0,{left:0,top:0,right:.5,bottom:1},crop,"");
    await expect(saving).rejects.toThrow("画像");
    expect(await api.summaryFile(target)).toBeNull();
    expect(readdirSync(root).filter(name=>name.endsWith(".md"))).toEqual([]);
    const saved=await api.saveSummaryFile(target);
    const url=readFileSync(join(root,saved!.name),"utf8").split("(")[1]!.split(")")[0]!;
    expect(await (await fetch(url)).bytes()).toEqual(crop);
  } finally {refs.close();}
});

test("concurrent first linked saves keep one registered file and remove the losing copy",async()=>{
  using fixture=new LibraryFixture();
  const {store,id,root}=fixture;
  const shot=store.addShot(id,testImage("jpeg"),1);
  const current=store.documents.save({id,kind:"summary",base:null,body:`![A](dahlia://images/${shot})`}).current!;
  const refs=summaryReferences(store);
  const {api}=setup(fixture,undefined,refs);
  const save=()=>api.saveSummaryFile({id,current,referenceImages:true});
  try {
    const results=await Promise.allSettled([save(),save()]);
    expect(results.filter(result=>result.status==="fulfilled")).toHaveLength(1);
    const file=(await api.summaryFile({id,current}))!;
    expect(readdirSync(root).filter(name=>name.endsWith(".md"))).toEqual([file.name]);
  } finally {refs.close();}
});

test("forgetting the only saved grant while another linked file is being written keeps the listener alive",async()=>{
  using fixture=new LibraryFixture();
  const {store,id,root}=fixture;
  const shot=store.addShot(id,testImage("jpeg"),1);
  const key={id,kind:"summary"} as const;
  const body=`![図](dahlia://images/${shot})`;
  const first=store.documents.save({...key,base:null,body}).current!;
  const current=store.documents.save({...key,base:first,body:"new "+body}).current!;
  const refs=summaryReferences(store);
  try {
    const {api}=setup(fixture,undefined,refs);
    const old={id,current,revision:first,referenceImages:true};
    const file=(await api.saveSummaryFile(old))!;
    const started=Promise.withResolvers<void>();
    const next=setup(fixture,undefined,{...refs,start(){
      const port=refs.start();
      started.resolve();
      return port;
    }});
    const pending=next.api.saveSummaryFile({id,current,referenceImages:true});
    await started.promise;
    await api.forgetSummaryFile({...old,token:file.token});
    const saved=(await pending)!;
    const url=readFileSync(join(root,saved.name),"utf8").split("(")[1]!.split(")")[0]!;
    expect((await fetch(url)).status).toBe(200);
    await api.forgetSummaryFile({id,current,token:saved.token});
    expect(await fetch(url).then(r=>r.ok,()=>false)).toBeFalse();
  } finally { refs.close(); }
});

test("linked export of unavailable references saves alt text without opening a port",async()=>{
  using fixture=new LibraryFixture();
  const {id,store,root}=fixture;
  const shot=store.addShot(id,testImage("jpeg"),1);
  store.documents.annotate({id,shot,hidden:true,caption:""});
  const body=`![非表示][図]\n\n[図]: dahlia://images/${shot}\nhttps://example.invalid/path`;
  const current=store.documents.save({id,kind:"summary",body,base:null}).current!;
  const {api}=setup(fixture,undefined,{...summaryReferences(store),start(){throw new Error("unneeded listener");}});
  const file=(await api.saveSummaryFile({id,current,referenceImages:true}))!;
  expect(file.referenceImages).toBeUndefined();
  expect(readFileSync(join(root,file.name),"utf8")).toBe("非表示\n\n[図]: <>\nhttps://example.invalid/path");
  expect(store.summaryExports.referencePort()).toBeUndefined();
});

test("footnote screenshots survive portable export and backup and detach on deletion",async()=>{
  using fixture=new LibraryFixture();
  const {id,store,root}=fixture;
  const shot=store.addShot(id,testImage("jpeg"),1);
  const body=`説明[^n]\n\n[^n]: ![脚注](dahlia://images/${shot})`;
  const key={id,kind:"summary"} as const;
  const current=store.documents.save({...key,body,base:null}).current!;
  const {api}=setup(fixture);
  const file=(await api.saveSummaryFile({id,current}))!;
  expect(readFileSync(join(root,file.name),"utf8")).toContain("[^n]: ![脚注](Dahlia-Images/");
  await store.backups.restore(await store.backups.create());
  const restored=store.library.search({query:"朝会"}).items.find(item=>item.id!==id)!.id;
  expect(store.documents.read({...key,id:restored}).body).toBe(body.replace(shot,store.shots(restored)[0]!.id));
  store.documents.deleteShots({id,shots:[{id:shot,version:0}]});
  expect(store.documents.read(key).body).toBe("説明[^n]\n\n[^n]: 脚注");
});

test.each(["ocr","crop","hide","first"])("portable attachments recheck both screenshots and roll back new files after %s",async change=>{
  using fixture=new LibraryFixture();
  const {store,id,root}=fixture;
  const shots=[1,2].map(i=>store.addShot(id,testImage("jpeg",i),i));
  const body=shots.map(shot=>"![図](dahlia://images/"+shot+")").join("\n\n");
  const current=store.documents.save({id,kind:"summary",body,base:null}).current!;
  const pending=portableSummary(fixture,current);
  const shot=store.shots(id)[change==="first" ? 0 : 1]!.id;
  if (change==="hide" || change==="first") store.documents.annotate({id,shot,hidden:true,caption:""});
  else if (change==="crop") store.editImage(id,shot,0,{left:0,top:0,right:.5,bottom:1},testImage("jpeg",3),"");
  else store.editImage(id,shot,0,null,null,"OCR");
  if (change==="ocr") expect((await pending).body.match(/Dahlia-Images/g)).toHaveLength(2);
  else {
    await expect(pending).rejects.toThrow("画像が変更");
    expect(readdirSync(join(root,"Dahlia-Images"))).toEqual([]);
  }
});

test("failed exports release only their own unchanged attachments before another export reuses them",async()=>{
  using fixture=new LibraryFixture();
  const {root}=fixture;
  const existing=testImage("jpeg",1);
  const shared=testImage("jpeg",2);
  const edited=testImage("png",3);
  const folder=join(root,"Dahlia-Images");
  const valid=()=>{};
  const first=await withSummaryImages(root,write=>write(existing,valid));
  const identity=statSync(join(root,first)).ino;
  const ready=Promise.withResolvers<void>();
  const finish=Promise.withResolvers<void>();
  let replacement="";
  const pending=withSummaryImages(root,async write=>{
    await write(existing,valid);
    await write(shared,valid);
    replacement=join(root,await write(edited,valid));
    writeFileSync(replacement,"changed");
    ready.resolve();
    await finish.promise;
    throw new Error("Markdown failed");
  });
  await ready.promise;
  const retry=withSummaryImages(root,write=>write(shared,valid));
  finish.resolve();
  await expect(pending).rejects.toThrow("Markdown failed");
  expect(readFileSync(join(root,await retry))).toEqual(Buffer.from(shared));
  expect(readFileSync(replacement,"utf8")).toBe("changed");
  expect(statSync(join(root,first)).ino).toBe(identity);
  expect(readdirSync(folder)).toHaveLength(3);
});

test("clearing a reference definition preserves the following indented image in files and history",async()=>{
  using fixture=new LibraryFixture();
  const {id,store,root}=fixture;
  const a=store.addShot(id,testImage("jpeg"),1);
  const b=store.addShot(id,testImage("png"),2);
  const body=`![A][r]\n\n[r]: dahlia://images/${a}\n    ![B](dahlia://images/${b})`;
  const key={id,kind:"summary"} as const;
  const current=store.documents.save({...key,base:null,body}).current!;
  store.documents.annotate({id,shot:a,hidden:true,caption:""});
  const {api}=setup(fixture);
  const file=(await api.saveSummaryFile({id,current}))!;
  const portable=readFileSync(join(root,file.name),"utf8");
  expect(portable).toContain("[r]: <>\n    ![B](Dahlia-Images/");
  expect((await driveHtml(portable,new Map())).html).not.toContain("<pre>");
  store.documents.save({...key,base:current,body:"latest"});
  store.documents.deleteShots({id,shots:[{id:a,version:0}]});
  const history=store.documents.read({...key,revision:current}).body;
  expect(summaryMedia(history).occurrences).toEqual(new Map([[b,1]]));
  expect(history).not.toContain(a);
});

test("a hidden or deleted empty image keeps later images inline and reference punctuation literal",async()=>{
  using fixture=new LibraryFixture();
  const {id,store,root}=fixture;
  const a=store.addShot(id,testImage("jpeg"),1);
  const b=store.addShot(id,testImage("png"),2);
  const alt="foo.bar.baz() | foo_bar()";
  const body=`![](dahlia://images/${a})\n    ![ok](dahlia://images/${b})\n\n![${alt}][r]\n\n[r]: dahlia://images/${a}`;
  const key={id,kind:"summary"} as const;
  const current=store.documents.save({...key,base:null,body}).current!;
  store.documents.annotate({id,shot:a,hidden:true,caption:""});
  const saved=await portableSummary(fixture,current);
  const html=(await driveHtml(saved.body,new Map())).html;
  expect(html).toContain(alt);
  expect(html).not.toContain("<pre>");
  store.documents.save({...key,base:current,body:"latest"});
  store.documents.deleteShots({id,shots:[{id:a,version:0}]});
  const history=store.documents.read({...key,revision:current}).body;
  expect(summaryMedia(history).occurrences).toEqual(new Map([[b,1]]));
  expect(history).not.toContain(a);
});

test("unused footnotes and overflow table cells never publish screenshot bytes or grants",async()=>{
  using fixture=new LibraryFixture();
  const {store,id,root}=fixture;
  const image="![図](dahlia://images/"+store.addShot(id,testImage("png"),1)+")";
  const body="| 見出し |\n| --- |\n| 内容 | "+image+" |\n\n[^unused]: "+image;
  const current=store.documents.save({id,kind:"summary",body,base:null}).current!;
  const api=summaryExportRequests({store,drive:async()=>({email:"test@example.invalid",upload:async()=>{throw Error();}}),
    chooseDirectory:async()=>[root],png:async data=>data,showItemInFolder(){},openInObsidian:async()=>false});
  expect((await api.previewSummaryDrive({id,current})).images).toBe(0);
  for (const referenceImages of [true,false]) {
    const file=await api.saveSummaryFile({id,current,referenceImages});
    expect(readFileSync(join(root,file!.name),"utf8")).not.toContain("dahlia://");
  }
  expect(readdirSync(root)).not.toContain("Dahlia-Images");
});

test("escaped destinations and entities resolve to the same portable file",async()=>{
  using fixture=new LibraryFixture();
  const {id,store,root}=fixture;
  const shot=store.addShot(id,testImage("jpeg"),1);
  const body="![A](dahlia\\://images/"+shot+") ![B](dahlia&#58;//images/"+shot+")";
  const current=store.documents.save({id,kind:"summary",body,base:null}).current!;
  const saved=await portableSummary(fixture,current);
  expect(saved.body.match(/Dahlia-Images/g)).toHaveLength(2);
  expect(saved.body).not.toContain(shot);
  expect(readdirSync(join(root,"Dahlia-Images"))).toHaveLength(1);
});

test("emphasis survives surrounding whitespace in the alt text of a deleted screenshot",async()=>{
  using fixture=new LibraryFixture();
  const {id,store}=fixture;
  const shot=store.addShot(id,testImage("png"),1);
  const key={id,kind:"summary"} as const;
  store.documents.save({...key,base:null,body:`**![　資料 ](dahlia://images/${shot})**`});
  store.documents.deleteShots({id,shots:[{id:shot,version:0}]});
  expect((await driveHtml(store.documents.read(key).body,new Map())).html).toContain("<strong>　資料 </strong>");
});

test("decoded line breaks and pipes in alt text stay in the same GFM cell",async()=>{
  using fixture=new LibraryFixture();
  const {id,store,root}=fixture;
  const shot=store.addShot(id,testImage("png"),1);
  const body="| 左 | 右 |\n| --- | --- |\n| ![a&#10;b&#13;c&#124;d](dahlia://images/"+shot+") | 残す |";
  const key={id,kind:"summary"} as const;
  const current=store.documents.save({...key,body,base:null}).current!;
  store.documents.annotate({id,shot,caption:"",hidden:true});
  const portable=await portableSummary(fixture,current);
  expect(portable.body.split("\n")).toHaveLength(3);
  expect(portable.body).toContain("| a&#10;b&#13;c\\|d | 残す |");
  store.documents.deleteShots({id,shots:[{id:shot,version:0}]});
  expect(store.documents.read(key).body).toBe(portable.body);
});

test.each(["[![構成図](URL)]: 移行前","> [![構成図][id]]: 移行前\n\n[id]: URL",
  "移行前 [![構成図](URL)]\n\n[構成図]: https://example.org"])("detaching an image cannot create a reference: %s",async input=>{
  using fixture=new LibraryFixture();
  const {store,id,root}=fixture;
  const shot=store.addShot(id,testImage("jpeg"),1);
  const key={id,kind:"summary"} as const;
  const body=input.replace("URL","dahlia://images/"+shot);
  const {current}=store.documents.save({...key,base:null,body});
  store.documents.annotate({id,shot,hidden:true,caption:""});
  const {api}=setup(fixture);
  const file=await api.saveSummaryFile({id,current:current!});
  const saved=readFileSync(join(root,file!.name),"utf8");
  const {html}=await driveHtml(saved,new Map());
  expect(html).toContain("[構成図]");
  expect(html).toContain("移行前");
  store.documents.deleteShots({id,shots:[{id:shot,version:0}]});
  expect(store.documents.read(key).body).toBe(saved);
});

test("detaching images keeps surrounding literal HTML and entities visible in files, structure and history",async()=>{
  using fixture=new LibraryFixture();
  const {id,store}=fixture;
  const a=store.addShot(id,testImage("jpeg"),1);
  const b=store.addShot(id,testImage("png"),2);
  const image=(label:string)=>`![${label}](dahlia://images/${a})`;
  const text=`<${image("figure")}> 確認事項\n![残す](dahlia://images/${b})\n[[資料]] 1 < 2 &${image("copy")}; &#1${image("23")}; &amp;\n\n`+
    `> <${image("b")}> [${image("図")}]: 例\n\n\`<figure>\` [link](https://example.org)\n\n<b>HTML</b>`;
  const key={id,kind:"summary"} as const;
  const page=store.documents.save({...key,base:null,body:text});
  store.summaryDocuments.correct(id,store.summaryDocuments.read(id).summary_version!,{
    schema_version:3,title:"朝会",sections:[{id:crypto.randomUUID(),heading:"",blocks:[
      {id:crypto.randomUUID(),type:"paragraph",content:{text}}]}]});
  store.documents.annotate({id,shot:a,hidden:true,caption:""});
  const saved=await portableSummary(fixture,store.documents.current(key)!);
  expect(saved.body).toContain("Dahlia-Images/");
  store.documents.deleteShots({id,shots:[{id:a,version:0}]});
  for (const revision of [undefined,page.currentVersion]) {
    const body=store.documents.read({...key,revision}).body;
    expect(body).toContain("[[資料]] 1 < 2");
    expect(summaryMedia(body).occurrences.get(b)).toBe(1);
    expect(body).toContain("`<figure>` [link](https://example.org)\n\n<b>HTML</b>");
    const {html}=await driveHtml(body,new Map());
    expect(html).toContain("&lt;figure&gt; 確認事項");
    expect(html).toContain("&amp;copy; &amp;#123; &amp;");
    expect(html).toContain("&lt;b&gt; [図]: 例");
  }
});

test.each([["![1](A).","1."],["1![2](A))","12)"],["![0][n]12.","012."],["![1](A)![2](A).","12."]])(
  "numeric image labels cannot start ordered lists: %s",async (prefix,expected)=>{
  using fixture=new LibraryFixture();
  const {id,store}=fixture;
  const first=store.addShot(id,testImage("jpeg"),1);
  const second=store.addShot(id,testImage("png"),2);
  const key={id,kind:"summary"} as const;
  const url="dahlia://images/"+first;
  const label=prefix.replaceAll("A",url);
  const single=store.documents.save({...key,base:null,body:label+"\n\n[n]: "+url});
  const body=label+"     ![次](dahlia://images/"+second+")\n\n[n]: "+url;
  const page=store.documents.save({...key,base:single.current,body});
  store.documents.annotate({id,shot:first,hidden:true,caption:""});
  const saved=await portableSummary(fixture,page.current!);
  expect((await driveHtml(saved.body,new Map())).html).not.toContain("<ol");
  store.documents.deleteShots({id,shots:[{id:first,version:0}]});
  const current=store.documents.read(key);
  const result=await driveHtml(current.body,new Map([[second,"data:image/png;base64,AA=="]]));
  expect(result.images).toBe(1);
  expect(result.html).not.toContain("<ol");
  const history=store.documents.read({...key,revision:single.currentVersion});
  expect(store.summaryDocuments.forDisplay(history,single.currentVersion).summaryOnlyImages).toBeUndefined();
  expect((await driveHtml(history.body,new Map())).html).toContain("<p>"+expected+"</p>");
});

test.each([["画面","~~","del"],["12","**","strong"],["📷","_","em"]])(
  "detached %s preserves emphasis on both sides",async(label,mark,tag)=>{
    using fixture=new LibraryFixture();
    const {store,id}=fixture;
    const shot=store.addShot(id,testImage("jpeg"),1);
    const sample=`![${label}](dahlia://images/${shot})`;
    const key={id,kind:"summary"} as const;
    const body=`${sample}${mark}「旧案」${mark}${sample}`;
    const {current}=store.documents.save({...key,base:null,body});
    store.documents.annotate({id,shot,hidden:true,caption:""});
    const saved=await portableSummary(fixture,current!);
    store.documents.deleteShots({id,shots:[{id:shot,version:0}]});
    expect(store.documents.read(key).body).toBe(saved.body);
    expect((await driveHtml(saved.body,new Map())).html).toContain(`${label}<${tag}>「旧案」</${tag}>${label}`);
  });

test.each([["https","://",""],["ht","tps://",""],["www",".",""],["s","://","http"]])(
  "detaching %s keeps the next screenshot out of a URL",async(label,suffix,prefix)=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  const a=store.addShot(id,testImage("png"),1);
  const b=store.addShot(id,testImage("jpeg"),2);
  const key={id,kind:"summary"} as const;
  const body=`${prefix}![${label}](dahlia://images/${a})${suffix}example.org/![残す](dahlia://images/${b})`;
  store.documents.save({...key,base:null,body});
  store.documents.deleteShots({id,shots:[{id:a,version:0}]});
  const edited=store.documents.read(key).body;
  expect(summaryMedia(edited).occurrences.get(b)).toBe(1);
  const {html}=await driveHtml(edited,new Map());
  expect(html).toContain(prefix+label+suffix+"example.org/残す");
  expect(html).not.toContain("dahlia://");
});

test("GFM decoded URLs keep source positions available for later image deletion",()=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  const shot=store.addShot(id,testImage("png"),1);
  const key={id,kind:"summary"} as const;
  const body=`A &#104;ttps://example.org/ hello ![図](dahlia://images/${shot})`;
  store.documents.save({...key,base:null,body});
  store.documents.deleteShots({id,shots:[{id:shot,version:0}]});
  expect(store.documents.read(key).body).toBe("A &#104;ttps://example.org/ hello 図");
});

test.each([
  "https://![host](A)/![資料](B)",
  "![http](A)![s](A)://example.org/![資料](B)",
  "![http](A)![s](C)://example.org/![資料](B)",
  "https://![host](A)/![資料](B) ![別](D) ![再掲](B)",
  "https://![host][id]/![資料](B)\n\n[id]: A",
  "https://![host](A)/![資料](B)\n\n    test",
])("verify surviving images after all URL substitutions: %s",async source=>{
  using fixture=new LibraryFixture();
  const {id,store}=fixture;
  const shots=["A","B","C","D"].map((_,i)=>store.addShot(id,testImage("jpeg",i),i));
  const [a,b,c,d]=shots as [string,string,string,string];
  const body=source.replace(/[ABCD]/g,name=>"dahlia://images/"+shots[name.charCodeAt(0)-65]);
  const key={id,kind:"summary"} as const;
  const page=store.documents.save({...key,base:null,body});
  store.summaryDocuments.correct(id,store.summaryDocuments.read(id).summary_version!,{
    schema_version:3,title:"朝会",sections:[{id:crypto.randomUUID(),heading:"",blocks:[
      {id:crypto.randomUUID(),type:"paragraph",content:{text:body}}]}]});
  const remove=[a,c];
  for (const shot of remove) store.documents.annotate({id,shot,hidden:true,caption:""});
  const portable=await portableSummary(fixture,store.documents.current(key)!);
  const keep=source.includes("(D)") ? [b,d,b] : [b];
  expect(portable.body.match(/Dahlia-Images\//g)).toHaveLength(keep.length);
  store.documents.deleteShots({id,shots:remove.map(id=>({id,version:0}))});
  for (const revision of [undefined,page.currentVersion]) {
    const edited=store.documents.read({...key,revision}).body;
    const images=new Map([[b,"data:image/jpeg;base64,QQ=="],[d,"data:image/jpeg;base64,Qg=="]]);
    const {html}=await driveHtml(edited,images);
    expect([...html.matchAll(/<img [^>]*src="([^"]+)"/g)].map(match=>match[1])).toEqual(keep.map(shot=>images.get(shot)!));
    expect(html).not.toContain("dahlia://");
    expect(edited).not.toContain(a);
    expect(edited).not.toContain(c);
  }
});
