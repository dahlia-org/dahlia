import { expect, test } from "bun:test";
import { sidebarPageSize } from "../src/contract/library";
import { searchFacetLimit, type TagLookup } from "../src/contract/search";
import { LibraryFixture } from "./fixtures/library";

const labels = (...tags: string[]) => ({expected: null, description: "", tags});

test("sidebar combines project and tag groups without duplicating meetings or admitting unrelated images and chats", async () => {
  using fixture = new LibraryFixture();
  const {store, id, other} = fixture;
  const {library, assistant} = store;
  const projects = ["開発", "事業"].map(name => library.project({name, instructions: ""}));
  library.organize({id, projectId: projects[0]!, labels: labels("ＡＢＣ", "ｶﾞｲﾄﾞ"), favorite: true});
  library.organize({id: other, projectId: projects[1]!, labels: labels("abc def")});
  for (const meeting of [id, other]) {
    const shot = store.addShot(meeting, Uint8Array.of(1), 3000);
    store.documents.annotate({id: meeting, shot, caption: "参考資料", hidden: false});
    assistant.append({id: meeting}, undefined, "user", "参考資料");
  }
  assistant.append({id: "", scope: "personal"}, undefined, "user", "参考資料");
  const tags = ["abc", "ガイド", "別のタグ"];
  const query = "資料";
  const filtered = await library.searchInteractive({projects, tags, query}, undefined, undefined, {});
  expect(filtered.items.map(item => item.id)).toEqual([id]);
  expect(filtered.images?.items.map(item => item.id)).toEqual([id]);
  expect(filtered.projects).toBeUndefined();
  expect(library.search({projects}).items.map(item => item.id)).toEqual([other, id]);
  expect(library.search({projects: [projects[0]!], tags: ["abc def"]}).items).toEqual([]);
  expect(library.search({tags: ["abc def", "ガイド"], favorite: true}).items.map(item => item.id)).toEqual([id]);
  expect(library.search({tags, from: 1001}).items).toEqual([]);
  expect((await assistant.searchChats({query, projects})).items).toHaveLength(2);
  expect((await assistant.searchChats({query, projects: [projects[0]!, "missing"]})).items.map(hit => hit.target.id)).toEqual([id]);
  library.organize({id, trashed: true});
  expect(library.search({projects, tags}).items).toEqual([]);
  expect(library.search({projects, tags, trash: true}).items.map(item => item.id)).toEqual([id]);
  expect((await assistant.searchChats({query, projects})).items.map(hit => hit.target.id)).toEqual([other]);
});

test("tag suggestions use saved spelling, honor trash and never require fetching the whole catalog", async () => {
  using fixture = new LibraryFixture();
  const {store: {library}, id, other} = fixture;
  const many = Array.from({length: sidebarPageSize + 4}, (_, index) => `新規 ${index}`);
  library.organize({id, labels: labels("ＡＢＣ", "旧版")});
  library.organize({id: other, labels: labels("abc", ...many)});
  expect(await library.searchTags({query: ""})).toEqual({items: ["abc", ...many.slice(0, sidebarPageSize - 1)], more: true});
  expect(await library.searchTags({exact: ["abc", "ＡＢＣ", "旧版", "未知"]})).toEqual({items: ["abc", "旧版"], more: false});
  expect(await library.searchTags({query: "規 ４３"})).toEqual({items: ["新規 43"], more: false});
  library.organize({id, trashed: true});
  expect((await library.searchTags({exact: ["旧版"]})).items).toEqual([]);
  expect((await library.searchTags({query: "", trash: true})).items).toEqual(["ＡＢＣ", "旧版"]);
  const expected = library.metadata(other).labels!.revision;
  library.organize({id: other, labels: {...labels("更新"), expected}});
  const reopened = fixture.reopen().library;
  expect((await reopened.searchTags({query: ""})).items).toEqual(["更新"]);
  expect(reopened.search({tags: ["abc"]}).items).toEqual([]);
});

test("tag filtering advances across empty batches and applies offsets only to matching rows", async () => {
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const expected = [];
  for (let index = 0; index < 145; index++) {
    const id = crypto.randomUUID();
    store.materialize({id, title: "会議", created: 4100, note: ""});
    if (index >= 104) continue;
    store.library.organize({id, labels: labels("対象")});
    expected.unshift(id);
  }
  for (const query of ["", "会議"]) {
    const filter = {tags: ["対象"], query};
    const first = await store.library.searchInteractive(filter);
    expect(first.more).toBeTrue();
    const next = await store.library.searchInteractive({...filter, offset: 100});
    expect(next.more).toBeFalse();
    const ids = [...first.items, ...next.items].map(item => item.id);
    expect(new Set(ids)).toEqual(new Set(expected));
    expect(ids).toHaveLength(expected.length);
    if (!query) expect(ids).toEqual(expected);
  }
  const signal = AbortSignal.abort();
  await expect(store.library.searchTags({query: ""}, signal)).rejects.toThrow();
  await expect(store.library.searchInteractive({tags: ["対象"]}, undefined, signal)).rejects.toThrow();
});

test("invalid or oversized facets fail rather than expanding the search", async () => {
  using fixture = new LibraryFixture();
  const {library, assistant} = fixture.store;
  const many = Array(searchFacetLimit + 1).fill("name");
  for (const filter of [{projects: many}, {project: "one", projects: ["two"]}, {projects: [""]}, {projects: null as unknown as string[]}]) {
    expect(() => library.search(filter)).toThrow("検索条件");
    await expect(assistant.searchChats({query: "資料", ...filter})).rejects.toThrow("検索条件");
  }
  for (const tags of [many, ["\n"], ["a".repeat(121)]]) {
    expect(() => library.search({tags})).toThrow("検索条件");
    await expect(library.searchTags({exact: tags})).rejects.toThrow("検索条件");
  }
  for (const invalid of [{}, {exact: undefined}, {query: "", exact: ["abc"]}, {query: "\n"}, {query: "", trash: 1}]) {
    await expect(library.searchTags(invalid as TagLookup)).rejects.toThrow("検索条件");
  }
});
