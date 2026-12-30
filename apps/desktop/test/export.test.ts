import { expect, test } from "bun:test";
import { readFileSync, readdirSync } from "node:fs";
import { join } from "node:path";
import { exampleCanvas } from "../src/contract/canvas";
import { canvasImages } from "../src/main/canvas-image";
import { localFileSaves } from "../src/main/summary-export";
import { fileOperations } from "../src/renderer/file-operations";
import { exportRequests, fileTransport } from "../src/main/export-requests";
import { withSummaryImages } from "../src/platform/summary-attachments";
import { writeExport, type ExportFile } from "../src/platform/export";
import { LibraryFixture, testImage } from "./fixtures/library";

const jpeg = testImage("jpeg");

function exportsFor({store, id}: LibraryFixture, chooseDirectory: () => Promise<string[]>, image = jpeg) {
  const revealed: string[] = [];
  const clipboard: (string | number[])[] = [];
  const shot = store.addShot(id, image, 1000);
  const revision = store.documents.save({id, kind: "canvas", body: JSON.stringify(exampleCanvas), base: null}).current!;
  const saves=localFileSaves();
  const api = exportRequests({
    store, chooseDirectory, saves,
    snapshotCanvas: canvasImages(store, async () => ({mimeType: "image/png", data: "Aw==", width: 1, height: 1})),
    png: async jpeg => Uint8Array.of(...jpeg, 2),
    clipboardWriteImage: bytes => { clipboard.push([...bytes]); },
    clipboardWriteText: text => { clipboard.push(text); },
    copySummary: ({html, markdown}) => { clipboard.push(html, markdown); },
    openInObsidian: async () => false,
    showItemInFolder: path => { revealed.push(path); },
  });
  return {api, revealed, clipboard, shot, revision, saves};
}

test("file export never overwrites files or escapes the user's selection", async () => {
  using fixture = new LibraryFixture();
  const {root} = fixture;
  const file: ExportFile = {title: "../予算", format: "markdown", data: "本文"};
  await expect(writeExport([root, root], () => file)).rejects.toThrow("保存先");
  await expect(writeExport([".."], () => file)).rejects.toThrow("保存先");
  const path = await writeExport([root], () => file);
  expect(path).toBe(join(root, "_予算.md"));
  await expect(writeExport([root], () => ({...file, data: "変更"}))).rejects.toThrow("同名");
  expect(readFileSync(path!, "utf8")).toBe("本文");
});

test("cancelled exports skip screenshot lookup, Canvas rendering and Finder", async () => {
  using fixture = new LibraryFixture();
  const {id} = fixture;
  const {api, revealed, clipboard} = exportsFor(fixture, async () => [""]);
  expect(await api.exportImage({id, shot: "missing", version:0, copy: false})).toBeFalse();
  expect(await api.exportCanvas({id, revision: "stale", copy: false})).toBeFalse();
  expect(await api.saveExport({id, format: "markdown"})).toBeFalse();
  expect(revealed).toEqual([]);
  expect(clipboard).toEqual([]);
});

test("copy skips the directory picker and uses PNG for both image sources", async () => {
  using fixture = new LibraryFixture();
  const {id} = fixture;
  const {api, shot, revision, clipboard, revealed} = exportsFor(fixture, async () => { throw new Error("unexpected dialog"); });
  await api.copy({id, format: "markdown"});
  await api.copySummary({markdown:"# 要約"});
  await api.copySummary({html: "<p>要約</p>", markdown: "要約"});
  await api.exportImage({id, shot, version:0, copy: true});
  await api.exportCanvas({id, revision, copy: true});
  expect(clipboard).toEqual([expect.stringContaining("朝会"), "# 要約", "<p>要約</p>", "要約", [...jpeg, 2], [3]]);
  expect(revealed).toEqual([]);
});

test("only successfully saved files are revealed, and obsolete Canvas revisions are rejected", async () => {
  using fixture = new LibraryFixture();
  const {id, root} = fixture;
  const {api, shot, revision, clipboard, revealed} = exportsFor(fixture, async () => [root]);
  await expect(api.exportCanvas({id, revision: "stale", copy: false})).rejects.toThrow("現在の版");
  expect(await api.exportCanvas({id, revision, copy: false})).toBeTrue();
  expect(await api.exportImage({id, shot, version:0, copy: false})).toBeTrue();
  expect(await api.saveExport({id, format: "markdown"})).toBeTrue();
  await expect(api.saveExport({id, format: "markdown"})).rejects.toThrow("同名");
  expect(revealed).toEqual([join(root, "Canvas-朝会.png"), join(root, `Dahlia-${shot}.jpg`), join(root, "朝会.md")]);
  expect([...readFileSync(revealed[0])]).toEqual([3]);
  expect([...readFileSync(revealed[1])]).toEqual([...jpeg]);
  expect(readFileSync(revealed[2], "utf8")).toContain("予算");
  expect(clipboard).toEqual([]);
});

test("a saved screenshot keeps the format of its stored bytes", async () => {
  for (const [format, extension] of [["webp", "webp"], ["png", "png"]] as const) {
    using fixture = new LibraryFixture();
    const {id, root} = fixture;
    const image = testImage(format, 7);
    const {api, shot, revealed} = exportsFor(fixture, async () => [root], image);
    expect(await api.exportImage({id, shot, version:0, copy: false})).toBeTrue();
    expect(revealed).toEqual([join(root, `Dahlia-${shot}.${extension}`)]);
    expect([...readFileSync(revealed[0]!)]).toEqual([...image]);
  }
});

test("exports reject a crop change during folder selection or PNG conversion",async()=>{
  using fixture=new LibraryFixture();
  const {id,store,root}=fixture;
  const {api,shot,clipboard,revealed}=exportsFor(fixture,async()=>{
    store.editImage(id,shot,1,null,null,"");
    return [root];
  });
  const crop={left:0,top:0,right:0.5,bottom:1};
  store.editImage(id,shot,0,crop,Uint8Array.of(42),"");
  const request={id,shot,version:1};
  await api.exportImage({...request,copy:true});
  await expect(api.exportImage({...request,copy:false})).rejects.toThrow("変更");
  expect(await Bun.file(join(root,`Dahlia-${shot}.jpg`)).exists()).toBeFalse();
  await expect(api.exportImage({...request,copy:true})).rejects.toThrow("変更");
  const copying=api.exportImage({...request,version:2,copy:true});
  store.editImage(id,shot,2,crop,Uint8Array.of(43),"");
  await expect(copying).rejects.toThrow("変更");
  expect(clipboard).toEqual([[42,2]]);
  expect(revealed).toEqual([]);
});

test("shutdown reports a failed accepted export after the remaining writes settle",async()=>{
  const saves=localFileSaves();
  const gate=Promise.withResolvers<void>();
  const completed=saves.run(()=>gate.promise);
  const failed=saves.run(async()=>{throw new Error("disk full");});
  const draining=saves.shutdown();
  await expect(failed).rejects.toThrow("disk full");
  expect(saves.busy).toBeTrue();
  gate.resolve();
  await completed;
  expect(await draining).toBeTrue();
  expect(saves.busy).toBeFalse();
  await expect(saves.run(async()=>{})).rejects.toThrow("終了");
});

test("shutdown waits for queued meeting Markdown including its attachments",async()=>{
  using fixture=new LibraryFixture();
  const {id,store,root}=fixture;
  const {api,shot,saves}=exportsFor(fixture,async()=>[root]);
  store.documents.save({id,kind:"summary",base:null,body:`![図](dahlia://images/${shot})`});
  const gate=Promise.withResolvers<void>();
  const first=withSummaryImages(root,()=>gate.promise);
  const saved=api.saveExport({id,format:"markdown"});
  await Bun.sleep(0);
  const draining=saves.shutdown();
  gate.resolve();
  await first;
  expect(draining).toBeDefined();
  expect(await draining).toBeFalse();
  expect(saves.busy).toBeFalse();
  expect(await saved).toBeTrue();
  const body=readFileSync(join(root,"朝会.md"),"utf8");
  const path=body.match(/Dahlia-Images\/[a-f0-9]+\.jpg/)![0];
  expect(readFileSync(join(root,path))).toEqual(Buffer.from(jpeg));
});

test.each(["hidden","deleted"])("a meeting retains its notes without an empty reference-only summary (%s)",async mode=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  const {api,shot,revealed}=exportsFor(fixture,async()=>[fixture.root]);
  store.documents.save({id,kind:"summary",base:null,body:`![][a]\n\n[a]: dahlia://images/${shot}`});
  if (mode==="hidden") store.documents.annotate({id,shot,hidden:true,caption:""});
  else store.documents.deleteShots({id,shots:[{id:shot,version:0}]});
  await api.saveExport({id,format:"markdown"});
  const body=readFileSync(revealed[0]!,"utf8");
  expect(body).toContain("予算");
  expect(body).not.toContain("## 要約");
  expect(body).not.toContain("[a]:");
});

test("meeting Markdown resolves only summary embeds, never links copied into notes",async()=>{
  using fixture=new LibraryFixture();
  const {id,store,root}=fixture;
  const {api,shot,revealed}=exportsFor(fixture,async()=>[root]);
  const note=`![メモ](dahlia://images/${shot})`;
  store.edit({id,title:"朝会",note,only:"note"});
  store.documents.save({id,kind:"summary",base:null,body:`![予算](dahlia://images/${shot})`});
  await api.saveExport({id,format:"markdown"});
  const body=readFileSync(revealed[0],"utf8");
  const image=body.match(/!\[予算\]\((Dahlia-Images\/[a-f0-9]+\.jpg)\)/)![1];
  expect(readFileSync(join(root,image))).toEqual(Buffer.from(jpeg));
  expect(body).toContain("## メモ\n\n"+note);
  const before=readdirSync(join(root,"Dahlia-Images"));
  const second=store.addShot(id,testImage("png",3),2000);
  const key={id,kind:"summary"} as const;
  store.documents.save({...key,base:store.documents.current(key),body:`![追加](dahlia://images/${second})`});
  await expect(api.saveExport({id,format:"markdown"})).rejects.toThrow("同名");
  expect(readdirSync(join(root,"Dahlia-Images"))).toEqual(before);
  expect(readFileSync(revealed[0],"utf8")).toBe(body);
});

test("rich clipboard text detaches images while explicit Markdown and code examples keep their source",async()=>{
  using fixture=new LibraryFixture();
  const {api,shot,clipboard}=exportsFor(fixture,async()=>[]);
  const url="dahlia://images/"+shot;
  const example="`![例]("+url+")`";
  const markdown="![資料]("+url+") ![図][pic]\n\n[pic]: "+url+"\n\n"+example;
  const html="<p>資料 図</p>";
  await api.copySummary({markdown});
  await api.copySummary({markdown,html});
  await api.copySummary({markdown:"![]("+url+")",html});
  expect(clipboard).toEqual([markdown,html,"資料 図\n\n\n\n"+example,html,"Screenshot"]);
});

test("Docs and Slack clipboard fallback uses literal alt text and clears quoted shared URLs",async()=>{
  using fixture=new LibraryFixture();
  const {api,shot,clipboard}=exportsFor(fixture,async()=>[]);
  const markdown="> ![A & B 2.0][ref] [link][ref]\n>\n> [ref]:\n> dahlia://images/"+shot;
  await api.copySummary({markdown,html:"<p>copy</p>"});
  expect(clipboard[1]).toBe("> A & B 2.0 [link][ref]\n>\n> [ref]:\n> <>");
});

test("meeting Markdown withdraws an image hidden after composing the meeting",async()=>{
  using fixture=new LibraryFixture();
  const {id,store,root}=fixture;
  const {api,shot,revealed}=exportsFor(fixture,async()=>[root]);
  store.documents.save({id,kind:"summary",base:null,body:`![図](dahlia://images/${shot})`});
  const transcript=store.documents.transcript.bind(store.documents);
  store.documents.transcript=meeting=>{
    queueMicrotask(()=>store.documents.annotate({id,shot,hidden:true,caption:""}));
    return transcript(meeting);
  };
  await expect(api.saveExport({id,format:"markdown"})).rejects.toThrow("画像が変更");
  expect(revealed).toEqual([]);
  expect(readdirSync(root)).not.toContain("朝会.md");
  expect(readdirSync(join(root,"Dahlia-Images"))).toEqual([]);
});

test.each([true,false])("a failed save during quit confirmation belongs only to that attempt (%s)",async interrupt=>{
  const saves=localFileSaves();
  const pending=Promise.withResolvers<void>();
  const before=saves.run(()=>pending.promise);
  const choice=Promise.withResolvers<boolean>();
  const decision=saves.confirmQuit(()=>choice.promise);
  pending.reject(Error("disk full"));
  await expect(before).rejects.toThrow("disk full");
  await expect(saves.run(async()=>{throw Error("late");})).rejects.toThrow("late");
  choice.resolve(interrupt);
  expect(await decision).toBe(interrupt);
  expect(!!await saves.shutdown()).toBe(interrupt);
});

test("structured screenshot numbering is presentation only, unlike an authored label",async()=>{
  using fixture=new LibraryFixture();
  const {id,store,root}=fixture;
  const {api,shot,revealed}=exportsFor(fixture,async()=>[root]);
  const key={id,kind:"summary"} as const;
  store.documents.save({...key,base:null,body:"before"});
  store.summaryDocuments.correct(id,store.summaryDocuments.read(id).summary_version!,{
    schema_version:3,title:"朝会",sections:[{id:crypto.randomUUID(),heading:"",blocks:[
      {id:crypto.randomUUID(),type:"image",screenshot_id:shot,content:{text:""}}]}]});
  const page=store.documents.read(key);
  const target={id,current:page.current!};
  expect(store.summaryExports.markdown(target).body).toContain("![Screenshot 1]");
  store.documents.annotate({id,shot,hidden:true,caption:""});
  expect(store.summaryDocuments.forDisplay(page).summaryOnlyImages).toEqual([shot]);
  expect(()=>store.summaryExports.markdown(target)).toThrow("保存済み");
  await api.saveExport({id,format:"markdown"});
  expect(readFileSync(revealed[0]!,"utf8")).not.toContain("## 要約");
  const next=store.documents.save({...key,base:page.current,body:`![Screenshot 1](dahlia://images/${shot})`});
  expect(store.summaryDocuments.forDisplay(next).summaryOnlyImages).toBeUndefined();
  store.documents.annotate({id,shot,hidden:false,caption:""});
  expect(store.summaryExports.markdown({id,current:next.current!,revision:page.currentVersion}).body).toContain("![Screenshot 1]");
});

test("file requests acknowledge before selection and deliver each result to the initiating request",async()=>{
  using fixture=new LibraryFixture();
  const {id,root,store}=fixture;
  const current=store.documents.save({id,kind:"summary",body:"late",base:null}).current!;
  const picker=Promise.withResolvers<string[]>();
  let calls=0;
  const {api,shot}=exportsFor(fixture,async()=>{
    if (++calls===1) return picker.promise;
    if (calls===2) return [];
    throw Error("unavailable");
  });
  const host=fileTransport(api,result=>client.finish(result));
  const client=fileOperations(async request=>{host.startFileOperation(request);});
  const saving=client.requests.saveSummaryFile({id,current});
  expect(calls).toBe(1);
  expect(store.summaryExports.destination({id,current})).toBeNull();
  expect(await client.requests.exportImage({id,shot,version:0,copy:false})).toBeFalse();
  await expect(client.requests.saveExport({id,format:"markdown"})).rejects.toThrow("unavailable");
  picker.resolve([root]);
  const saved=await saving;
  expect(saved!.name).toBe("Summary-朝会.md");
  expect(await api.summaryFile({id,current})).toEqual(saved);
});
