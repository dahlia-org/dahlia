import { expect, test } from "bun:test";
import type { Completion } from "../src/contract/provider";
import { projectOrganization, projectPeriod } from "../src/main/project-organization";
import { ToolReviews } from "../src/main/tool-reviews";
import { assistantRequests } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";

const personal={id:"",scope:"personal"} as const;
const organize={...personal,prompt:"整理してください",searchMeetings:"recentProjects"} as const;

function setup({store}:LibraryFixture) {
  const id=crypto.randomUUID();
  store.materialize({id,title:"計画",created:Date.now()-1000,note:"private note"});
  store.documents.save({id,kind:"summary",body:"予算を確認",base:null},"fixture");
  const project=store.library.project({name:"開発",instructions:"原文"});
  const controller=new AbortController();
  const changes:unknown[]=[];
  const reviews=new ToolReviews(controller.signal,()=>{});
  const {tools}=projectOrganization({store,reviews,signal:controller.signal,beforeSend:()=>{},changed:change=>changes.push(change)});
  const call=async (name:string,params:unknown={})=>JSON.parse(await tools.execute(name,params));
  const assignment={meeting_id:id,project_id:project,expected_project_id:null};
  return {id,project,reviews,changes,call,assignment,controller};
}

test("the last 30 local calendar days are fixed, paged and enforced even for direct IDs",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const until=new Date(2026,2,25,9,30).getTime();
  expect(projectPeriod(until)).toEqual({from:new Date(2026,1,23,9,30).getTime(),until});
  const earlier=crypto.randomUUID();
  store.materialize({id:earlier,title:"前回",created:Date.now()-86400000,note:""});
  const {id,call,assignment}=setup(fixture);
  const future=crypto.randomUUID();
  store.materialize({id:future,title:"未来",created:Date.now()+86400000,note:""});
  const page=await call("query_meetings",{limit:1});
  expect(page.meetings.map((item:{id:string})=>item.id)).toEqual([id]);
  expect(await call("query_meetings",{limit:1,cursor:page.next_cursor})).toMatchObject({meetings:[{id:earlier}],next_cursor:null});
  expect(await call("get_meetings",{meeting_ids:[id]})).toEqual([{...page.meetings[0],summary:"予算を確認"}]);
  expect(JSON.stringify(await call("query_projects"))).not.toContain("direct_meeting_count");
  store.library.organize({id:earlier,trashed:true});
  for (const other of [fixture.id,earlier,future]) {
    await expect(call("get_meetings",{meeting_ids:[id,other]})).rejects.toThrow();
    await expect(call("set_meeting_project_assignment",{...assignment,meeting_id:other})).rejects.toThrow();
  }
  await expect(call("query_meetings",{created_from:"1970-01-01T00:00:00Z"})).rejects.toThrow();
  await expect(call("get_meeting_transcript",{meeting_id:id})).rejects.toThrow();
  await expect(call("create_project",{workspace_id:"other",name:"draft"})).rejects.toThrow();
});

test("project review preserves requested order and exposes only review fields",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const second=crypto.randomUUID(), created=Date.now()-2000;
  store.materialize({id:second,title:"確認",created,note:"private note"});
  const {id,project,call}=setup(fixture);
  store.library.organize({id:second,projectId:project,favorite:true});
  const {meetings}=await call("query_meetings");
  expect(meetings[1]).toEqual({id:second,title:"確認",created,created_at:new Date(created).toISOString(),project_id:project});
  expect(await call("get_meetings",{meeting_ids:[second,id]})).toEqual([
    {...meetings[1],summary:""},{...meetings[0],summary:"予算を確認"},
  ]);
  for (const meeting of [second,id]) store.library.organize({id:meeting,trashed:true});
  expect(await call("query_meetings")).toEqual({meetings:[],next_cursor:null});
  for (const meeting of [second,crypto.randomUUID()]) {
    await expect(call("get_meetings",{meeting_ids:[meeting]})).rejects.toThrow("Unavailable meeting");
  }
});

test("project reviews pin the proposal, recheck membership and names, and never inherit a denial",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const {call,assignment,project,reviews,id,changes,controller}=setup(fixture);
  const add="set_meeting_project_assignment";
  const stale=call(add,assignment);
  expect(reviews.current).toMatchObject({kind:"project",action:"assign",meeting:"計画",before:null,after:"開発"});
  store.library.project({id:project,name:"別の名前",instructions:"原文"});
  reviews.decide(reviews.current!.id,true);
  await expect(stale).rejects.toThrow("changed");
  const selected=call(add,assignment);
  const other=store.library.project({name:"企画",instructions:""});
  assignment.project_id=other;
  reviews.decide(reviews.current!.id,true);
  expect((await selected).project_id).toBe(project);
  const next=call(add,{...assignment,expected_project_id:project});
  store.library.organize({id,projectId:null});
  reviews.decide(reviews.current!.id,true);
  await expect(next).rejects.toThrow();
  const refused=call(add,assignment);
  reviews.decide(reviews.current!.id,false);
  expect((await refused).approval).toBe("declined");
  expect((await call(add,assignment)).approval).toBe("declined");
  expect(reviews.current).toBeUndefined();
  const pending=call("create_project",{workspace_id:store.workspace,name:"会計"});
  controller.abort();
  expect((await pending).approval).toBe("declined");
  expect(changes).toEqual([{kind:"meeting",id}]);
  expect(fixture.reopen().library.metadata(id).projectId).toBeNull();
  expect(fixture.store.library.projects()).toHaveLength(2);
});

test("project editing checks the approved revision again and supports reversing assignments",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const {call,assignment,project,reviews,id,changes}=setup(fixture);
  const edit={project_id:project,revision:(await call("query_projects")).projects[0].revision,description:"次の指示"};
  const stale=call("update_project",edit);
  expect(reviews.current).toMatchObject({action:"update",before:{instructions:"原文"},after:{instructions:"次の指示"}});
  store.library.project({id:project,name:"開発",instructions:"ローカル変更"});
  reviews.decide(reviews.current!.id,true);
  await expect(stale).rejects.toThrow("revision");
  expect(store.library.projects()[0].instructions).toBe("ローカル変更");
  const create=call("create_project",{workspace_id:store.workspace,name:"新規"});
  reviews.decide(reviews.current!.id,true);
  const {project_id}= (await create).project;
  const add=call("set_meeting_project_assignment",{...assignment,project_id});
  reviews.decide(reviews.current!.id,true);
  expect((await add).project_id).toBe(project_id);
  const remove=call("remove_meeting_project_assignment",{meeting_id:id,expected_project_id:project_id});
  reviews.decide(reviews.current!.id,true);
  expect((await remove).project_id).toBeNull();
  expect(changes).toEqual([{kind:"projects"},{kind:"meeting",id},{kind:"meeting",id}]);
});

test("only a new personal request grants project tools; Full access still asks and checks the destination",async()=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  const first=Promise.withResolvers<Completion>();
  const reply=Promise.withResolvers<string>();
  const api=assistantRequests(store,async input=>{first.resolve(input);return reply.promise;});
  await expect(api.sendChat({...organize,scope:undefined,id})).rejects.toThrow("個人チャット");
  await expect(api.sendChat({...organize,references:[]})).rejects.toThrow("個人チャット");
  await expect(api.sendChat({...organize,prompt:"/skill:meeting-reviewer"})).rejects.toThrow("個人チャット");
  await api.setChatApproval({...personal,thread:"",previous:"autoReview",mode:"fullAccess"});
  const thread=await api.sendChat({...organize,initialApproval:"fullAccess"});
  const {tools,system}=await first.promise;
  expect(system).toContain("created_from:");
  expect(system).toContain("created_before:");
  expect(tools!.definitions.map(item=>item.name).sort()).toEqual(["create_project","get_meetings","get_project","query_meetings","query_projects","remove_meeting_project_assignment","set_meeting_project_assignment","update_project"]);
  const pending=tools!.execute("create_project",{workspace_id:store.workspace,name:"新規"});
  const card=(await api.conversations({...personal,thread})).review!;
  expect(card).toMatchObject({kind:"project",action:"create"});
  store.preferences.save({...store.preferences.read(),model:"changed"});
  await api.reviewTool({...personal,thread,review:card.id,allow:true});
  await expect(pending).rejects.toThrow("送信先");
  expect(store.library.projects()).toEqual([]);
  reply.resolve("終了");
  await Bun.sleep(0);
  await expect(api.sendChat({...organize,thread})).rejects.toThrow("個人チャット");
});
