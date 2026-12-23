import { expect, test } from "bun:test";
import type { ChatTarget } from "../src/contract/assistant";
import type { Completion, ToolAccess } from "../src/contract/provider";
import { assistantService } from "./fixtures/assistant";
import { initial } from "./fixtures/agent-conversation";
import { LibraryFixture } from "./fixtures/library";

const personal={id:"",scope:"personal"} as const;

async function begin(fixture:LibraryFixture,target:ChatTarget=personal) {
  const answer=Promise.withResolvers<string>();
  const granted=Promise.withResolvers<ToolAccess>();
  const requests:Completion[]=[];
  const {service,provider}=assistantService(fixture.store,async input=>{
    requests.push(input);
    granted.resolve(input.tools!);
    return answer.promise;
  });
  const api=service.requests(()=>{});
  const thread=await api.sendChat({...target,prompt:"Organize chats"});
  const address={...target,thread};
  const tools=await granted.promise;
  const state=()=>service.conversation(address);
  async function decide(allow=true) {
    for (let index=0;index<50 && !state().review;index++) await Bun.sleep(1);
    const review=state().review!;
    await api.reviewTool({...address,review:review.id,allow});
    return review;
  }
  async function approve(name:string,args:object) {
    const pending=tools.execute(name,args);
    await decide();
    return JSON.parse(await pending);
  }
  async function finish() {
    answer.resolve("Done");
    await Bun.sleep(0);
  }
  return {thread,tools,api,requests,provider,service,address,state,decide,approve,finish};
}

test("personal list and search show only other available thread metadata after review",async()=>{
  using fixture=new LibraryFixture();
  const {assistant,library}=fixture.store;
  const meeting=assistant.append({id:fixture.id},undefined,"user","Weekly plan");
  assistant.append({id:fixture.id},meeting,"assistant","機密の資料 🐈");
  const agent=assistant.saveAgent(initial);
  const agentChat=assistant.append({id:agent,scope:"agent"},undefined,"user","Weekly backup");
  const hidden=assistant.append(personal,undefined,"user","Hidden weekly");
  assistant.update({...personal,thread:hidden,archived:true});
  assistant.append({id:fixture.other},undefined,"user","Deleted weekly");
  library.organize({id:fixture.other,trashed:true});
  const chat=await begin(fixture);
  const args={title_contains:"weekLY",limit:1,statuses:["idle"]};
  const first=await chat.approve("thread_list",args);
  expect(first.threads).toHaveLength(1);
  const next=await chat.approve("thread_list",{...args,cursor:first.next_cursor});
  expect([...first.threads,...next.threads].map(item=>item.thread_id).sort()).toEqual([meeting,agentChat].sort());
  expect(next.next_cursor).toBeUndefined();
  await expect(Promise.resolve(chat.tools.execute("thread_list",{cursor:first.next_cursor}))).rejects.toThrow("cursor");
  const result=await chat.approve("thread_search",{query:"資料"});
  expect(result.threads).toMatchObject([{thread_id:meeting,source:"meeting",title:"Weekly plan",owner:"朝会"}]);
  expect(JSON.stringify(result)).not.toContain("機密");
  const list=await chat.approve("thread_list",{});
  expect(list.threads).toHaveLength(2);
  for (const id of [hidden,chat.thread,"missing"]) {
    await expect(Promise.resolve(chat.tools.execute("thread_read",{thread_id:id}))).rejects.toThrow("unavailable");
  }
  await chat.finish();
});

test("meeting chat pages bound Unicode text, keep older items and never share more than approved",async()=>{
  using fixture=new LibraryFixture();
  const {assistant}=fixture.store;
  const thread_id=assistant.append(personal,undefined,"user","Original");
  assistant.append(personal,thread_id,"assistant","あ😀い😁う");
  const chat=await begin(fixture,{id:fixture.id});
  const read=(args:object)=>chat.approve("thread_read",{thread_id,...args});
  const first=await read({max_characters:2});
  expect(first.items).toMatchObject([{text:"あ😀",truncated:true}]);
  expect(first.text_offset).toBe(2);
  expect(first.next_cursor).toBeUndefined();
  const next=await read({item_cursor:first.item_cursor,text_offset:first.text_offset,limit:1});
  expect(next.items).toMatchObject([{text:"い😁う",text_offset:2}]);
  const last=await read({cursor:next.next_cursor});
  expect(last.items).toMatchObject([{role:"user",text:"Original"}]);
  expect(last.next_cursor).toBeUndefined();
  for (const args of [{item_cursor:first.item_cursor},{text_offset:2},{cursor:"wrong"},{max_characters:0},{limit:41},{view:"other"}]) {
    await expect(Promise.resolve(chat.tools.execute("thread_read",{thread_id,...args}))).rejects.toThrow();
  }
  const pending=chat.tools.execute("thread_read",{thread_id});
  expect(chat.state().review).toMatchObject({kind:"threads",action:"read",messages:[{body:"あ😀い😁う"},{body:"Original"}]});
  await chat.decide(false);
  expect(JSON.parse(await pending)).toEqual({success:false,approval:"declined",error:"Declined. Do not retry."});
  await expect(Promise.resolve(chat.tools.execute("thread_read",{thread_id}))).rejects.toThrow();
  await chat.finish();
  expect(JSON.stringify(assistant.conversations({id:fixture.id},chat.thread))).not.toContain("Original");
});

test("recheck page, owner and title after approval, even if a chat permits automatic actions",async()=>{
  using fixture=new LibraryFixture();
  const {assistant,library}=fixture.store;
  const target={id:fixture.id};
  const thread_id=assistant.append(target,undefined,"user","Draft");
  const chat=await begin(fixture);
  await chat.api.setChatApproval({...chat.address,previous:"autoReview",mode:"fullAccess"});
  const rename=chat.tools.execute("thread_update",{thread_id,title:"Approved"});
  await chat.api.updateThread({...target,thread:thread_id,title:"Renamed elsewhere"});
  await chat.decide();
  await expect(Promise.resolve(rename)).rejects.toThrow("changed");
  expect(assistant.thread(target,thread_id)?.title).toBe("Renamed elsewhere");
  const read=chat.tools.execute("thread_read",{thread_id});
  assistant.append(target,thread_id,"assistant","Not approved");
  await chat.decide();
  await expect(Promise.resolve(read)).rejects.toThrow("changed");
  const removed=chat.tools.execute("thread_read",{thread_id});
  library.organize({...target,trashed:true});
  await chat.decide();
  await expect(Promise.resolve(removed)).rejects.toThrow("unavailable");
  await chat.finish();
});

test("idle launches are idempotent, never run a model and support rename and archive after reopen",async()=>{
  using fixture=new LibraryFixture();
  const chat=await begin(fixture,{id:fixture.id});
  const args={client_request_id:"first",title:"Future work"};
  const created=await chat.approve("thread_launch",args);
  expect(created.delivery).toBe("created");
  const {thread_id}=created;
  expect(await chat.approve("thread_launch",args)).toMatchObject({thread_id,delivery:"duplicate"});
  await expect(chat.approve("thread_launch",{...args,title:"Other"})).rejects.toThrow("already used");
  await expect(chat.approve("delegate_task",{client_request_id:"first",task:"Wrong destination"})).rejects.toThrow("already used");
  expect(await chat.approve("thread_update",{thread_id,title:"Later"})).toMatchObject({thread_id,title:"Later"});
  expect(chat.requests).toHaveLength(1);
  await chat.finish();
  const {assistant}=fixture.reopen();
  expect(assistant.threads(personal)).toMatchObject([{title:"Later",id:thread_id}]);
  expect(assistant.conversations(personal,thread_id).messages).toBeEmpty();
  assistant.update({...personal,thread:thread_id,archived:true});
  expect(assistant.chatLinks([thread_id])).toBeEmpty();
});
