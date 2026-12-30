import { expect, test } from "bun:test";
import type { Completion } from "../src/contract/provider";
import { Assistant } from "../src/main/assistant";
import { ChatOutboxes } from "../src/main/chat-outboxes";
import { MeetingErrors } from "../src/main/meeting-errors";
import type { Store } from "../src/storage/store";
import { initial } from "./fixtures/agent-conversation";
import { assistantService, configureModel } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";
import { choice, pendingTurn } from "./fixtures/agent-turns";
import { microphoneAudio } from "./fixtures/meetings";

const active={...initial,paused:false,unattended:{expected:null,choice}};

function answer(store:Store,agent:string,now=Date.now()) {
  const question={kind:"question",title:"Private question",body:"Details",options:[],recommended:null} as const;
  const {item_id:id}=store.tasks.items.create(agent,crypto.randomUUID(),{...question,options:[]},null,now);
  store.tasks.items.decide({agent,id,revision:1,action:"answer",answer:"Private answer"},now);
}

test("a notification sends the due count with the Bot's soul and session and requires manual review even in a full-access chat",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const id=store.assistant.saveAgent({...active,unattended:{expected:null,choice:{provider:"auto",model:"notify",thinking:"low"}}});
  const target={id,scope:"agent"} as const;
  const question=store.assistant.acceptQuestion({...target,prompt:"Private dialogue"},{revision:1,choice,manual:true});
  const thread=store.assistant.finishQuestion(target,question,"Private response",1);
  const address={...target,thread};
  const now=Date.now();
  answer(store,id,now-10);
  answer(store,id,now+5_000);
  store.tasks.reminders.save({agent:id,at:now+3600000,note:"Upcoming"});
  const session=microphoneAudio(store,fixture.id);
  store.tasks.schedule({agent:id,trigger:"meetingStarted",minutes:0,prompt:"Private meeting"});
  store.recordings.started(session,now-5);
  const {service,api,requests,reply,notifications}=pendingTurn(store);
  await api.setChatApproval({...address,mode:"fullAccess",previous:"autoReview"});
  const running=service.agentTurns.tick(now);
  await service.agentTurns.tick(now);
  expect(requests).toHaveLength(1);
  const request=requests[0]!;
  expect(request).toMatchObject({provider:"auto",model:"notify",thinking:"low",background:true,prompt:'{"pending":2}'});
  expect(request.system).toContain("Track actions");
  expect(request.system).toContain("Match the language of the current conversation");
  expect(request.system+request.prompt).not.toMatch(/Private|Upcoming|朝会/);
  expect(request.piSession).toMatchObject({id:thread,history:[{role:"user",body:"Private dialogue"},{role:"assistant",body:"Private response"}]});
  expect(request.registerReviewer).toBeUndefined();
  const tools=request.tools!;
  expect(tools.definitions.map(item=>item.name).sort()).toEqual(["event_close","inbox_read","item_create","thread_launch","thread_send"]);
  const [event,recording,future]=store.tasks.signals.list(id,0,4);
  await expect(tools.execute("event_close",{event_ids:[event!.id]})).rejects.toThrow();
  await expect(tools.execute("soul_write",{})).rejects.toThrow();
  expect(await api.pendingChatReviews({})).toBeEmpty();
  const read=tools.execute("inbox_read",{});
  const state=await api.conversations(address);
  expect(state).toMatchObject({running:true,agentTurn:"notice",review:{kind:"inbox",action:"read"},choice:{provider:"auto",model:"notify",thinking:"low"},approval:"fullAccess"});
  expect(notifications()).toBe(1);
  const links=await api.pendingChatReviews({});
  expect(links).toMatchObject([{thread,target}]);
  expect(JSON.stringify(links)).not.toMatch(/Private answer|朝会|inbox_read/);
  await api.reviewTool({...address,review:state.review!.id,allow:true});
  expect(await api.pendingChatReviews({})).toBeEmpty();
  const result=JSON.parse(await read);
  expect(result.events).toMatchObject([{event_id:event!.id,answer:"Private answer"},{event_id:recording!.id,kind:"meeting.started"}]);
  await expect(tools.execute("event_close",{event_ids:[future!.id]})).rejects.toThrow();
  const close=tools.execute("event_close",{event_ids:[event!.id,recording!.id]});
  expect(await api.pendingChatReviews({})).toEqual(links);
  expect(store.tasks.signals.due(now)[0]!.count).toBe(2);
  await api.reviewTool({...address,review:(await api.conversations(address)).review!.id,allow:true});
  expect(JSON.parse(await close)).toMatchObject({closed:[event!.id,recording!.id]});
  expect(notifications()).toBe(1);
  reply.resolve("Handled");
  await running;
  expect((await api.conversations(address)).approval).toBe("fullAccess");
  const reopened=fixture.reopen();
  const detail=reopened.assistant.conversations(target,thread);
  expect(detail.choice).toEqual(state.choice);
  expect(detail.messages).toMatchObject([{role:"user"},{role:"assistant"},{role:"assistant",agentTurn:"notice",body:"Handled"}]);
  expect(detail.noticeWork).toBeUndefined();
  expect(detail.messages.at(-1)?.work).toMatchObject([{attempt:state.runId,status:"answered"}]);
  expect(detail.visibleReply?.attempt).toBe(state.runId);
  const review=new Date(now);
  review.setHours(review.getHours()<4 ? 4 : 28,0,0,0);
  expect(reopened.assistant.memoryReview(review.getTime())?.dialogue.map(entry=>entry.text)).toEqual(["Private dialogue","Private response"]);
  expect(reopened.tasks.signals.due(now)).toBeEmpty();
  expect(reopened.tasks.signals.due(now+5_000)).toMatchObject([{agent:id,count:1}]);
});

test("without an automatic-run model, notices wait instead of using the chat default or the conversation's model",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const id=store.assistant.saveAgent({...initial,paused:false});
  const target={id,scope:"agent"} as const;
  const question=store.assistant.acceptQuestion({...target,prompt:"Hello"},{revision:1,choice,manual:true});
  store.assistant.finishQuestion(target,question,"Hi",1);
  answer(store,id);
  const {service,requests,reply}=pendingTurn(store);
  await service.agentTurns.tick();
  expect(requests).toBeEmpty();
  expect(store.tasks.signals.due(Date.now())).toMatchObject([{agent:id,count:1}]);
  const automatic={...choice,thinking:"low"} as const;
  store.assistant.saveModels(id,{unattended:{expected:null,choice:automatic}});
  const running=service.agentTurns.tick();
  expect(requests).toMatchObject([automatic]);
  reply.resolve("Handled");
  await running;
});

for (const outcome of ["failed","cancelled","empty"] as const) test(`notice actions survive a ${outcome} reply without adding messages`,async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const id=store.assistant.saveAgent(active);
  answer(store,id);
  const {service,api,requests,reply}=pendingTurn(store);
  const running=service.agentTurns.tick();
  const thread=store.assistant.turns.current(id)!.thread;
  const address={id,scope:"agent",thread} as const;
  const tools=requests[0]!.tools!;
  const approve=async()=>api.reviewTool({...address,review:(await api.conversations(address)).review!.id,allow:true});
  const read=tools.execute("inbox_read",{});
  const attempt=(await api.conversations(address)).runId!;
  await approve();
  const event=JSON.parse(await read).events[0].event_id;
  const close=tools.execute("event_close",{event_ids:[event]});
  await approve();
  expect(JSON.parse(await close).closed).toEqual([event]);
  if (outcome==="failed") {
    reply.reject(new Error("Private failure"));
    await expect(running).rejects.toThrow("Private failure");
  } else {
    if (outcome==="cancelled") await api.interrupt({...address,runId:attempt});
    else reply.resolve("  ");
    await running;
  }
  expect(store.tasks.signals.due(Date.now())).toBeEmpty();
  const reopened=fixture.reopen();
  const detail=reopened.assistant.conversations(address,thread);
  expect(detail.messages).toBeEmpty();
  expect(detail.noticeWork?.items).toMatchObject([{attempt,count:2,status:outcome==="cancelled" ? "cancelled" : "failed"}]);
  const page=reopened.assistant.work.page(thread,attempt);
  expect(page.items).toMatchObject([{name:"inbox_read",status:"completed"},{name:"event_close",status:"completed"}]);
  expect(JSON.stringify([detail.noticeWork,page])).not.toContain("Private");
  const restarted=pendingTurn(reopened);
  await restarted.service.agentTurns.tick();
  expect(restarted.requests).toBeEmpty();
});

test("a notice waiting for a model slot rechecks the pending count before disclosure",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const id=store.assistant.saveAgent(active);
  answer(store,id);
  const {service}=assistantService(store,async request=>{
    store.tasks.signals.close(id,store.tasks.signals.list(id,0,10));
    request.beforeSend?.();
    return "Stale";
  });
  await expect(service.agentTurns.tick()).rejects.toThrow("未対応");
  expect(service.busy).toBe(false);
  const thread=store.assistant.turns.current(id)!.thread;
  expect(store.assistant.conversations({scope:"agent",id},thread).messages).toBeEmpty();
});

test("unresolved signals retry per agent after ten minutes or immediately on restart, not on every tick",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const now=Date.now();
  const first=store.assistant.saveAgent(active);
  const second=store.assistant.saveAgent({...active,name:"Second"});
  answer(store,first,now-10);
  answer(store,second,now);
  const requests:Completion[]=[];
  const {service}=assistantService(store,async request=>{
    requests.push(request);
    if (requests.length===1) throw new Error("Offline");
    return "Pending";
  });
  await expect(service.agentTurns.tick(now)).rejects.toThrow("Offline");
  answer(store,first,now+1);
  await service.agentTurns.tick(now+1);
  await service.agentTurns.tick(now+599_999);
  expect(requests.map(request=>request.cwd)).toEqual([first,second].map(id=>store.assistant.home(id).path));
  await service.agentTurns.tick(now+601_000);
  expect(requests).toHaveLength(3);
  expect(JSON.parse(requests[2]!.prompt)).toEqual({pending:2});
  const reopened=fixture.reopen();
  const restarted=assistantService(reopened,async request=>{requests.push(request);return "";});
  await restarted.service.agentTurns.tick(now+602_000);
  expect(requests).toHaveLength(4);
  expect(reopened.assistant.threads({id:first,scope:"agent"})).toHaveLength(1);
});

test("repeated notices preserve dialogue for sending, learning and compaction without hiding the timeline",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const {assistant}=store;
  const id=assistant.saveAgent(active);
  const target={id,scope:"agent"} as const;
  const start=assistant.turns.open(id);
  const {thread}=start;
  assistant.turns.beginWork(start,"intro",Date.now());
  assistant.turns.finish(start,"greeting","intro","Welcome");
  const now=Date.now();
  answer(store,id,now);
  let count=0;
  const prompts:Completion[]=[];
  const notices:Completion[]=[];
  const {service}=assistantService(store,async request=>{
    if (request.background) {
      notices.push(request);
      return `Pending ${++count}`;
    }
    prompts.push(request);
    return "Reply";
  });
  const api=service.requests(()=>{});
  const address={...target,thread,operation:"chat"} as const;
  await api.generate({...address,prompt:"Original"});
  for (let index=0;index<40;index++) await service.agentTurns.tick(now+index*601_000);
  const latest=assistant.conversations(target,thread);
  expect(latest.messages.map(item=>item.agentTurn)).toEqual(Array(40).fill("notice"));
  const dialogue=["Welcome","Original","Reply"];
  expect(assistant.conversations(target,thread,latest.before).messages.map(item=>item.body)).toEqual(dialogue);
  expect(assistant.modelHistory(target,thread).map(item=>item.body)).toEqual(dialogue);
  const context=assistant.prepareCompaction(target,thread)!.context;
  expect(context.history.map(item=>item.body)).toEqual([...dialogue,"Pending 40"]);
  expect(context.history[0]?.agentTurn).toBe("greeting");
  expect(context.history.at(-1)?.agentTurn).toBe("notice");
  expect(assistant.threadReference(thread).body).toContain("Agent notification: Pending 39");
  await api.generate({...address,prompt:"Continue"});
  expect(prompts[1]!.piSession!.history).toEqual(context.history);
  assistant.prepareCompaction(target,thread)!.finish({summary:"Recap",before:50,after:10});
  expect(assistant.chatContext(target,thread)).toEqual({history:[],recap:"Recap"});
  notices.length=0;
  await service.agentTurns.tick(now+40*601_000);
  expect(JSON.parse(notices[0]!.prompt)).toEqual({pending:1,recap:"Recap"});
  await api.generate({...address,prompt:"Reset",freshSession:true});
  expect(assistant.chatContext(target,thread).history.map(item=>item.body)).toEqual(["Reset","Reply"]);
  expect(assistant.modelHistory(target,thread).map(item=>item.body)).toEqual(["Reset","Reply"]);
});

test("paused personal and other agent outboxes do not block a free agent's notice",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  configureModel(store);
  const queued={id:store.assistant.saveAgent(active),scope:"agent"} as const;
  const free=store.assistant.saveAgent({...active,name:"Available"});
  const now=Date.now();
  answer(store,queued.id,now-1);
  answer(store,free,now);
  const requests:Completion[]=[];
  const service:Assistant=new Assistant(store,{models:async()=>[choice],complete:async request=>{
    requests.push(request);
    return "Received";
  }},()=>{}, {errors:new MeetingErrors(()=>{}),media:{preview:async()=>""},pendingThreads:target=>outboxes.pendingThreads(target)});
  const api=service.requests(()=>{});
  const outboxes=new ChatOutboxes(api,address=>service.outboxState(address),()=>{});
  for (const target of [queued,{id:"",scope:"personal"} as const]) {
    const thread=store.assistant.append(target,undefined,"assistant","Earlier");
    const address={...target,thread};
    const request={...address,prompt:"Later",expected:choice};
    await outboxes.requests.changeOutbox({...address,command:{action:"add",item:{id:"pending",request},error:"Offline"}});
    await outboxes.requests.changeOutbox({...address,command:{action:"pause"}});
  }
  expect(outboxes.pending).toBe(true);
  await service.agentTurns.tick(now);
  await service.agentTurns.tick(now+1);
  expect(requests.map(request=>request.cwd)).toEqual([store.assistant.home(free).path]);
  expect(outboxes.pendingThreads(queued).size).toBe(1);
});

test("a pending user retry, recording, paused agent or queued input blocks dispatch; interruption closes the review only",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const id=store.assistant.saveAgent({...initial,unattended:{expected:null,choice}});
  const target={id,scope:"agent"} as const;
  answer(store,id);
  const {service,api,requests,available,queue}=pendingTurn(store);
  const tick=()=>service.agentTurns.tick();
  await tick();
  store.assistant.saveAgent({...store.assistant.agent(id),paused:false});
  available(false);
  await tick();
  available(true);
  queue.add("draft");
  await tick();
  queue.clear();
  expect(requests).toBeEmpty();
  const failed=store.assistant.acceptQuestion({...target,prompt:"Retry me"},{choice,manual:true});
  store.assistant.failQuestion(failed,false,false);
  const address={...target,thread:failed.thread};
  await tick();
  expect(requests).toBeEmpty();
  expect((await api.conversations(address)).failure?.retry?.attempt).toBe(failed.attempt);
  const next=store.assistant.acceptQuestion({...address,prompt:"Continue"},{choice,manual:true});
  store.assistant.finishQuestion(target,next,"Ready");
  const running=tick();
  expect(requests[0]).toMatchObject(choice);
  const read=requests[0]!.tools!.execute("inbox_read",{});
  const state=await api.conversations(address);
  expect(state.review).toBeDefined();
  available(false);
  await expect(read).rejects.toThrow();
  await running;
  expect(service.busy).toBe(false);
  expect((await api.conversations(address)).messages).toHaveLength(3);
  expect(store.tasks.signals.due(Date.now())[0]!.count).toBe(1);
  expect(()=>api.reviewTool({...address,review:state.review!.id,allow:true})).toThrow();
});

test.each(["pause","model","account","stop"])("%s before approval prevents dispatch and preserves the event",async reason=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const id=store.assistant.saveAgent(active);
  answer(store,id);
  const {service,api,requests,provider}=pendingTurn(store);
  const running=service.agentTurns.tick();
  const target={id,scope:"agent"} as const;
  const thread=(await api.conversations(target)).activeThread!;
  const address={...target,thread};
  const tools=requests[0]!.tools!;
  const read=tools.execute("inbox_read",{});
  const state=await api.conversations(address);
  await api.reviewTool({...address,review:state.review!.id,allow:true});
  const events=JSON.parse(await read).events;
  const dispatch=tools.execute("thread_launch",{event_ids:[events[0].event_id],client_request_id:"queue",message:"Check"});
  const proposal=await api.conversations(address);
  expect(proposal.review).toMatchObject({kind:"workers",action:"launch"});
  if (reason==="pause") await api.saveAgent({...store.assistant.agent(id),paused:true});
  if (reason==="model") store.assistant.saveModels(id,{unattended:{expected:choice,choice:{...choice,thinking:"low"}}});
  if (reason==="account") provider.accountRevision++;
  if (reason==="stop") await api.interrupt({...address,runId:proposal.runId!});
  service.agentTurns.recheck();
  await expect(dispatch).rejects.toThrow();
  await running;
  expect(store.tasks.signals.list(id,0,1)).toHaveLength(1);
  expect(store.tasks.inbox(id).tasks).toBeEmpty();
  expect((await api.conversations(address)).messages).toBeEmpty();
});
