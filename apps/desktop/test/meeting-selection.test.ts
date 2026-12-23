import { expect, test } from "bun:test";
import type { WorkspaceChange } from "../src/contract/workspace";
import { libraryRequests } from "../src/main/library";
import { refreshMeeting } from "../src/ui/workspace-changes";
import { selectItem as selectMeeting } from "../src/ui/list-selection";
import { meetingSections } from "../src/ui/meetings/sections";
import { translate } from "../src/ui/language";
import { LibraryFixture } from "./fixtures/library";

test("folding today's meetings leaves yesterday visible and search ungrouped", () => {
  const today = new Date(2026,11,23,12);
  const items = [12,0,-1].map(hour => ({id:String(hour),title:"定例",created:new Date(2026,11,23,hour).getTime()}));
  expect(meetingSections(items,new Set([translate("今日")]),today)).toEqual([
    {label:translate("今日"),collapsed:true,items:items.slice(0,2)},
    {label:translate("昨日"),collapsed:false,items:items.slice(2)},
  ]);
  expect(meetingSections(items,undefined,today)).toEqual([{label:"",collapsed:false,items}]);
});

test("meeting selection follows the visible order, with an independent anchor for ranges", () => {
  const page = ["first","second","third","last"];
  const plain = {metaKey:false, shiftKey:false};
  const command = {...plain, metaKey:true};
  const shift = {...plain, shiftKey:true};
  expect(selectMeeting(page, undefined, "first", "third", plain)).toBeUndefined();
  expect(selectMeeting(page, undefined, "hidden", "third", command)?.ids).toEqual(["third"]);
  const picked = selectMeeting(page,undefined,"first","third",command);
  expect(picked).toEqual({ids:["first","third"],anchor:"third"});
  expect(selectMeeting(page,picked,"first","first",plain)?.ids).toEqual(["third"]);
  const reverse = selectMeeting(page,picked,"first","second",shift);
  expect(reverse).toEqual({ids:["second","third"], anchor:"third"});
  expect(selectMeeting(page,reverse,"first","last",shift)?.ids).toEqual(["third","last"]);
  expect(selectMeeting(page,picked,"first","last",{...command,shiftKey:true})?.ids).toEqual(["first","third","last"]);
  expect(selectMeeting(page,undefined,"last","first",shift)?.ids).toEqual(page);
});

test("project selection preserves unrelated memberships unless explicitly moved or cleared", () => {
  using fixture = new LibraryFixture();
  const {store, id, other} = fixture;
  const {library} = store;
  const first = library.project({name:"既存", instructions:""});
  const project = {id: library.project({name:"新規", instructions:""}), name:"新規"};
  library.organize({id, projects:[first], participants:"Ada", favorite:true});
  const review = () => library.reviewMeetings([other,id]);
  expect(review()).toEqual([
    {id: other, title:"夕会", created:2000, projects:[], favorite:false, trashed:false},
    {id, title:"朝会", created:1000, projects:[first], favorite:true, trashed:false},
  ]);
  library.organizeMeetings({expected:review(), action:{kind:"add",project}});
  expect(library.metadata(id).projects.sort()).toEqual([first,project.id].sort());
  expect(library.metadata(other).projects).toEqual([project.id]);
  library.organizeMeetings({expected:review(), action:{kind:"remove",project}});
  expect(review().map(row => row.projects)).toEqual([[],[first]]);
  library.organizeMeetings({expected:review(), action:{kind:"move",project}});
  expect(review().map(row => row.projects)).toEqual([[project.id],[project.id]]);
  library.organizeMeetings({expected:review(), action:{kind:"clear"}});
  expect(review().map(row => row.projects)).toEqual([[],[]]);
  expect(library.metadata(id)).toMatchObject({participants:"Ada", favorite:true});
});

test("a stale selection, changed destination, invalid scope or active recording never partially trashes meetings", () => {
  using fixture = new LibraryFixture();
  const {store,id,other} = fixture;
  const {library} = store;
  const changes: WorkspaceChange[] = [];
  const requests = libraryRequests(store, {
    active:{meeting:other, recording:"live", source:"mic", phase:"recording"},
    materializeMeeting: () => { throw new Error("unexpected draft materialization"); },
  }, change => changes.push(change));
  for (const ids of [[],[id,id],[id,"missing"], Array.from({length:101}, (_,index) => String(index))]) {
    expect(() => requests.reviewMeetings({ids})).toThrow();
  }
  const expected = library.reviewMeetings([id,other]);
  expect(() => requests.organizeMeetings({expected, action:{kind:"trash"}})).toThrow("録音");
  const project = {id:library.project({name:"新規",instructions:""}), name:"古い名前"};
  expect(() => requests.organizeMeetings({expected, action:{kind:"move",project}})).toThrow("プロジェクト");
  library.organize({id:other, projects:[project.id]});
  expect(() => requests.organizeMeetings({expected, action:{kind:"clear"}})).toThrow("変更");
  expect(library.metadata(other)).toMatchObject({projects:[project.id], trashed:false});
  expect(library.metadata(id).trashed).toBeFalse();
  expect(changes).toEqual([]);
});

test("favorites, trash and restore publish one scoped change after commit and survive reopen", async () => {
  using fixture = new LibraryFixture();
  const {store,id,other} = fixture;
  const ids = [id,other];
  const changes: WorkspaceChange[] = [];
  const requests = libraryRequests(store, {active:undefined, materializeMeeting: key => store.requireMeeting(key)}, change => changes.push(change));
  for (const kind of ["favorite","unfavorite","trash","restore"] as const) {
    const expected = await requests.reviewMeetings({ids});
    if (kind === "restore") {
      expect(() => requests.organizeMeetings({expected, action:{kind:"favorite"}})).toThrow();
      expect(store.library.search({trash:true}).items).toHaveLength(2);
    }
    await requests.organizeMeetings({expected, action:{kind}});
    const change = changes.pop()!;
    expect(changes).toHaveLength(0);
    expect(change).toEqual({kind:"meetings", ids});
    expect(refreshMeeting(change,other)).toBeTrue();
    expect(refreshMeeting(change,"unrelated")).toBeFalse();
    expect(store.library.search({favorite:true}).items.length).toBe(kind === "favorite" ? 2 : 0);
  }
  expect(fixture.reopen().library.search({}).items).toHaveLength(2);
});
