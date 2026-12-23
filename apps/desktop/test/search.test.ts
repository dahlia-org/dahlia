import { expect, test } from "bun:test";
import { defaultWeights, checkedWeights, searchTerms } from "../src/contract/search";
import { sidebarPageSize } from "../src/contract/library";
import { LibraryFixture } from "./fixtures/library";

test("old custom rankings keep every existing weight when description and tag search is added", () => {
  const {labels, ...legacy} = defaultWeights;
  expect(checkedWeights({...legacy, title:2, image:0})).toEqual({...legacy, title:2, image:0, labels});
});

test("sidebar projects match only names, preserve normalized evidence and stay independent of meeting text", async () => {
  using fixture = new LibraryFixture();
  const {store, id} = fixture;
  const project = store.library.project({name: "ＡＢＣ　ｶﾞｲﾄﾞ", instructions: "confidential"});
  store.library.project({name: "履歴 ABC ガイド", instructions: ""});
  store.library.organize({id, projects: [project]});
  const query = "abc ガイド";
  const page = await store.library.searchInteractive({query}, undefined, undefined, {});
  expect(page.items).toEqual([]);
  expect(page.projects?.items[0]).toEqual({id: project, name: "ＡＢＣ　ｶﾞｲﾄﾞ", matchText: "ＡＢＣ"});
  expect(page.projects?.items).toHaveLength(2);
  expect((await store.library.searchInteractive({query: "confidential"}, undefined, undefined, {})).projects?.items).toEqual([]);
  for (const filter of [{project}, {from: 0}, {until: 5000}, {favorite: true}, {series: "weekly"}, {trash: true}]) {
    expect((await store.library.searchInteractive({query, ...filter}, undefined, undefined, {})).projects).toBeUndefined();
  }
  expect((await store.library.searchInteractive({query})).projects).toBeUndefined();
  expect((await store.library.searchPublished({query}, {}, new AbortController().signal)).projects).toBeUndefined();
});

test("sidebar ranks each visible image independently and requires every term in that single image", async () => {
  using fixture = new LibraryFixture();
  const {store, id, other} = fixture;
  function add(meeting: string, caption: string, recognized: string, hidden = false) {
    const shot = store.addShot(meeting, Uint8Array.of(1), 2000);
    store.documents.annotate({id: meeting, shot, caption, hidden});
    store.editImage(meeting, shot, 0, null, null, recognized);
    return shot;
  }
  const ocr = add(id, "", "ＡＢＣ 計画");
  const mixed = add(id, "計画", "abc");
  const caption = add(id, "ABC 計画", "");
  add(id, "", "abc 計画", true);
  add(other, "abc", "");
  add(other, "", "計画");
  const query = "abc 計画";
  const page = await store.library.searchInteractive({query}, undefined, undefined, {});
  expect(page.items).toHaveLength(2);
  expect(page.images?.items.map(hit => hit.shot)).toEqual([ocr, mixed, caption]);
  expect(page.images?.items[0]).toMatchObject({id, title: "朝会", source: "ocr", matchText: "ＡＢＣ", captured: 2000});
  expect(page.images?.items[2]).toMatchObject({source: "caption", excerpt: "ABC 計画"});
  const withoutImages = await store.library.searchInteractive({query}, {...defaultWeights, image: 0}, undefined, {});
  expect(withoutImages.items).toEqual([]);
  expect(withoutImages.images).toEqual(page.images);
  expect((await store.library.searchInteractive({query})).images).toBeUndefined();
  expect((await store.library.searchPublished({query}, {}, new AbortController().signal)).images).toBeUndefined();
  expect((await store.library.searchInteractive({query, from: 1500}, undefined, undefined, {})).images?.items).toEqual([]);
  const project = store.library.project({name: "計画", instructions: ""});
  store.library.organize({id, favorite: true, projects: [project]});
  expect((await store.library.searchInteractive({query, project, favorite: true}, undefined, undefined, {})).images).toEqual(page.images);
  store.library.organize({id, trashed: true});
  expect((await store.library.searchInteractive({query}, undefined, undefined, {})).images?.items).toEqual([]);
  expect((await store.library.searchInteractive({query, trash: true}, undefined, undefined, {})).images).toBeUndefined();
});

test("sidebar pages projects and equal-time images without affecting meeting pagination", async () => {
  using fixture = new LibraryFixture();
  const {store, id} = fixture;
  const shots = [], projects = [];
  for (let index = 0; index < 67; index++) {
    const shot = store.addShot(id, Uint8Array.of(1), 3000);
    store.documents.annotate({id, shot, caption: "資料", hidden: false});
    shots.unshift(shot);
    projects.push(store.library.project({name: `資料 ${String(index).padStart(2, "0")}`, instructions: ""}));
  }
  const filter = {query: "資料"};
  const first = await store.library.searchInteractive(filter, undefined, undefined, {});
  const next = await store.library.searchInteractive(filter, undefined, undefined, {imageOffset: sidebarPageSize, projectOffset: sidebarPageSize});
  expect(first.items).toEqual(next.items);
  expect(first.images?.more && first.projects?.more).toBeTrue();
  expect(next.images?.more || next.projects?.more).toBeFalse();
  expect([...first.images!.items, ...next.images!.items].map(hit => hit.shot)).toEqual(shots);
  expect([...first.projects!.items, ...next.projects!.items].map(hit => hit.id)).toEqual(projects);
  await expect(store.library.searchInteractive(filter, undefined, undefined, {imageOffset: -1})).rejects.toThrow();
  const controller = new AbortController();
  const pending = store.library.searchInteractive(filter, undefined, controller.signal, {});
  controller.abort();
  await expect(pending).rejects.toThrow();
});

test("ranked search normalizes width, keeps original text and intersects fields before paging", async () => {
  using fixture = new LibraryFixture();
  const {store, id, other} = fixture;
  store.edit({id, title: "ＡＢＣ予算", note: "来週の計画"});
  store.edit({id: other, title: "定例", note: "計画と ABC 予算"});
  const filter = {query: "abc　計画 ABC"};
  const page = await store.library.searchInteractive(filter);
  expect(page.items.map(item => item.id)).toEqual([id, other]);
  expect(page.items[0]).toMatchObject({matched: "title", matchText: "ＡＢＣ", excerpt: "ＡＢＣ予算"});
  expect(store.library.search({...filter, offset: 1}).items.map(item => item.id)).toEqual([other]);
  expect(store.library.search(filter, "published").items).toEqual([]);
  expect(store.library.search({query: "abc"}, "published").items).toEqual([{id, title: "ＡＢＣ予算", created: 1000}]);
  const custom = await store.library.searchInteractive(filter, {...defaultWeights, title: 0});
  expect(custom.items.map(item => item.id)).toEqual([other]);
});

test("visible screenshot and speech hits retain jump targets without returning hidden content", () => {
  using fixture = new LibraryFixture();
  const {store, id} = fixture;
  const shot = store.addShot(id, Uint8Array.of(1), 2000);
  store.documents.annotate({id, shot, caption: "Ｇｏａｌ 図解", hidden: false});
  expect(store.library.search({query: "goal"}).items[0]).toMatchObject({id, shot, matched: "image", matchText: "Ｇｏａｌ"});
  store.documents.annotate({id, shot, caption: "Ｇｏａｌ 図解", hidden: true});
  expect(store.library.search({query: "goal"}).items).toEqual([]);
  const {recording} = store.beginRecording(id);
  store.recordings.saveTranscript(recording, [{source: "mic", startMs: 0, endMs: 500, text: "次はｶﾞｲﾄﾞの説明です"}]);
  const [hit] = store.library.search({query: "ガイド 説明"}).items;
  expect(hit).toMatchObject({matched: "transcript", matchText: "ｶﾞｲﾄﾞ"});
  expect(store.locateLine(id, hit!.matchText!)).toMatchObject({recording, ordinal: 0, offset: 2});
  expect(store.library.search({query: "ガイド"}, "published").items).toEqual([]);
});

test("invalid weights fall back without resetting other fields and searches can be superseded", async () => {
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const zeros = Object.fromEntries(Object.keys(defaultWeights).map(key => [key, 0]));
  expect(checkedWeights(zeros)).toEqual(defaultWeights);
  expect(checkedWeights({...defaultWeights, image: -1})).toEqual(defaultWeights);
  expect(() => searchTerms(Array.from({length: 17}, (_, index) => index).join(" "))).toThrow("16");
  store.preferences.save({...store.preferences.read(), customRanking: true, theme: "dark", searchWeights: {...defaultWeights, title: 11}});
  expect(store.preferences.read()).toMatchObject({theme: "dark", customRanking: true, searchWeights: defaultWeights});
  for (let index = 0; index < 18; index++) store.materialize({id: crypto.randomUUID(), title: "会議", note: "", created: index});
  const controller = new AbortController();
  const pending = store.library.searchInteractive({query: "会議"}, defaultWeights, controller.signal);
  controller.abort();
  await expect(pending).rejects.toThrow();
});
