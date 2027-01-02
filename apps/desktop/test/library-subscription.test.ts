import { expect, jest, test, spyOn } from "bun:test";
import { applyLibraryUpdate } from "../src/contract/library-page";
import { libraryRequests } from "../src/main/library";
import { libraryPages } from "../src/main/library-pages";
import { MeetingDrafts } from "../src/main/meeting-drafts";
import { LibraryFixture } from "./fixtures/library";

const directory = {slot:"directory", token:"list", filter:{}, version:0} as const;
const search = {slot:"search", token:"query", filter:{query:"予算"}, version:0} as const;

test("a rename transfers one meeting, retains other rows and repairs a lost reply", async () => {
  using fixture = new LibraryFixture();
  const {store,id} = fixture;
  const {requests,invalidate} = libraryPages(store,()=>{});
  const read = (version:number) => requests.readLibraryPage({...directory,version});
  const initial = (await read(0))!;
  const page = applyLibraryUpdate(undefined,initial);
  using query = spyOn(store.library,"searchInteractive");
  invalidate("content");
  expect(await read(initial.version)).toBeNull();
  expect(query).not.toHaveBeenCalled();
  store.edit({id,title:"朝会の変更",note:"予算"});
  invalidate("meeting");
  const patch = (await read(initial.version))!;
  expect(JSON.parse(JSON.stringify(patch))).toEqual({base:1,version:2,meetings:{
    more:false,items:[{...page.items[1],title:"朝会の変更"}],
  }});
  const updated = applyLibraryUpdate(page,patch);
  expect(updated.items[0]).toBe(page.items[0]);
  expect((await read(1))).toMatchObject({snapshot:{items:updated.items}});
  expect(query).toHaveBeenCalledTimes(2);
});

test("image and project matches reconcile independently across removals and page replacements", async () => {
  using fixture = new LibraryFixture();
  const {store,id} = fixture;
  const {requests,invalidate} = libraryPages(store,()=>{});
  const shots = Array.from({length:41},()=>store.addShot(id,Uint8Array.of(1),4000));
  for (const shot of shots) store.documents.annotate({id,shot,caption:"予算",hidden:false});
  const initial = (await requests.readLibraryPage(search))!;
  const page = applyLibraryUpdate(undefined,initial);
  expect(page.images?.more).toBe(true);
  store.documents.annotate({id,shot:shots.at(-1)!,caption:"変更",hidden:false});
  store.library.project({name:"予算管理",instructions:""});
  store.edit({id,title:"朝会",note:""});
  invalidate("projects");
  const patch = (await requests.readLibraryPage({...search,version:initial.version}))!;
  expect(patch).toMatchObject({base:1,images:{items:[{shot:shots[0]}],more:false},projects:{items:[{name:"予算管理"}]}});
  const updated = applyLibraryUpdate(page,JSON.parse(JSON.stringify(patch)));
  const expected = await store.library.searchInteractive(search.filter,undefined,undefined,{});
  expect(updated).toEqual(expected);
});

test("changes during the initial read survive, and a retired reader cannot cancel its replacement", async () => {
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const {requests,invalidate} = libraryPages(store,()=>{});
  using query = spyOn(store.library,"searchInteractive");
  const pending = requests.readLibraryPage(directory);
  invalidate("meeting");
  const initial = (await pending)!;
  expect(await requests.readLibraryPage({...directory,version:initial.version})).toBeNull();
  expect(query).toHaveBeenCalledTimes(2);
  const stale = requests.readLibraryPage(search);
  const next = requests.readLibraryPage({...search,token:"new"});
  await requests.releaseLibraryPage(search);
  await expect(stale).rejects.toThrow();
  expect(await next).toHaveProperty("snapshot");
  const active = {...directory,token:"last"};
  const closed = requests.readLibraryPage(active);
  await requests.releaseLibraryPage(active);
  await expect(closed).rejects.toThrow();
});

test("a lost final notification is repaired without replaying edits or waking unrelated readers",async()=>{
  using fixture = new LibraryFixture();
  const {store,id} = fixture;
  const sent:string[] = [];
  const pages = libraryPages(store,token=>{sent.push(token);throw new Error("window unavailable");});
  await pages.requests.readLibraryPage(directory);
  await pages.requests.readLibraryPage(search);
  store.edit({id,title:"朝会",note:"変更",only:"note"});
  pages.invalidate("content");
  pages.invalidate("ranking");
  expect(sent).toEqual(["query"]);
  const repair = await pages.requests.readLibraryPage({...search,version:1});
  expect(repair).toMatchObject({base:1,version:2,meetings:{order:[],items:[]}});
  expect(await pages.requests.readLibraryPage({...directory,version:1})).toBeNull();
  pages.close();
  pages.invalidate("meeting");
  expect(sent).toEqual(["query"]);
});

test("only an unread page gets one reminder and a later edit can wake it again",async()=>{
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const sent:string[] = [];
  const pages = libraryPages(store,token=>sent.push(token));
  const {readLibraryPage,releaseLibraryPage} = pages.requests;
  await readLibraryPage(directory);
  await readLibraryPage(search);
  using query = spyOn(store.library,"searchInteractive");
  jest.useFakeTimers();
  try {
    pages.invalidate("meeting");
    pages.invalidate("content");
    await readLibraryPage({...directory,version:1});
    jest.advanceTimersByTime(10_000);
    expect(sent).toEqual(["list","query","query"]);
    expect(query).toHaveBeenCalledTimes(1);

    pages.invalidate("meeting");
    await releaseLibraryPage(search);
    await readLibraryPage({...directory,token:"replacement"});
    pages.invalidate("meeting");
    pages.close();
    jest.advanceTimersByTime(10_000);
    expect(sent).toEqual(["list","query","query","list","query","replacement"]);
  } finally {
    pages.close();
    jest.useRealTimers();
  }
});

test("a failed read does not suppress the next change",async()=>{
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const sent:string[] = [];
  const pages = libraryPages(store,token=>sent.push(token));
  await pages.requests.readLibraryPage(directory);
  pages.invalidate("meeting");
  using query = spyOn(store.library,"searchInteractive").mockRejectedValueOnce(new Error("busy"));
  await expect(pages.requests.readLibraryPage({...directory,version:1})).rejects.toThrow("busy");
  pages.invalidate("meeting");
  expect(sent).toEqual(["list","list"]);
  expect(await pages.requests.readLibraryPage({...directory,version:1})).toBeNull();
  expect(query).toHaveBeenCalledTimes(2);
});

test("a batch move publishes only after commit and its search patch matches SQLite",async()=>{
  using fixture = new LibraryFixture();
  const {store,id,other} = fixture;
  const {library} = store;
  const project = {id:library.project({name:"開発",instructions:""}),name:"開発"};
  const filter = {project:project.id,query:"会"};
  const sent:string[] = [];
  const pages = libraryPages(store,token=>sent.push(token));
  const requests = libraryRequests(store,{active:undefined,materializeMeeting:key=>store.requireMeeting(key)},
    change=>pages.invalidate(change.kind));
  const read = (version:number)=>pages.requests.readLibraryPage({...search,filter,version});
  const first = (await read(0))!;
  const page = applyLibraryUpdate(undefined,first);
  expect(page.items).toHaveLength(0);
  const expected = library.reviewMeetings([id,other]);
  const move = ()=>requests.organizeMeetings({expected,action:{kind:"move",project}});
  {
    const organize = library.organize.bind(library);
    using write = spyOn(library,"organize").mockImplementationOnce(organize)
      .mockImplementationOnce(()=>{throw new Error("second write");});
    expect(move).toThrow("second write");
  }
  expect(library.reviewMeetings([id,other])).toEqual(expected);
  expect(sent).toEqual([]);
  expect(await read(first.version)).toBeNull();
  await move();
  expect(sent).toEqual(["query"]);
  const patch = (await read(first.version))!;
  expect(patch).toHaveProperty("base",first.version);
  const updated = applyLibraryUpdate(page,patch);
  expect(updated.items).toHaveLength(2);
  expect(updated).toEqual(await library.searchInteractive(filter,undefined,undefined,{}));
});

test("trashing a meeting promotes the next row without deleting either record",async()=>{
  using fixture = new LibraryFixture();
  const {store,other,id} = fixture;
  for (let i=0;i<99;i++) store.materialize({id:crypto.randomUUID(),title:"会議 "+i,created:3000,note:""});
  const pages = libraryPages(store,()=>{});
  const first = (await pages.requests.readLibraryPage(directory))!;
  const current = applyLibraryUpdate(undefined,first);
  expect(current.more).toBe(true);
  expect(current.items.at(-1)?.id).toBe(other);
  store.library.organize({id:other,trashed:true});
  pages.invalidate("meeting");
  const patch = (await pages.requests.readLibraryPage({...directory,version:first.version}))!;
  expect(patch).toMatchObject({meetings:{more:false,items:[{id}]}});
  const updated = applyLibraryUpdate(current,patch);
  expect(updated.items).toEqual((await store.library.searchInteractive({})).items);
  expect(store.details(other).metadata?.trashed).toBe(true);
  store.library.organize({id:other,trashed:false});
  pages.invalidate("meetings");
  const restored = (await pages.requests.readLibraryPage({...directory,version:patch.version}))!;
  expect(applyLibraryUpdate(updated,restored)).toEqual(current);
});

test("only committed edits invalidate a list, including the first note of an untitled meeting",async()=>{
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const drafts = new MeetingDrafts(store);
  const id = drafts.create();
  const note = {id,title:"",note:"",only:"note"} as const;
  expect(drafts.edit(note)).toBeUndefined();
  expect(drafts.find(id)).toBeDefined();
  expect(drafts.edit({...note,note:"訪問記録"})).toBe("meeting");
  expect(drafts.find(id)).toBeUndefined();
  expect(drafts.edit({...note,note:"追記"})).toBe("content");
  const sent:string[] = [];
  const pages = libraryPages(store,token=>sent.push(token));
  await pages.requests.readLibraryPage(directory);
  const editTitle = (title:string)=>{
    const kind = drafts.edit({...note,title,only:"title"});
    if (kind) pages.invalidate(kind);
  };
  expect(()=>editTitle("長".repeat(121))).toThrow();
  expect(sent).toEqual([]);
  expect(await pages.requests.readLibraryPage({...directory,version:1})).toBeNull();
  editTitle("訪問");
  expect(sent).toEqual(["list"]);
  pages.close();
  expect(store.details(id).meeting).toMatchObject({title:"訪問",note:"追記"});
});
