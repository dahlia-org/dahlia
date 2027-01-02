import { expect, test } from "bun:test";
import { DocumentCore } from "../lib/documents/core";
import { LibraryFixture } from "./fixtures/library";

test("offline reopen retains tied meeting pages, rich notes and each image hit", async () => {
  using fixture = new LibraryFixture();
  const {store, id} = fixture;
  const meetings = [fixture.other, id];
  for (let i = 0; i < 199; i++) {
    const key = crypto.randomUUID();
    store.materialize({id:key, title:"訪問 " + i, created:3000, note:""});
    meetings.unshift(key);
  }
  const note = "議事録の本文。".repeat(1000) + "展示予算";
  const core = new DocumentCore();
  core.insertText(note, () => crypto.randomUUID());
  const checkpoint = core.checkpoint();
  core.destroy();
  store.edit({id, title:"訪問記録", note, checkpoint});
  const shots = [];
  for (let i = 0; i < 41; i++) {
    const shot = store.addShot(id, Uint8Array.of(1), 4000);
    store.documents.annotate({id, shot, caption:"現地写真", hidden:false});
    shots.unshift(shot);
  }
  const reopened = fixture.reopen();
  expect(reopened.details(id).meeting).toMatchObject({note, checkpoint});
  const search = (query:string, offset = 0, imageOffset = 0) =>
    reopened.library.searchInteractive({query, offset}, undefined, undefined, {imageOffset});
  const pages = await Promise.all([0,100,200].map(offset => search("", offset)));
  expect(pages.map(page => page.more)).toEqual([true,true,false]);
  expect(pages.flatMap(page => page.items.map(row => row.id))).toEqual(meetings);
  expect((await search("展示予算")).items.map(row => row.id)).toEqual([id]);
  const photos = [await search("現地写真"), await search("現地写真",0,40)];
  expect(photos.flatMap(page => page.images!.items.map(row => row.shot))).toEqual(shots);
});
