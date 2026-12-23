import { expect, test } from "bun:test";
import { LibraryFixture } from "./fixtures/library";
import { begin, personal, until } from "./fixtures/thread-conversation";

test("confirmed send shares only destination history, then reports one bounded result when idle",async()=>{
  using fixture=new LibraryFixture();
  const {assistant,threadRuns}=fixture.store;
  const target={id:fixture.id};
  const thread_id=assistant.append(target,undefined,"user","Prior question");
  const answer="😀".repeat(2001);
  const chat=await begin(fixture,async input=>JSON.parse(input.prompt).origin==="thread" ? answer : "Report");
  const args={thread_id,message:"Please check",client_request_id:"check"};
  const pending=chat.tools.execute("thread_send",args);
  expect(chat.requests).toBeEmpty();
  expect(await chat.decide()).toMatchObject({action:"send",prompt:args.message,model:{model:"mock"},steer:false});
  const {run_id,delivery}=JSON.parse(await pending);
  expect(delivery).toBe("queued");
  await until(()=>threadRuns.read(chat.thread,thread_id,run_id).status==="completed");
  expect(await chat.approve("thread_send",args)).toMatchObject({run_id,delivery:"duplicate"});
  expect(chat.requests).toHaveLength(1);
  const request=JSON.parse(chat.requests[0]!.prompt);
  expect(request).toMatchObject({origin:"thread",message:args.message,context:{history:[{body:"Prior question"}]}});
  expect(request.context.history).toHaveLength(1);
  expect(chat.requests[0]!.prompt).not.toContain("Private parent message");
  expect(chat.requests[0]!.prompt).not.toContain("予算");
  expect(chat.state().messages[0]?.requests?.[0]).toMatchObject({status:"completed",delivery:"pending",excerpt:null});
  expect((await assistant.searchChats({query:"Report"})).items).toBeEmpty();
  await chat.finish();
  expect(chat.requests).toHaveLength(2);
  expect(JSON.parse(chat.requests[1]!.prompt)).toEqual({origin:"thread_result",status:"completed",excerpt:"😀".repeat(2000),truncated:true});
  expect(chat.requests[0]!.tools?.definitions.map(tool=>tool.name)).toEqual(["thread_list","thread_search","thread_read"]);
  expect(chat.requests[1]!.tools).toBeUndefined();
  for (const input of chat.requests) {
    expect(input.external).toBeUndefined();
    expect(input.images).toBeUndefined();
  }
  expect((await assistant.searchChats({query:"Report"})).items).toBeEmpty();
  const reopened=fixture.reopen();
  expect(reopened.threadRuns.incoming(chat.thread).items).toBeEmpty();
  expect(JSON.stringify(reopened.threadRuns.incoming(thread_id))).not.toContain("Report");
  const page=reopened.assistant.conversations(personal,chat.thread);
  expect(page.messages[0]?.requests).toBeUndefined();
  expect(page.messages[1]?.requests).toMatchObject([{id:run_id,delivery:"notified"}]);
  expect(page.messages.at(-1)).toMatchObject({threadOrigin:"notice",body:"Report",notice:{status:"completed",finished:page.messages[1]?.requests?.[0]?.finished}});
  expect(page.visibleReply).toEqual({index:2,attempt:run_id});
  expect((await reopened.assistant.searchChats({query:"Report"})).items).toBeEmpty();
  expect(reopened.threadRuns.pending).toBe(false);
  expect(reopened.assistant.conversations(target,thread_id).messages.map(item=>item.threadOrigin)).toEqual([undefined,"request","answer"]);
  expect(reopened.assistant.modelHistory(target,thread_id).map(item=>item.body)).toEqual(["Prior question"]);
});

test("both chats see one read decision, only the first choice applies and waiting reveals no page",async()=>{
  using fixture=new LibraryFixture();
  const source=fixture.store.assistant.append(personal,undefined,"user","Private background");
  const ready=Promise.withResolvers<void>();
  const result=Promise.withResolvers<string>();
  const chat=await begin(fixture,async input=>{
    await ready.promise;
    const tools=input.tools!;
    await expect(Promise.resolve(tools.execute("thread_send",{}))).rejects.toThrow("unavailable");
    result.resolve(await tools.execute("thread_read",{thread_id:source}));
    return "Confirmed";
  });
  const {thread_id,run_id}=await chat.approve("thread_launch",{title:"Research",message:"Check",client_request_id:"once"});
  const child={...personal,thread:thread_id};
  const wait=chat.tools.execute("thread_wait",{thread_id,run_id,timeout_ms:3000});
  await chat.decide();
  await until(()=>chat.state().review?.kind==="workerWait");
  ready.resolve();
  const delivery=JSON.parse(await wait);
  expect(delivery).toMatchObject({status:"waitingForUser",tool:"thread_read",thread_id,run_id});
  expect(JSON.stringify(delivery)).not.toContain("Private background");
  const review=chat.state().review!;
  expect(review).toMatchObject({kind:"threads",action:"read",route:{destination:"Research",model:{provider:"fixture",model:"mock"}}});
  expect(chat.service.conversation(child).review).toEqual(review);
  expect((await chat.api.pendingChatReviews({})).map(item=>item.thread)).toEqual([thread_id]);
  const allow={review:review.id,allow:true};
  expect(()=>chat.api.reviewTool({...personal,thread:source,...allow})).toThrow();
  expect(()=>chat.api.reviewTool({...chat.address,...allow,review:"stale"})).toThrow();
  chat.api.reviewTool({...child,...allow});
  expect(()=>chat.api.reviewTool({...chat.address,...allow,allow:false})).toThrow();
  expect(JSON.parse(await result.promise).items).toMatchObject([{text:"Private background"}]);
  expect(chat.state().review).toBeUndefined();
  await chat.finish();
});

test("a parent can decline a read and suppressing automatic return invalidates the old route",async()=>{
  using fixture=new LibraryFixture();
  const thread_id=fixture.store.assistant.append(personal,undefined,"user","Editor");
  const source=fixture.store.assistant.append(personal,undefined,"user","Private background");
  const denied=Promise.withResolvers<string>(),changed=Promise.withResolvers<string>();
  const chat=await begin(fixture,async input=>{
    const tools=input.tools!;
    denied.resolve(await tools.execute("thread_search",{query:"Private background"}));
    await expect(Promise.resolve(tools.execute("thread_search",{query:"Private"}))).rejects.toThrow("unavailable");
    try { changed.resolve(await tools.execute("thread_read",{thread_id:source})); }
    catch (reason) { changed.resolve(String(reason)); }
    return "No data";
  });
  const {run_id}=await chat.approve("thread_send",{thread_id,message:"Check",client_request_id:"once"});
  const review=await chat.decide(false);
  expect(review).toMatchObject({action:"search",route:{destination:"Editor",recipient:{model:"mock"}}});
  expect(JSON.parse(await denied.promise)).toMatchObject({success:false});
  await until(()=>!!chat.state().review);
  await chat.api.stopThreadRun({...chat.address,parent:chat.thread,destination:thread_id,run:run_id,notification:true});
  await chat.decide();
  expect(await changed.promise).toContain("route changed");
  await chat.finish();
  expect(chat.requests).toHaveLength(1);
});

test("a wait wakes on completion, a full read consumes only its own result, neither triggers a second delivery",async()=>{
  using fixture=new LibraryFixture();
  const thread_id=fixture.store.assistant.append(personal,undefined,"user","History");
  const response=Promise.withResolvers<string>();
  const chat=await begin(fixture,async()=>response.promise);
  const send=(message:string)=>chat.approve("thread_send",{thread_id,message,client_request_id:message});
  const first=await send("first");
  const timeout=await chat.approve("thread_wait",{thread_id,timeout_ms:1});
  expect(timeout).toMatchObject({run_id:first.run_id,status:"running",timed_out:true});
  expect(timeout.next).toContain("Do not poll");
  const pending=chat.tools.execute("thread_wait",{thread_id,timeout_ms:1000});
  await chat.decide();
  await Bun.sleep(0);
  response.resolve("あ😀いう");
  expect(JSON.parse(await pending)).toMatchObject({run_id:first.run_id,status:"completed",excerpt:"あ😀いう",timed_out:false});
  const second=await send("second");
  const run=()=>chat.store.threadRuns.read(chat.thread,thread_id,second.run_id);
  await until(()=>run().status==="completed");
  const read=(args:object)=>chat.approve("thread_read",{thread_id,limit:1,...args});
  const page=await read({max_characters:2});
  expect(page.items).toMatchObject([{text:"あ😀",thread_origin:"answer",run_id:second.run_id}]);
  await read({item_cursor:page.item_cursor,text_offset:3});
  expect(run().delivery).toBe("pending");
  await read({item_cursor:page.item_cursor,text_offset:page.text_offset});
  expect(run().delivery).toBe("received");
  await chat.finish();
  expect(chat.requests).toHaveLength(2);
  expect(chat.store.assistant.threads(personal).find(item=>item.id===thread_id)?.unreadReply).toBeTruthy();
});

test("launch is independent, receipts share one budget and a rejected launch leaves no empty thread",async()=>{
  using fixture=new LibraryFixture();
  const chat=await begin(fixture);
  const launch=(index:number)=>chat.approve("thread_launch",{title:`Plan ${index}`,message:"Draft",client_request_id:`plan-${index}`});
  const first=await launch(0);
  expect(await launch(0)).toMatchObject({run_id:first.run_id,thread_id:first.thread_id,delivery:"duplicate"});
  for (let index=1;index<11;index++) await launch(index);
  await expect(launch(11)).rejects.toThrow("Run limit");
  await chat.finish();
  expect(chat.requests).toHaveLength(11);
  for (const input of chat.requests) expect(JSON.parse(input.prompt)).toEqual({origin:"thread",message:"Draft"});
  expect(chat.store.assistant.threads(personal)).toHaveLength(12);
  expect(chat.state().messages.at(-1)?.requests).toHaveLength(11);
  expect(chat.state().messages.at(-1)?.requests?.every(item=>item.delivery==="none")).toBe(true);
});

test("auto steers only its own request; cancellation targets one run or the remaining queue",async()=>{
  using fixture=new LibraryFixture();
  const thread_id=fixture.store.assistant.append(personal,undefined,"user","History");
  const inputs:string[]=[];
  const chat=await begin(fixture,async(_input,signal,_delta,register)=>{
    register?.(async({prompt},consumed)=>{ inputs.push(prompt);consumed();return true; });
    return new Promise((_,reject)=>signal.addEventListener("abort",()=>reject(signal.reason),{once:true}));
  });
  const send=(message:string,mode="auto")=>chat.approve("thread_send",{thread_id,message,client_request_id:message,mode});
  const running=await send("first");
  expect(await send("more")).toMatchObject({delivery:"steered",run_id:running.run_id});
  expect(await send("more")).toMatchObject({delivery:"duplicate"});
  expect(inputs.map(input=>JSON.parse(input))).toEqual([{origin:"thread",message:"more"}]);
  expect(chat.store.assistant.conversations(personal,thread_id).messages.at(-1)).toMatchObject({steer:true,threadOrigin:"request",body:"more"});
  const queued=await send("later","queue");
  expect(queued.delivery).toBe("queued");
  await expect(Promise.resolve(chat.tools.execute("thread_interrupt",{thread_id,run_id:"unrelated"}))).rejects.toThrow("No matching");
  expect(await chat.approve("thread_interrupt",{thread_id,run_id:queued.run_id})).toMatchObject({cancelled:[queued.run_id]});
  expect(await chat.approve("thread_interrupt",{thread_id})).toMatchObject({cancelled:[running.run_id]});
  await chat.finish();
  expect(chat.requests).toHaveLength(1);
  expect(chat.state().messages.at(-1)?.requests?.map(item=>[item.status,item.delivery])).toEqual([["cancelled","held"],["cancelled","held"]]);
});

test("a user's active turn is neither steered nor stopped, and a queue cannot include an unapproved later reply",async()=>{
  using fixture=new LibraryFixture();
  const chat=await begin(fixture);
  const thread_id=await chat.api.sendChat({...personal,prompt:"Manual turn"});
  const send=(message:string)=>chat.approve("thread_send",{thread_id,message,client_request_id:message});
  const cancelled=await send("cancel");
  expect(await chat.approve("thread_interrupt",{thread_id})).toMatchObject({cancelled:[cancelled.run_id]});
  expect(chat.service.conversation({...personal,thread:thread_id}).running).toBe(true);
  expect(await send("continue")).toMatchObject({delivery:"queued"});
  expect(chat.requests).toBeEmpty();
  await chat.finish();
  expect(chat.requests).toHaveLength(2);
  expect(JSON.parse(chat.requests[0]!.prompt).context.history.map((item:{body:string})=>item.body)).toEqual(["Manual turn"]);
  expect(chat.store.assistant.conversations(personal,thread_id).messages.map(item=>item.body)).toEqual(["Manual turn","Parent finished","continue","Done"]);
});

test("stopping the parent suppresses automatic return even if the answer is already saved",async()=>{
  using fixture=new LibraryFixture();
  const chat=await begin(fixture);
  const thread_id=chat.store.assistant.append(personal,undefined,"user","Shared");
  await chat.approve("thread_send",{thread_id,message:"Work",client_request_id:"once"});
  await until(()=>chat.state().messages[0]?.requests?.[0]?.status==="completed");
  await chat.api.interrupt({...chat.address,runId:chat.state().runId!});
  expect(()=>chat.tools.execute("thread_send",{thread_id,message:"Again",client_request_id:"again"})).toThrow();
  await chat.finish();
  expect(chat.requests).toHaveLength(1);
  expect(fixture.reopen().threadRuns.read(chat.thread,thread_id).delivery).toBe("held");
});

test("stale approvals, other users' attempts and a stopped notification cannot release a result",async()=>{
  using fixture=new LibraryFixture();
  const report=Promise.withResolvers<string>();
  const chat=await begin(fixture,async input=>JSON.parse(input.prompt).origin==="thread" ? "Answer" : report.promise);
  const thread_id=chat.store.assistant.append(personal,undefined,"user","Shared");
  const other=chat.store.assistant.append(personal,undefined,"user","Other");
  const args={thread_id,message:"Work",client_request_id:"once"};
  const pending=chat.tools.execute("thread_send",args);
  chat.store.assistant.append(personal,thread_id,"assistant","Changed");
  await chat.decide();
  await expect(Promise.resolve(pending)).rejects.toThrow("changed");
  const {run_id}=await chat.approve("thread_send",args);
  expect(()=>chat.store.threadRuns.read(other,thread_id,run_id)).toThrow("unavailable");
  const stop={...chat.address,parent:chat.thread,destination:thread_id,run:run_id,notification:true};
  expect(()=>chat.api.stopThreadRun({...stop,thread:thread_id})).toThrow();
  const finishing=chat.finish();
  await until(()=>chat.requests.length===2);
  await chat.api.stopThreadRun(stop);
  report.resolve("Late report");
  await finishing;
  expect(chat.state().messages.at(-1)?.requests?.[0]?.delivery).toBe("held");
  expect(chat.state().messages.some(item=>item.threadOrigin==="notice")).toBe(false);
});

test("a session reset invalidates queued access; reopening without a verified connection never resends",async()=>{
  using fixture=new LibraryFixture();
  const {assistant,threadRuns}=fixture.store;
  const parent=assistant.acceptQuestion({...personal,prompt:"Start"},{manual:true});
  const destination=assistant.append(personal,undefined,"user","Old session");
  const model={provider:"fixture",model:"mock"};
  const input={parent:parent.thread,attempt:parent.attempt,connection:"old",model,recipient:model,prompt:"Task",
    route:{destination,mode:"queue" as const,through:assistant.chatPosition(personal,destination)!}};
  const first=threadRuns.reserve({...input,request:"one"});
  const job=threadRuns.next([],false)!;
  const reset=assistant.acceptQuestion({...personal,thread:destination,prompt:"New session",freshSession:true},{manual:true});
  assistant.finishQuestion(personal,reset,"New answer");
  expect(()=>threadRuns.start(job,personal)).toThrow("session changed");
  threadRuns.end(first.run!,"interrupted");
  const route={...input.route,through:assistant.chatPosition(personal,destination)!};
  for (let index=0;index<13;index++) {
    const question=assistant.acceptQuestion({...personal,prompt:`Request ${index}`},{manual:true});
    threadRuns.reserve({...input,route,parent:question.thread,attempt:question.attempt,request:"once"});
  }
  threadRuns.start(threadRuns.next([],false)!,personal);
  const reopened=fixture.reopen();
  const page=reopened.threadRuns.incoming(destination);
  const next=reopened.threadRuns.incoming(destination,page.next);
  expect(page.items).toHaveLength(12);
  expect(next.items).toHaveLength(2);
  expect(new Set([...page.items,...next.items].map(item=>item.id)).size).toBe(14);
  expect([...page.items,...next.items].every(item=>item.status==="interrupted" && item.delivery==="held")).toBe(true);
  expect(reopened.threadRuns.pending).toBe(false);
});
