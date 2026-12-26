import { expect, test } from "bun:test";
import { join } from "node:path";
import type { OpenAnalyzer, SearchAnalyzer } from "../src/contract/search-dictionary";
import { LibraryFixture, testImage } from "./fixtures/library";
import { localMCP } from "../src/main/local-mcp";
import { queryMeetings } from "../src/main/meeting-tools";
import { queryScreenshots } from "../src/main/mcp-images";
import { defaultWeights } from "../src/contract/search";

const initial = {system: null, user: null};
const custom = {system: "local", user: null};
const signal = () => new AbortController().signal;

const tokenize: SearchAnalyzer["tokenize"] = async fields => fields.map(text =>
  [...text.matchAll(/\S+/gu)].map(match => {
    const start = Buffer.byteLength(text.slice(0, match.index));
    return {word: match[0].replace("決めた", "決める"), start, end: start + Buffer.byteLength(match[0])};
  }));
const open: OpenAnalyzer = async () => ({tokenize, close() {}});

test("reopening preserves the active dictionary, pending selection or source", async () => {
  using fixture = new LibraryFixture();
  const {store, id} = fixture;
  store.searchIndex.start(open);
  await store.searchIndex.rebuild(custom, signal());
  store.searchIndex.select("pending");
  fixture.reopen();
  const index = fixture.store.searchIndex;
  index.start(open);
  expect(index.selection()).toEqual(custom);
  expect(index.preferred()).toBe("pending");
  expect((await index.query("朝会"))?.lookup(id, "title", "朝会")).toMatchObject({term: "朝会", counts: [1]});
  expect(fixture.store.details(id).meeting?.note).toBe("予算");
});

test("short fields share an analyzer request but keep separate offsets and visibility", async () => {
  using fixture = new LibraryFixture();
  const {store, id} = fixture;
  const title = "🌸 予算案", note = "決めた 予算案 予算案";
  store.edit({id, title, note});
  const requests: string[][] = [];
  store.searchIndex.start(async () => ({async tokenize(fields) {
    requests.push(fields);
    return tokenize(fields);
  }, close() {}}));
  const hits = await store.searchIndex.query("予算");
  expect(requests.filter(fields => fields.includes(title) || fields.includes(note))).toEqual([[title, note]]);
  expect(hits?.lookup(id, "title", title)).toMatchObject({index: 3, counts: [1]});
  expect(hits?.lookup(id, "note", note)).toMatchObject({index: 4, counts: [2]});
  expect((await store.searchIndex.query("予算", "published"))?.lookup(id, "note", note)).toBeUndefined();

  const long = "a".repeat(8191) + "🌸 予算案";
  store.edit({id, title, note: long});
  const updated = await store.searchIndex.query("予算");
  expect(updated?.lookup(id, "note", long)).toMatchObject({term: "予算案", index: 8194, counts: [1]});
  expect(requests.every(fields => fields.join("").length <= 8192)).toBe(true);
});

test("a prefix sums frequencies across distinct words and chunks and keeps the first matching span", async () => {
  using fixture = new LibraryFixture();
  const {store, id} = fixture;
  const note = "予算案 予算 予算案\n".repeat(1000);
  store.edit({id, title: "朝会", note});
  store.searchIndex.start(open);
  expect((await store.searchIndex.query("予算"))?.lookup(id, "note", note)).toMatchObject({term: "予算案", index: 0, counts: [3000]});
});

test("public meeting and image cursors expire on enqueue, projection and generation changes", async () => {
  using fixture = new LibraryFixture();
  const {store, id, other} = fixture;
  const index = store.searchIndex;
  index.start(open);
  for (const meeting of [id, other]) {
    store.edit({id: meeting, title: "予算", note: ""});
    const shot = store.addShot(meeting, testImage(), 0);
    store.documents.annotate({id: meeting, shot, caption: "予算", hidden: false});
  }
  const args = {query: "予算", limit: 1};
  const first = async () => JSON.parse((await queryMeetings(store, args, signal())).content[0]!.text).next_cursor;
  const cursor = await first();
  const images = JSON.parse((await queryScreenshots(store, args, signal())).content[0]!.text).next_cursor;
  expect(typeof cursor).toBe("string");
  expect(typeof images).toBe("string");
  await queryMeetings(store, {...args, cursor}, signal());
  await queryScreenshots(store, {...args, cursor: images}, signal());
  const before = index.revision();
  store.edit({id, title: "予算改訂", note: ""});
  const pending = index.revision();
  expect(pending).toBeGreaterThan(before);
  await expect(queryMeetings(store, {...args, cursor}, signal())).rejects.toThrow("Invalid cursor");
  await expect(queryScreenshots(store, {...args, cursor: images}, signal())).rejects.toThrow("Invalid cursor");
  const next = await first();
  expect(index.revision()).toBeGreaterThan(pending);
  await index.rebuild(custom, signal());
  await expect(queryMeetings(store, {...args, cursor: next}, signal())).rejects.toThrow("Invalid cursor");
});

test("first pages observe source edits during analyzer startup but can drain unchanged postings", async () => {
  using fixture = new LibraryFixture();
  const {store, id} = fixture;
  const shot = store.addShot(id, testImage(), 0);
  store.documents.annotate({id, shot, caption: "決めた", hidden: false});
  const ready = Promise.withResolvers<void>();
  store.searchIndex.start(async (...args) => {
    await ready.promise;
    return open(...args);
  });
  const meetings = queryMeetings(store, {query: "朝会"}, signal());
  const images = queryScreenshots(store, {query: "決める"}, signal());
  store.documents.annotate({id, shot, caption: "決めた", hidden: true});
  store.library.organize({id, trashed: true});
  ready.resolve();
  for (const outcome of await Promise.allSettled([meetings, images])) {
    expect(outcome).toMatchObject({status: "rejected", reason: {message: expect.stringContaining("Unavailable")}});
  }
  store.library.organize({id, trashed: false});
  store.documents.annotate({id, shot, caption: "決めた", hidden: false});
  const source = store.searchIndex.sourceRevision();
  expect((await queryScreenshots(store, {query: "決める"}, signal())).content[0]!.text).toContain(shot);
  expect(store.searchIndex.sourceRevision()).toBe(source);
});

test("an isolated image error exhausts five tries but does not block meeting search or cleanup", async () => {
  using fixture = new LibraryFixture();
  const {store, id} = fixture;
  const shot = store.addShot(id, testImage(), 0);
  store.documents.annotate({id, shot, caption: "不正画像", hidden: false});
  let failed = 0;
  const index = store.searchIndex;
  index.start(async () => ({async tokenize(fields) {
    if (fields.includes("不正画像")) { failed++; throw new Error("bad image"); }
    return tokenize(fields);
  }, close() {}}));
  expect(await index.query("朝会")).toBeDefined();
  expect(await index.query("朝会", "published")).toBeDefined();
  await expect(index.query("不正", "images")).rejects.toThrow("検索索引");
  expect(failed).toBe(5);
  expect(index.progress().failed).toBe(1);
  store.documents.annotate({id, shot, caption: "不正画像", hidden: true});
  expect(await index.query("不正", "images")).toBeUndefined();
  expect(index.progress().failed).toBe(0);
});

test("concurrent searches replace a lost analyzer once and never close its replacement", async () => {
  using fixture = new LibraryFixture();
  const index = fixture.store.searchIndex;
  const slow = Promise.withResolvers<void>();
  index.start(open);
  await index.query("朝会");
  let launches = 0, closes = 0;
  index.start(async () => {
    const first = ++launches === 1;
    return {async tokenize(fields) {
      if (first && fields.includes("予算")) await slow.promise;
      if (first && (fields.includes("予算") || fields.includes("朝会"))) throw new Error("lost analyzer");
      return tokenize(fields);
    }, close() { closes++; }};
  });
  const pending = index.query("予算");
  expect(await index.query("朝会")).toBeDefined();
  slow.resolve();
  expect(await pending).toBeDefined();
  expect(launches).toBe(2);
  expect(closes).toBe(1);
});

test("a query cannot retry broken analysis indefinitely or restart after cancellation", async () => {
  using fixture = new LibraryFixture();
  const index = fixture.store.searchIndex;
  let attempts = 0;
  const request = new AbortController();
  index.start(async () => ({async tokenize(fields) {
    if (fields.includes("中止する")) request.abort();
    if (fields.includes("中止する") || fields.includes("失敗する")) {
      attempts++;
      throw new Error("lost analyzer");
    }
    return tokenize(fields);
  }, close() {}}));
  await expect(index.query("失敗する")).rejects.toThrow("lost analyzer");
  await expect(index.query("中止する", "all", request.signal)).rejects.toThrow();
  expect(attempts).toBe(3);
});

test("a missing active dictionary does not relaunch for every field, lose pending work or block cleanup and repair", async () => {
  using fixture = new LibraryFixture();
  const {store, id} = fixture;
  const index = store.searchIndex;
  const project = store.library.project({name: "開発室", instructions: ""});
  index.start(open);
  await index.rebuild(custom, signal());
  expect(await index.query("開発")).toBeDefined();
  index.close();
  store.edit({id, title: "本日", note: "残す"});
  store.library.removeProject(project);
  let launches = 0;
  index.start(async (selection, request) => {
    if (!selection.system) return open(selection, request);
    launches++;
    throw new Error("missing");
  });
  for (const query of ["開発", "予算", "確認"]) await expect(index.query(query)).rejects.toThrow("検索索引");
  const deadline = Date.now() + 1000;
  while (index.progress().remaining > 1 && Date.now() < deadline) await Bun.sleep(5);
  expect(index.progress()).toMatchObject({remaining: 1, failed: 0, unavailable: true});
  expect(launches).toBe(1);
  await index.rebuild(initial, signal());
  expect(index.progress()).toEqual({remaining: 0, failed: 0, rebuilding: false});
  expect(await index.query("本日")).toBeDefined();
  expect(await index.query("開発")).toBeUndefined();
});

test("the sidebar, ranking evaluation and MCP share lemmas without publishing private fields or hidden images", async () => {
  using fixture = new LibraryFixture();
  const {store, id, other} = fixture;
  store.preferences.save({...store.preferences.read(), mcp: "read"});
  store.searchIndex.start(open);
  store.edit({id, title: "朝会", note: "決めた"});
  store.documents.save({id: other, kind: "summary", base: null, body: "費用 決めた"});
  const project = store.library.project({name: "決めた", instructions: ""});
  const shot = store.addShot(id, testImage(), 1234);
  store.editImage(id, shot, 0, null, null, "決めた");
  store.documents.annotate({id, shot, caption: "予算案", hidden: false});
  const query = "決める";
  const page = await store.library.searchInteractive({query}, undefined, undefined, {});
  expect(page.projects?.items).toEqual([{id: project, name: "決めた", matchText: "決めた"}]);
  expect(page.images?.items[0]).toMatchObject({shot, source: "ocr", matchText: "決めた"});
  expect(page.items).toContainEqual(expect.objectContaining({id, matched: "note", matchText: "決めた"}));
  expect((await store.library.searchInteractive({query}, {...defaultWeights, image: 0, note: 0})).items.map(hit => hit.id)).toEqual([other]);
  expect((await store.searchBenchmark.run(false, defaultWeights, signal())).status).toBe("ready");
  const respond = localMCP(store, () => {});
  async function call(name: string, query: string) {
    const body = JSON.stringify({jsonrpc: "2.0", id: 1, method: "tools/call", params: {name, arguments: {query}}});
    return JSON.parse(JSON.parse((await respond(body, false))!).result.content[0].text);
  }
  expect((await call("query_meetings", query)).meetings).toMatchObject([{id: other}]);
  expect((await call("query_screenshots", "決める 予算")).screenshots).toMatchObject([{id: shot}]);
  store.documents.annotate({id, shot, caption: "予算案", hidden: true});
  expect((await call("query_screenshots", query)).screenshots).toEqual([]);
  store.library.organize({id: other, trashed: true});
  expect((await call("query_meetings", query)).meetings).toEqual([]);
});

test("aborting a search does not interrupt background indexing and closing during a rebuild preserves the old index", async () => {
  using fixture = new LibraryFixture();
  const index = fixture.store.searchIndex;
  const paused = Promise.withResolvers<void>(), resumed = Promise.withResolvers<void>();
  index.start(async () => ({async tokenize(fields) {
    if (fields.includes("朝会")) { paused.resolve(); await resumed.promise; }
    return tokenize(fields);
  }, close() { resumed.resolve(); }}));
  await paused.promise;
  const request = new AbortController();
  const query = index.query("予算", "all", request.signal);
  await Bun.sleep(1);
  request.abort();
  await expect(query).rejects.toThrow();
  resumed.resolve();
  expect(await index.query("予算")).toBeDefined();
  const entered = Promise.withResolvers<void>(), stop = Promise.withResolvers<void>();
  index.start(async () => ({async tokenize(fields) { entered.resolve(); await stop.promise; return tokenize(fields); }, close() { stop.resolve(); }}));
  const rebuilding = index.rebuild(custom, signal());
  await entered.promise;
  const restored = fixture.reopen().searchIndex;
  restored.start(open);
  await expect(rebuilding).rejects.toThrow();
  expect(restored.selection()).toEqual(initial);
  expect(await restored.query("予算")).toBeDefined();
  await restored.rebuild(custom, signal());
  expect(restored.selection()).toEqual(custom);
});

test("the index resolves UTF-8 spans, counts repeated lemmas and expands only the last prefix", async () => {
  using fixture = new LibraryFixture();
  const {store, id} = fixture;
  const title = "🌸 決めた 決める 予算案";
  store.edit({id, title, note: "草稿"});
  const index = store.searchIndex;
  index.start(open);
  const matches = await index.query("決める 予算");
  expect(matches?.lookup(id, "title", title)).toMatchObject({term: "決めた", index: 3, counts: [2, 1]});
  expect(matches?.lookup(id, "title", title + "改")).toBeUndefined();
  expect(await index.query("予算 決める")).toBeUndefined();
  expect(await index.query("草稿", "published")).toBeUndefined();
  expect((await index.query("草稿"))?.lookup(id, "note", "草稿")).toBeDefined();
  store.edit({id, title: "変更", note: ""});
  expect(await index.query("決める")).toBeUndefined();
  expect(await index.query("草稿")).toBeUndefined();
  expect(index.progress()).toEqual({remaining: 0, failed: 0, rebuilding: false});
});

test("project removal and screenshot visibility invalidate their own search projections", async () => {
  using fixture = new LibraryFixture();
  const {store, id} = fixture;
  const index = store.searchIndex;
  index.start(open);
  const project = store.library.project({name: "会議準備", instructions: "秘密"});
  const shot = store.addShot(id, testImage(), 3000);
  store.editImage(id, shot, 0, null, null, "投影資料");
  expect((await index.query("会議"))?.lookup(project, "name", "会議準備")).toBeDefined();
  expect(await index.query("秘密")).toBeUndefined();
  expect((await index.query("投影", "images"))?.lookup(shot, "ocr", "投影資料")).toBeDefined();
  expect(await index.query("投影", "published")).toBeUndefined();
  store.documents.annotate({id, shot, caption: "画面", hidden: true});
  store.library.removeProject(project);
  expect(await index.query("会議")).toBeUndefined();
  expect(await index.query("投影")).toBeUndefined();
  store.documents.annotate({id, shot, caption: "画面", hidden: false});
  expect(await index.query("画面", "images")).toBeDefined();
});

test("writes during reindexing replace stale jobs before switching, including after a second rebuild and restart", async () => {
  using fixture = new LibraryFixture();
  const {store, id} = fixture;
  const index = store.searchIndex;
  const entered = Promise.withResolvers<void>(), resume = Promise.withResolvers<void>();
  index.start(async selection => selection.system ? {
    async tokenize(fields) {
      if (fields.includes("朝会")) { entered.resolve(); await resume.promise; }
      return tokenize(fields);
    }, close() {},
  } : open(selection, signal()));
  expect(await index.query("朝会")).toBeDefined();
  index.select(custom.system);
  const rebuilding = index.rebuild(custom, signal());
  await entered.promise;
  expect(index.selection()).toEqual(initial);
  expect(await index.query("朝会")).toBeDefined();
  store.edit({id, title: "改訂後", note: ""});
  resume.resolve();
  await rebuilding;
  expect(index.selection()).toEqual(custom);
  expect(await index.query("朝会")).toBeUndefined();
  expect(await index.query("改訂")).toBeDefined();
  await index.rebuild(initial, signal());
  expect(await index.query("改訂")).toBeDefined();
  const restored = fixture.reopen().searchIndex;
  restored.start(open);
  expect(restored.selection()).toEqual(initial);
  expect(restored.preferred()).toBe(custom.system);
  expect(restored.progress().remaining).toBe(0);
  expect(await restored.query("改訂")).toBeDefined();
});

test("cancellation and unreadable dictionaries keep the live generation searchable", async () => {
  using fixture = new LibraryFixture();
  const index = fixture.store.searchIndex;
  const entered = Promise.withResolvers<void>(), resume = Promise.withResolvers<void>();
  index.start(async (selection, request) => {
    if (selection.user) throw new Error("invalid");
    if (!selection.system) return open(selection, request);
    return {async tokenize(fields) { entered.resolve(); await resume.promise; return tokenize(fields); }, close() { resume.resolve(); }};
  });
  await expect(index.rebuild({...initial, user: "bad"}, signal())).rejects.toThrow("invalid");
  const controller = new AbortController();
  const rebuilding = index.rebuild(custom, controller.signal);
  await entered.promise;
  controller.abort();
  await expect(rebuilding).rejects.toThrow();
  expect(index.selection()).toEqual(initial);
  expect(await index.query("予算")).toBeDefined();
  expect(index.progress().rebuilding).toBeFalse();
});
