import { expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { exampleCanvas } from "../src/contract/canvas";
import { canvasImages } from "../src/main/canvas-image";
import { exportRequests } from "../src/main/export-requests";
import { writeExport, type ExportFile } from "../src/platform/export";
import { LibraryFixture, testImage } from "./fixtures/library";

const jpeg = testImage("jpeg");

function exportsFor({store, id}: LibraryFixture, chooseDirectory: () => Promise<string[]>, image = jpeg) {
  const revealed: string[] = [];
  const clipboard: (string | number[])[] = [];
  const shot = store.addShot(id, image, 1000);
  const revision = store.documents.save({id, kind: "canvas", body: JSON.stringify(exampleCanvas), base: null}).current!;
  const api = exportRequests({
    store, chooseDirectory,
    snapshotCanvas: canvasImages(store, async () => ({mimeType: "image/png", data: "Aw==", width: 1, height: 1})),
    png: async jpeg => Uint8Array.of(...jpeg, 2),
    clipboardWriteImage: bytes => { clipboard.push([...bytes]); },
    clipboardWriteText: text => { clipboard.push(text); },
    copySummary: ({html, markdown}) => { clipboard.push(html, markdown); },
    openInObsidian: async () => false,
    showItemInFolder: path => { revealed.push(path); },
  });
  return {api, revealed, clipboard, shot, revision};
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
