import { expect, test } from "bun:test";
import { chmodSync, existsSync, mkdirSync, readFileSync, realpathSync, statSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { nativeHelper } from "../native";
import { locationAlias } from "../src/contract/chat-files";
import type { Completion } from "../src/contract/provider";
import { Assistant } from "../src/main/assistant";
import { chatFileAccess } from "../src/main/chat-file-access";
import { chatFileTools } from "../src/main/chat-file-tools";
import { ToolReviews } from "../src/main/tool-reviews";
import { nativeChatFiles, type FileOperation } from "../src/platform/chat-files";
import { chatFileGrants } from "../src/storage/chat-file-grants";
import { assistantService } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";

const selection = {identity: "123", directory: true};
const work = {location: "work", path: "visit.md"};

function documents(fixture: LibraryFixture, perform?: FileOperation) {
  const home = realpathSync(fixture.root);
  const path = join(home, "Documents");
  mkdirSync(path);
  const file = join(path, work.path);
  writeFileSync(file, "one\n東京\n");
  const storage = chatFileGrants(home);
  const make = () => chatFileAccess({storage, perform: perform ?? nativeChatFiles(nativeHelper, home), choose: async working => working ? path : file});
  return {file, home, path, storage, make, ...make()};
}

function conversation(access: ReturnType<typeof chatFileAccess>) {
  const controller = new AbortController();
  const reviews = new ToolReviews(controller.signal, () => {});
  reviews.policy = {mode: () => "fullAccess", settings: () => undefined, validate() {}};
  const group = chatFileTools({session: access.session()!, signal: controller.signal, reviews, validate() {}});
  async function review() {
    for (let index = 0; index < 150 && !reviews.current; index++) await Bun.sleep(10);
    const current = reviews.current;
    if (current?.kind !== "file") throw new Error("Missing file review");
    return current;
  }
  return {...group, controller, reviews, review};
}

test("settings see only the current working-folder flag and additional grant count",async()=>{
  using fixture = new LibraryFixture();
  const access = documents(fixture,async input=>({...selection,identity:input.root}));
  expect(access.summary()).toEqual({workingDirectory:false,additional:0});
  const [folder] = await access.handlers.chooseChatLocation({working:true});
  await access.handlers.chooseChatLocation({working:false});
  expect(access.summary()).toEqual({workingDirectory:true,additional:1});
  await access.handlers.changeChatLocation({id:folder!.id,permission:"remove"});
  expect(access.summary()).toEqual({workingDirectory:false,additional:1});
});

test("file access defaults off, only accepts a selection, persists privately and resets a replacement to read only", async () => {
  using fixture = new LibraryFixture();
  const access = documents(fixture, async () => selection);
  expect(access.session()).toBeUndefined();
  const [first] = await access.handlers.chooseChatLocation({working: true});
  expect(first).toEqual({working: true, directory: true, permission: "read", path: access.path, id: expect.any(String)});
  expect(statSync(join(access.home, "chat-locations.json")).mode & 0o777).toBe(0o600);
  expect(await access.make().handlers.chatFileLocations({})).toEqual([first!]);
  await access.handlers.changeChatLocation({id: first!.id, permission: "write"});
  const [replacement] = await access.handlers.chooseChatLocation({working: true});
  expect(replacement!.permission).toBe("read");
  await expect(access.handlers.changeChatLocation({id: first!.id, permission: "write"})).rejects.toThrow();
  await access.handlers.changeChatLocation({id: replacement!.id, permission: "remove"});
  expect(access.make().session()).toBeUndefined();
  writeFileSync(join(access.home, "chat-locations.json"), '[{"directory":true}]');
  expect(access.make().session()).toBeUndefined();
});

test("revocation withdraws only file reviews, stale decisions cannot send data and a denial prevents retries", async () => {
  using fixture = new LibraryFixture();
  const access = documents(fixture, async () => ({...selection, entries: ["test.txt"], more: false}));
  const [first] = await access.handlers.chooseChatLocation({working: true});
  const {tools, review, reviews} = conversation(access);
  expect(tools.definitions.map(item => item.name)).toEqual(["file_read", "file_list"]);
  const pending = Promise.resolve(tools.execute("file_list", {...work, path: ""})).catch(reason => String(reason));
  const card = await review();
  expect(card.action).toBe("list");
  const other = reviews.ask({kind: "schedules", agent: "helper", paused: false, schedules: []});
  await access.handlers.changeChatLocation({id: first!.id, permission: "write"});
  expect(await pending).toContain("unavailable");
  expect(() => reviews.decide(card.id, true)).toThrow();
  expect(reviews.current?.kind).toBe("schedules");
  reviews.decide(reviews.current!.id, false);
  expect(await other).toBe(false);
  const next = conversation(access);
  const declined = next.tools.execute("file_list", {...work, path: ""});
  next.reviews.decide((await next.review()).id, false);
  expect(JSON.parse(await declined).approval).toBe("declined");
  await expect(next.tools.execute("file_read", work)).rejects.toThrow();
});

test("file calls are bounded, relative, user-approved even with full access and abortable before save", async () => {
  using fixture = new LibraryFixture();
  const operations: string[] = [];
  const access = documents(fixture, async request => {
    operations.push(request.action);
    return {...selection, version: "1"};
  });
  const [first] = await access.handlers.chooseChatLocation({working: true});
  await access.handlers.changeChatLocation({id: first!.id, permission: "write"});
  const {tools, instructions, review, controller} = conversation(access);
  expect(instructions).not.toContain(access.home);
  for (const path of ["../escape.md", "/absolute.md", "dir//name.md", ".hidden", "bad\0.txt"]) {
    await expect(tools.execute("file_read", {...work, path})).rejects.toThrow("unavailable");
  }
  await expect(tools.execute("file_edit", {...work, body: "not read"})).rejects.toThrow();
  await expect(tools.execute("file_create", {...work, body: "あ".repeat(24000)})).rejects.toThrow();
  await expect(tools.execute("file_create", {...work, body: "bad", root: "another"})).rejects.toThrow();
  const create = tools.execute("file_create", {...work, body: "valid"});
  expect((await review()).action).toBe("create");
  controller.abort();
  await expect(create).rejects.toThrow();
  expect(operations).toEqual(["select", "checkWrite", "prepare"]);
});

test("a changed location cannot gain write access or invalidate pending reads", async () => {
  using fixture = new LibraryFixture();
  const access = documents(fixture, async request => request.action === "checkWrite" ? {...selection, identity: "456"} : selection);
  const [first] = await access.handlers.chooseChatLocation({working: true});
  const original = access.session()!;
  await expect(access.handlers.changeChatLocation({id: first!.id, permission: "write"})).rejects.toThrow("場所が変わりました");
  expect(original.signal.aborted).toBe(false);
  expect(access.make().session()!.allowed).toEqual([first!]);
});

test.skipIf(!existsSync(nativeHelper))("protected locations and read-only documents stay read only after a failed upgrade", async () => {
  using fixture = new LibraryFixture();
  const access = documents(fixture);
  const [folder] = await access.handlers.chooseChatLocation({working: true});
  const [,file] = await access.handlers.chooseChatLocation({working: false});
  const previous = process.env.PATH;
  try {
    process.env.PATH = `${access.path}/commands:${previous ?? ""}`;
    await expect(access.handlers.changeChatLocation({id: folder!.id, permission: "write"})).rejects.toThrow("この場所には保存できません");
  } finally {
    if (previous === undefined) delete process.env.PATH;
    else process.env.PATH = previous;
  }
  chmodSync(access.file, 0o400);
  await expect(access.handlers.changeChatLocation({id: file!.id, permission: "write"})).rejects.toThrow("この場所には保存できません");
  expect(access.make().session()!.allowed).toEqual([folder!, file!]);
  expect(conversation(access).tools.definitions.map(tool => tool.name)).toEqual(["file_read", "file_list"]);
  expect(readFileSync(access.file, "utf8")).toBe("one\n東京\n");
});

test.skipIf(!existsSync(nativeHelper))("native document sessions recheck the approved version and retain an individually selected file after atomic save", async () => {
  using fixture = new LibraryFixture();
  const access = documents(fixture);
  const [first] = await access.handlers.chooseChatLocation({working: false});
  await access.handlers.changeChatLocation({id: first!.id, permission: "write"});
  const input = {location: locationAlias(first!), path: ""};
  for (const stale of [false, true]) {
    const {tools, reviews, review} = conversation(access.make());
    expect(tools.definitions.map(item => item.name)).toEqual(["file_read", "file_edit"]);
    const read = tools.execute("file_read", input);
    const card = await review();
    expect(card).toMatchObject({action: "read", path: access.file, body: stale ? "new" : "one\n東京\n"});
    reviews.decide(card.id, true);
    expect(JSON.parse(await read)).toEqual({success: true, body: stale ? "new" : "one\n東京\n"});
    const edit = tools.execute("file_edit", {...input, body: stale ? "ignored" : "new"});
    const approval = await review();
    expect(approval.action).toBe("replace");
    if (stale) writeFileSync(access.file, "keep my work");
    reviews.decide(approval.id, true);
    if (stale) await expect(edit).rejects.toThrow("unavailable");
    else expect(JSON.parse(await edit)).toEqual({success: true, saved: true});
    expect(readFileSync(access.file, "utf8")).toBe(stale ? "keep my work" : "new");
  }
});

test("personal and meeting chat use aliases, not host paths; revocation also removes tools from the next turn", async () => {
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const access = documents(fixture, async () => ({...selection, version: "1", body: "approved"}));
  const [first] = await access.handlers.chooseChatLocation({working: true});
  for (const target of [{id: fixture.id}, {id: "", scope: "personal" as const}, {id: fixture.other}]) {
    if (target.id === fixture.other) await access.handlers.changeChatLocation({id: first!.id, permission: "remove"});
    const started = Promise.withResolvers<Completion>();
    const reply = Promise.withResolvers<string>();
    const {provider, errors} = assistantService(store, input => { started.resolve(input); return reply.promise; });
    const service = new Assistant(store, provider, () => {}, {files: access.session, errors, media: {preview: async () => ""}});
    const api = service.requests(key => store.requireMeeting(key));
    const thread = await api.sendChat({...target, prompt: "test file"});
    const input = await started.promise;
    expect(input.cwd).toBeUndefined();
    expect(input.system).not.toContain(access.path);
    const names = input.tools?.definitions.map(item => item.name);
    if (target.id === fixture.other) expect(names).not.toContain("file_read");
    else {
      expect(names).toContain("file_read");
      const pending = input.tools!.execute("file_read", work);
      await Bun.sleep(0);
      const card = (await api.conversations({...target, thread})).review!;
      expect(card).toMatchObject({kind: "file", action: "read", body: "approved"});
      await api.reviewTool({...target, thread, review: card.id, allow: true});
      expect(JSON.parse(await pending)).toEqual({success: true, body: "approved"});
    }
    reply.resolve("Done");
    await Bun.sleep(0);
  }
});
