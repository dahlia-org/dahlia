import { expect, test } from "bun:test";
import { conversation, initial } from "./fixtures/agent-conversation";
import { assistantRequests } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";

const create = {action:"create",name:"Daily check",trigger:"rollingReview",minutes:540,prompt:"Track all open items"};

test("agent schedule writes follow the conversation choice while listing stays a separate decision",async()=>{
  using fixture=new LibraryFixture();
  const {id,tools,api,target,thread,review,decide,finish}=await conversation(fixture.store);
  await api.setChatApproval({...target,thread,mode:"fullAccess",previous:"autoReview"});
  const receipt=JSON.parse(await tools.execute("schedule",create));
  expect(receipt.success).toBe(true);
  expect(fixture.store.tasks.findSchedule(id,receipt.schedule_id).name).toBe(create.name);
  const list=tools.execute("schedule",{action:"list"});
  const card=(await review())!;
  expect(card.kind).toBe("schedules");
  expect(card.fallback).toBeUndefined();
  await decide(card.id,false);
  expect(JSON.parse(await list).success).toBe(false);
  await finish();
});

test("sharing this conversation requires approval even in full access and survives prompt edits",async()=>{
  using fixture=new LibraryFixture();
  const {id,tools,api,target,thread,review,decide,finish}=await conversation(fixture.store);
  await api.setChatApproval({...target,thread,mode:"fullAccess",previous:"autoReview"});
  const automatic={provider:"Pi",model:"example"};
  fixture.store.assistant.saveModels(id,{unattended:{expected:null,choice:automatic}});
  await expect(Promise.resolve(tools.execute("schedule",{...create,trigger:"daily",runs_in:"here",results_to:"inbox"}))).rejects.toThrow("Action unavailable");
  const request=tools.execute("schedule",{...create,trigger:"daily",runs_in:"here"});
  const proposal=(await review())!;
  const route={runsIn:{thread}} as const;
  expect(proposal).toMatchObject({kind:"schedule",draft:{route},automatic});
  await decide(proposal.id);
  const {schedule_id}=JSON.parse(await request);
  fixture.store.assistant.saveModels(id,{unattended:{expected:automatic,choice:{...automatic,model:"replacement"}}});
  const update=await tools.execute("schedule",{action:"update",schedule_id,prompt:"Updated"});
  expect(JSON.parse(update).success).toBe(true);
  expect(fixture.store.tasks.findSchedule(id,schedule_id)).toMatchObject({route,destination:automatic});
  await finish();
});

test("only the originating agent conversation can approve the effective standing request once",async()=>{
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const {id,tools,api,target,thread,review,decide,finish} = await conversation(store);
  const request = tools.execute("schedule",create);
  const proposal = (await review())!;
  expect(proposal).toMatchObject({kind:"schedule",agent:"Tracker",paused:true,action:"create",draft:{name:create.name,prompt:create.prompt,minutes:540,trigger:"rollingReview"}});
  expect(store.tasks.inbox(id).schedules).toEqual([]);
  expect((await api.conversations(target)).review).toBeUndefined();
  expect(()=>api.reviewTool({...target,thread:"other",review:proposal.id,allow:true})).toThrow();
  await expect(Promise.resolve(tools.execute("schedule",create))).rejects.toThrow();
  await decide(proposal.id);
  expect(()=>decide(proposal.id)).toThrow();
  const result = JSON.parse(await request);
  expect(result).toMatchObject({success:true,agent_paused:true,enabled:true,next:null});
  const schedule_id = result.schedule_id;
  expect(store.tasks.findSchedule(id,schedule_id).prompt).toBe(create.prompt);
  for (const action of ["list","pause","update","resume","delete"]) {
    const pending = tools.execute("schedule",action === "list" ? {action} : action === "update" ? {action,schedule_id,minutes:610} : {action,schedule_id});
    const current = (await review())!;
    if (action === "update") expect(current).toMatchObject({previous:{minutes:540,enabled:false},draft:{minutes:610,prompt:create.prompt}});
    await decide(current.id);
    const receipt = JSON.parse(await pending);
    expect(receipt.success).toBe(true);
    if (action === "list") expect(receipt.schedules).toEqual([{id:schedule_id,name:create.name,trigger:create.trigger,minutes:create.minutes,prompt:create.prompt,enabled:true}]);
    if (action === "update") expect(receipt.enabled).toBe(false);
    if (action === "resume") expect(receipt.enabled).toBe(true);
  }
  expect(store.tasks.inbox(id).schedules).toEqual([]);
  expect(store.assistant.agent(id).paused).toBe(true);
  await finish();
  expect((await api.conversations({...target,thread})).messages.at(-1)?.body).toBe("Done");
  expect(()=>tools.execute("schedule",create)).toThrow();
  expect(store.assistant.memoryReview(Date.now()+1)).toBeUndefined();
});

test("declines, interrupts and changes while awaiting approval cannot create or replace schedules",async()=>{
  for (const scenario of ["decline","stop","edit","owner","model"]) {
    using fixture = new LibraryFixture();
    const {store} = fixture;
    const {id,tools,api,target,thread,review,decide,finish} = await conversation(store);
    const original = {agent:id,trigger:"weekday" as const,minutes:600,prompt:"Original"};
    const schedule_id = store.tasks.schedule(original);
    const pending = Promise.resolve(tools.execute("schedule",{action:"update",schedule_id,prompt:"Replacement"})).catch(()=>"failed");
    const current = (await review())!;
    if (scenario === "edit") store.tasks.schedule({...original,id:schedule_id,prompt:"Manual"});
    if (scenario === "owner") store.assistant.saveAgent({...store.assistant.agent(id),name:"Renamed"});
    if (scenario === "model") store.preferences.save({...store.preferences.read(),model:"other"});
    if (scenario === "stop") await api.interrupt({...target,thread,runId:(await api.conversations({...target,thread})).runId!});
    else await decide(current.id,scenario !== "decline");
    expect(await pending).not.toContain('"success":true');
    if (scenario === "decline") await expect(Promise.resolve(tools.execute("schedule",create))).rejects.toThrow();
    expect(await review()).toBeUndefined();
    expect(store.tasks.findSchedule(id,schedule_id).prompt).toBe(scenario === "edit" ? "Manual" : "Original");
    await finish();
  }
});

test("invalid cadences, unknown fields and cross-agent schedule IDs are rejected before approval",async()=>{
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const other = store.assistant.saveAgent({...initial,name:"Other"});
  const schedule_id = store.tasks.schedule({agent:other,trigger:"daily",minutes:30,prompt:"Private"});
  const {tools,review,finish} = await conversation(store);
  for (const args of [{...create,minutes:1440},{...create,trigger:"interval",minutes:14},{...create,prompt:" "},
    {...create,agent:other},{...create,trigger:"monthly"},{action:"delete",schedule_id},{action:"run",schedule_id},
    {action:"list",prompt:"extra"},{...create,trigger:"finished"}]) {
    await expect(Promise.resolve(tools.execute("schedule",args))).rejects.toThrow();
    expect(await review()).toBeUndefined();
  }
  expect(store.tasks.findSchedule(other,schedule_id).prompt).toBe("Private");
  await finish();
});

test("checklist access is limited to reviewed lines and preserves checkpoint and pending delivery metadata",async()=>{
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const {id,tools,decide,review,finish} = await conversation(store);
  const home = store.assistant.home(id);
  const state = {checkpoint:1,waiting:["private"],pending:{task:"not-sent",title:"Private",body:"Hidden"}};
  const before = "- [ ] user task", after = "- [x] user task";
  home.saveReview({body:`# List\n${before}`,version:null,state});
  const read = tools.execute("review_list",{action:"read"});
  const disclosure = (await review())!;
  expect(JSON.stringify(disclosure)).not.toContain("Hidden");
  await decide(disclosure.id);
  expect(JSON.parse(await read)).toEqual({success:true,agent_paused:true,body:`# List\n${before}`});
  const edit = tools.execute("review_list",{action:"edit",before,after});
  await decide((await review())!.id);
  expect(JSON.parse(await edit).success).toBe(true);
  expect(home.review()).toMatchObject({body:`# List\n${after}`,state});
  const stale = tools.execute("review_list",{action:"edit",before:"",after:"- [ ] new"});
  home.editReview("# Manual",home.review().version);
  await decide((await review())!.id);
  await expect(Promise.resolve(stale)).rejects.toThrow();
  expect(home.review().body).toBe("# Manual");
  const soul = tools.execute("soul_write",{body:"Changed role"});
  expect(await review()).toMatchObject({kind:"soul",before:initial.soul,after:"Changed role"});
  await decide((await review())!.id);
  expect(JSON.parse(await soul).success).toBe(true);
  expect(store.assistant.agent(id).soul).toBe("Changed role");
  await finish();
});

test("worker continuations, programmatic calls, external, personal and meeting chats never receive agent actions",async()=>{
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const id = store.assistant.saveAgent({...initial,paused:false});
  store.tasks.assign({agent:id,prompt:"Task"});
  store.tasks.finish(store.tasks.claim()!,{body:"Report"});
  const thread = store.tasks.inbox(id).tasks[0]!.thread!;
  const target = {scope:"agent" as const,id,prompt:"Do something"};
  const calls:(string[] | undefined)[] = [];
  const prompts:string[] = [];
  const api = assistantRequests(store,async request=>{
    prompts.push(request.system);
    calls.push(request.tools?.definitions.map(item=>item.name));
    return "Answer";
  });
  await api.generate({...target,operation:"chat"});
  await api.sendChat({...target,thread});
  await Bun.sleep(0);
  await api.sendChat({...target,external:{host:"fixture.cloud.databricks.com",service:"system.ai.google_drive"}});
  await api.sendChat({...target,scope:"personal",id:""});
  await api.sendChat({id:fixture.id,prompt:"Meeting"});
  await Bun.sleep(0);
  const direct=["delegate_task","task_status","task_cancel","thread_list","thread_search","thread_read","thread_update","thread_launch","thread_send","thread_wait","thread_interrupt","dahlia_guide"];
  const interactive=[...direct,"list_mcp_resources","read_mcp_resource"];
  expect(calls).toEqual([undefined, undefined, undefined, interactive, ["get_meeting_canvas","update_meeting_canvas",...interactive]]);
  expect(prompts.join("\n")).not.toContain("Smart routing");
});

test.each([true,false])("a schedule cannot use a different default model after consent (explicit route %s)",async explicit=>{
  using fixture=new LibraryFixture();
  const {id,tools,review,decide,finish}=await conversation(fixture.store);
  const request=tools.execute("schedule",{...create,trigger:"daily",...explicit && {runs_in:"here"}});
  const proposal=(await review())!;
  fixture.store.assistant.saveModels(id,{unattended:{expected:null,choice:{provider:"Pi",model:"different"}}});
  await decide(proposal.id);
  await expect(Promise.resolve(request)).rejects.toThrow();
  expect(fixture.store.tasks.inbox(id).schedules).toEqual([]);
  await finish();
});
