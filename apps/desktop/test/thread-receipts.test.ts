import { expect, test } from "bun:test";
import { LibraryFixture } from "./fixtures/library";
import { begin, personal, until } from "./fixtures/thread-conversation";

test("stopping a read from either chat withdraws both decisions and prevents restart",async()=>{
  for (const side of ["parent","child"]) {
    using fixture=new LibraryFixture();
    const source=fixture.store.assistant.append(personal,undefined,"user","Private background");
    const result=Promise.withResolvers<string>();
    const chat=await begin(fixture,async input=>{
      try { result.resolve(await input.tools!.execute("thread_read",{thread_id:source})); }
      catch { result.resolve("stopped"); }
      return "Late answer";
    });
    const {thread_id,run_id}=await chat.approve("thread_launch",{title:"Research",message:"Check",client_request_id:"once"});
    const child={...personal,thread:thread_id};
    await until(()=>!!chat.state().review);
    const review=chat.state().review!.id;
    expect(chat.service.conversation(child).review?.id).toBe(review);
    const caller=side==="parent" ? chat.address : child;
    await chat.api.stopThreadRun({...caller,parent:chat.thread,destination:thread_id,run:run_id,notification:false});
    for (const address of [child,chat.address]) {
      expect(chat.service.conversation(address).review).toBeUndefined();
      expect(()=>chat.api.reviewTool({...address,review,allow:true})).toThrow();
    }
    expect(await result.promise).toBe("stopped");
    expect(await chat.api.pendingChatReviews({})).toBeEmpty();
    await chat.finish();
    const {assistant,threadRuns}=fixture.reopen();
    expect(threadRuns.read(chat.thread,thread_id,run_id).status).toBe("cancelled");
    expect(assistant.restarts.pending(run_id)).toBeEmpty();
    expect(assistant.conversationDetail(personal,thread_id).messages.map(item=>item.body)).toEqual(["Check"]);
    expect(threadRuns.pending).toBe(false);
  }
});

test("declined, missing and ambiguous acknowledgements are never successful duplicates",async()=>{
  using fixture=new LibraryFixture();
  const thread_id=fixture.store.assistant.append(personal,undefined,"user","Editor");
  const attempts:string[]=[];
  const chat=await begin(fixture,async(_input,signal,_delta,register)=>{
    register?.(async({prompt},consumed)=>{
      const {message}=JSON.parse(prompt);
      attempts.push(message);
      if (message==="rejected") return false;
      if (message==="lost") throw new Error("No receipt");
      if (message==="saved") {
        consumed();
        throw new Error("Connection ended after receipt");
      }
      return true;
    });
    return new Promise((_,reject)=>signal.addEventListener("abort",()=>reject(signal.reason),{once:true}));
  });
  const send=(message:string)=>chat.approve("thread_send",{thread_id,message,client_request_id:message});
  const {run_id}=await send("first");
  for (const message of ["rejected","lost","not-confirmed"]) {
    const reason=message==="rejected" ? "Delivery declined" : "Delivery unconfirmed";
    await expect(send(message)).rejects.toThrow(reason);
    await expect(send(message)).rejects.toThrow(reason);
  }
  expect(await send("saved")).toMatchObject({run_id,delivery:"steered"});
  expect(await send("saved")).toMatchObject({run_id,delivery:"duplicate"});
  expect(attempts).toEqual(["rejected","lost","not-confirmed","saved"]);
  expect(chat.store.assistant.conversations(personal,thread_id).messages.map(item=>item.body)).toEqual(["Editor","first","saved"]);
  await chat.approve("thread_interrupt",{thread_id,run_id});
  await expect(send("lost")).rejects.toThrow("Delivery unconfirmed");
  await chat.finish();
  expect(chat.requests).toHaveLength(1);
});

test("compaction at the same message position invalidates a review and a queued request",async()=>{
  using fixture=new LibraryFixture();
  const {assistant,threadRuns}=fixture.store;
  function history() {
    const thread=assistant.append(personal,undefined,"user","History");
    assistant.append(personal,thread,"assistant","Reply");
    return thread;
  }
  const recap={summary:"New recap",before:100,after:10};
  const chat=await begin(fixture);
  const thread_id=history();
  const pending=chat.tools.execute("thread_send",{thread_id,message:"Check",client_request_id:"send"});
  await until(()=>!!chat.state().review);
  assistant.prepareCompaction(personal,thread_id)!.finish(recap);
  await chat.decide();
  await expect(Promise.resolve(pending)).rejects.toThrow("changed");
  expect(chat.requests).toBeEmpty();
  await chat.finish();
  const parent=assistant.acceptQuestion({...personal,prompt:"Task"},{manual:true});
  const destination=history();
  const model={provider:"fixture",model:"mock"};
  const through=assistant.chatPosition(personal,destination)!;
  threadRuns.reserve({parent:parent.thread,attempt:parent.attempt,connection:"test",model,recipient:model,request:"queue",prompt:"Check",
    route:{destination,through,mode:"queue"}});
  const job=threadRuns.next([],false)!;
  assistant.prepareCompaction(personal,destination)!.finish(recap);
  expect(assistant.chatPosition(personal,destination)).toBe(through);
  expect(()=>threadRuns.start(job,personal)).toThrow("history changed");
  expect(assistant.conversations(personal,destination).messages.map(item=>item.body)).toEqual(["History","Reply"]);
});

test("implicit waits receive one outstanding result before a later request, explicit waits stay pinned",async()=>{
  using fixture=new LibraryFixture();
  const thread_id=fixture.store.assistant.append(personal,undefined,"user","Editor");
  const response=Promise.withResolvers<string>();
  const chat=await begin(fixture,async input=>JSON.parse(input.prompt).message==="first" ? "First result" : response.promise);
  const send=(message:string)=>chat.approve("thread_send",{thread_id,message,client_request_id:message,mode:"queue"});
  const first=await send("first");
  const run=(id:string)=>chat.store.threadRuns.read(chat.thread,thread_id,id);
  await until(()=>run(first.run_id).status==="completed");
  const second=await send("second");
  const wait=(run_id?:string)=>chat.approve("thread_wait",{thread_id,timeout_ms:1,...(run_id && {run_id})});
  expect(await wait(second.run_id)).toMatchObject({run_id:second.run_id,timed_out:true});
  expect(run(first.run_id).delivery).toBe("pending");
  expect(await wait()).toMatchObject({run_id:first.run_id,excerpt:"First result",timed_out:false});
  expect(run(first.run_id).delivery).toBe("received");
  expect(run(second.run_id).delivery).toBe("pending");
  expect(await wait()).toMatchObject({run_id:second.run_id,timed_out:true});
  response.resolve("Second result");
  await until(()=>run(second.run_id).status==="completed");
  expect(await wait()).toMatchObject({run_id:second.run_id,excerpt:"Second result"});
  await chat.finish();
  expect(chat.requests).toHaveLength(2);
});
