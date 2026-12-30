import { Database } from "bun:sqlite";
import { expect, test } from "bun:test";
import { join } from "node:path";
import type { AssistantProvider, Completion, ToolAccess } from "../src/contract/provider";
import { defaultPreferences, validatePreferences } from "../src/contract/preferences";
import { ProviderConnection } from "../src/storage/provider-connection";
import { databaseName, Store } from "../src/storage/store";
import { assistantService, automaticModel } from "./fixtures/assistant";
import { initial } from "./fixtures/agent-conversation";
import { LibraryFixture } from "./fixtures/library";

const personal={scope:"personal",id:""} as const;
const model={provider:"fixture",model:"mock"};
const connection="test-connection";
const stall=()=>new Promise<string>(()=>{});

function client(fixture:LibraryFixture,complete:AssistantProvider["complete"]=stall,identity:string|undefined=connection) {
  const {service,provider}=assistantService(fixture.store,complete);
  Object.defineProperty(provider,"connectionId",{configurable:true,value:identity});
  provider.models=async()=>[{...model,vision:true,levels:["high"]}];
  return {service,provider,api:service.requests(()=>{})};
}

async function restart(fixture:LibraryFixture,identity=connection) {
  fixture.reopen(identity);
  const requests:Completion[]=[];
  const {service}=client(fixture,async request=>{
    request.beforeSend?.();
    requests.push(request);
    return "再開した回答";
  },identity);
  service.recovery.start();
  service.dispatch.refresh();
  await Bun.sleep(0);
  for (let index=0;index<50 && service.busy;index++) await Bun.sleep(2);
  expect(service.busy).toBe(false);
  return {service,requests};
}

test("connection generation survives launch, rotates on changes and never shares a profile's identity",()=>{
  using fixture=new LibraryFixture();
  const directory=join(fixture.root,"profile");
  const profile=new ProviderConnection(directory);
  const original=profile.id;
  expect(original).toBeTruthy();
  expect(new ProviderConnection(directory).id).toBe(original);
  expect(new ProviderConnection(join(fixture.root,"different")).id).not.toBe(original);
  profile.rotate();
  expect(profile.id).not.toBe(original);
  expect(new ProviderConnection(directory).id).toBe(profile.id);
});

test("pausing Dreaming for another Agent preserves chat recovery",async()=>{
  using fixture=new LibraryFixture();
  const {api}=client(fixture);
  const id=await api.saveAgent({...initial,...automaticModel});
  const other=await api.saveAgent({...initial,name:"Other"});
  await api.sendChat({scope:"agent",id,prompt:"Interrupted question"});
  await api.saveAgent({...fixture.store.assistant.agent(other),dreaming:false});
  const {requests}=await restart(fixture);
  expect(requests).toHaveLength(1);
});

test("external dispatch disables recovery and manual retry before the result arrives",async()=>{
  using fixture=new LibraryFixture();
  const {api}=client(fixture);
  const thread=await api.sendChat({...personal,prompt:"external operation"});
  const page=await api.conversations({...personal,thread});
  fixture.store.assistant.beforeExternalTool({thread,attempt:page.runId!});
  expect((await restart(fixture)).requests).toEqual([]);
  expect(fixture.store.assistant.conversations(personal,thread).failure?.retry).toBeUndefined();
});

test("interrupted default chats only resume at the originally selected effort",async()=>{
  for (const changed of [false,true]) {
    using fixture=new LibraryFixture();
    const {api}=client(fixture);
    const {preferences}=fixture.store;
    preferences.save({...preferences.read(),chatThinking:"high"});
    await api.sendChat({...personal,prompt:"interrupted"});
    if (changed) preferences.save({...preferences.read(),chatThinking:""});
    const {requests}=await restart(fixture);
    expect(requests.map(request=>request.thinking)).toEqual(changed ? [] : ["high"]);
  }
});

test("a verified interrupted turn restores its selected model, images and acknowledged steering exactly once",async()=>{
  using fixture=new LibraryFixture();
  const {api}=client(fixture,async(_request,_signal,_delta,register)=>{
    register?.(async(_message,consumed)=>{consumed();return true;});
    return stall();
  });
  const choice={...model,thinking:"high" as const};
  const images={...model,jpegs:[Buffer.from([255,216,255,224,255,217]).toString("base64")]};
  const thread=await api.sendChat({...personal,prompt:"質問",choice,images});
  const target={...personal,thread};
  const attempt=(await api.conversations(target)).steerAttempt!;
  expect(await api.steerChat({...target,prompt:"追加",attempt,expected:choice,images})).toBe(true);
  const {service,requests}=await restart(fixture);
  expect(requests).toHaveLength(1);
  const [request]=requests;
  expect(request).toMatchObject({...choice,background:true,images:[...images.jpegs,...images.jpegs]});
  expect(request!.tools).toBeUndefined();
  expect(request!.external).toBeUndefined();
  expect(JSON.parse(request!.prompt)).toMatchObject({request:"質問",followUps:["追加"]});
  expect(request!.system).toContain("Dahlia restarted");
  const result=service.conversation(target);
  expect(result.messages.map(message=>message.body)).toEqual(["質問","追加","再開した回答"]);
  expect(result.messages[1]?.restarted).toBeGreaterThan(0);
  expect(result.failure).toBeUndefined();
  expect(fixture.store.assistant.chatContext(personal,thread).history.some(message=>message.restarted)).toBe(false);
  expect((await restart(fixture)).requests).toHaveLength(0);
});

test("restored turns respect a fresh session and never send changed meeting data or new instructions",async()=>{
  using fixture=new LibraryFixture();
  const {assistant}=fixture.store;
  const thread=assistant.append(personal,undefined,"user","Do not send earlier history");
  const {api}=client(fixture);
  await api.sendChat({...personal,thread,prompt:"New session",freshSession:true});
  await api.sendChat({id:fixture.id,prompt:"Review notes"});
  await api.sendChat({id:fixture.other,prompt:"Same meeting"});
  fixture.store.edit({id:fixture.id,title:"Changed meeting",note:"Updated"});
  const {requests}=await restart(fixture);
  expect(requests.map(item=>JSON.parse(item.prompt).request)).toEqual(["New session","Same meeting"]);
  expect(requests[0]!.prompt).not.toContain("Do not send");
  await client(fixture).api.sendChat({...personal,prompt:"Before changing instructions"});
  fixture.store.preferences.save({...fixture.store.preferences.read(),instructions:"new instructions"});
  expect((await restart(fixture)).requests).toBeEmpty();
});

test("disabled recovery, account changes, explicit interruption, normal quit and ambiguous steering fail closed",async()=>{
  expect(defaultPreferences.continueAfterRestart).toBe(true);
  expect(()=>validatePreferences({...defaultPreferences,continueAfterRestart:1 as unknown as boolean})).toThrow();
  for (const scenario of ["disabled","changed","stop","quit","ambiguous","unverified","search"] as const) {
    using fixture=new LibraryFixture();
    const {api,service}=client(fixture,async(_request,_signal,_delta,register)=>{
      register?.(async()=>false);
      return stall();
    });
    const thread=await api.sendChat({...personal,prompt:scenario,searchMeetings:scenario==="search" ? true : undefined});
    const target={...personal,thread};
    const page=await api.conversations(target);
    if (scenario==="disabled") fixture.store.preferences.save({...fixture.store.preferences.read(),continueAfterRestart:false});
    if (scenario==="stop") await api.interrupt({...target,runId:page.runId!});
    if (scenario==="quit") service.shutdown();
    if (scenario==="ambiguous") expect(await api.steerChat({...target,expected:model,attempt:page.steerAttempt!,prompt:"Additional"})).toBe(false);
    if (scenario==="unverified") fixture.reopen();
    const recovered=await restart(fixture,scenario==="changed" ? "different" : connection);
    expect(recovered.requests,scenario).toBeEmpty();
    expect(recovered.service.conversation(target).failure?.status,scenario).toBe("interrupted");
    expect((await restart(fixture)).requests,scenario).toBeEmpty();
  }
});

test("a later accepted instruction never clears earlier delivery uncertainty",async()=>{
  using fixture=new LibraryFixture();
  let first=true;
  const {api}=client(fixture,async(_request,_signal,_delta,register)=>{
    register?.(async(_input,consumed)=>{
      if (first) { first=false;return false; }
      consumed();
      return true;
    });
    return stall();
  });
  const thread=await api.sendChat({...personal,prompt:"Question"});
  const target={...personal,thread};
  const attempt=(await api.conversations(target)).steerAttempt!;
  expect(await api.steerChat({...target,attempt,expected:model,prompt:"Uncertain"})).toBe(false);
  expect(await api.steerChat({...target,attempt,expected:model,prompt:"Confirmed"})).toBe(true);
  const {requests,service}=await restart(fixture);
  expect(requests).toBeEmpty();
  expect(service.conversation(target).messages.map(message=>message.body)).toEqual(["Question","Confirmed"]);
});

test("missing or changed input, unreadable restart data and invalid preferences never trigger a send",async()=>{
  for (const change of [
    "DELETE FROM chat_images WHERE ordinal=1",
    "UPDATE chat_images SET jpeg=x'FFD8FF00FFD9' WHERE ordinal=0",
    "UPDATE messages SET image_group=NULL",
    "UPDATE messages SET body='Different' WHERE steer=1",
    "UPDATE chat_restarts SET binding='{'",
    "UPDATE chat_restarts SET binding=json_set(binding,'$.target.scope','meeting')",
    "UPDATE chat_restarts SET binding=json_set(binding,'$.source.first','yes')",
    "UPDATE chat_restarts SET binding=json_remove(binding,'$.digest')",
    "UPDATE preferences SET value='{'",
    "UPDATE preferences SET value='null'",
  ]) {
    using fixture=new LibraryFixture();
    const {api}=client(fixture,async(_request,_signal,_delta,register)=>{
      register?.(async(_input,consumed)=>{consumed();return true;});
      return stall();
    });
    const jpeg=Buffer.from([255,216,255,224,255,217]).toString("base64");
    const thread=await api.sendChat({...personal,prompt:"Question",choice:model,images:{...model,jpegs:[jpeg,jpeg]}});
    const target={...personal,thread};
    const attempt=(await api.conversations(target)).steerAttempt!;
    expect(await api.steerChat({...target,prompt:"More",expected:model,attempt})).toBe(true);
    fixture.store.close();
    const database=new Database(join(fixture.root,databaseName));
    try { database.exec(change); }
    finally { database.close();fixture.store=new Store(fixture.root,connection); }
    const {requests,service}=await restart(fixture);
    expect(requests,change).toBeEmpty();
    expect(service.conversation(target).failure?.status).toBe("interrupted");
  }
});

test("stopping a continuation does not wait for the shared catalog or affect another run",async()=>{
  using fixture=new LibraryFixture();
  const thread=await client(fixture).api.sendChat({...personal,prompt:"Interrupted question"});
  fixture.reopen(connection);
  const requests:Completion[]=[];
  const {service,provider,api}=client(fixture,async request=>{requests.push(request);return "Answer";});
  const catalog=Promise.withResolvers<typeof model[]>();
  provider.models=()=>catalog.promise;
  service.recovery.start();
  const target={...personal,thread};
  const runId=service.conversation(target).runId!;
  expect(runId).toBeTruthy();
  await api.interrupt({...target,runId});
  await Bun.sleep(0);
  expect(service.busy).toBe(false);
  expect(service.conversation(target).failure?.status).toBe("cancelled");
  catalog.resolve([model]);
  await api.sendChat({...personal,prompt:"Manual question",choice:model});
  await Bun.sleep(0);
  expect(requests.map(request=>JSON.parse(request.prompt).request)).toEqual(["Manual question"]);
  expect((await restart(fixture)).requests).toBeEmpty();
});

test("a tool awaiting confirmation cannot be replayed after a crash",async()=>{
  using fixture=new LibraryFixture();
  const available=Promise.withResolvers<ToolAccess>();
  const {api,service}=client(fixture,async request=>{available.resolve(request.tools!);return stall();});
  const thread=await api.sendChat({...personal,prompt:"find chats"});
  const tools=await available.promise;
  void tools.execute("thread_list",{});
  await Bun.sleep(0);
  expect(service.conversation({...personal,thread}).review).toBeTruthy();
  expect((await restart(fixture)).requests).toBeEmpty();
});

test("a crash loop stops after three continuations in the same thread including across new attempt ids",async()=>{
  using fixture=new LibraryFixture();
  const thread=await client(fixture).api.sendChat({...personal,prompt:"Keep my question"});
  const attempts=new Set<string>();
  for (let index=0;index<3;index++) {
    fixture.reopen(connection);
    const {service}=client(fixture);
    service.recovery.start();
    await Bun.sleep(0);
    const page=service.conversation({...personal,thread});
    expect(page.running).toBe(true);
    expect(page.messages).toHaveLength(1);
    attempts.add(page.runId!);
  }
  expect(attempts.size).toBe(3);
  const {requests,service}=await restart(fixture);
  expect(requests).toBeEmpty();
  expect(service.conversation({...personal,thread}).failure?.status).toBe("interrupted");
});

test("a started request resumes before untouched work, keeping the receipt, accepted steering and one result",async()=>{
  using fixture=new LibraryFixture();
  const {assistant,threadRuns}=fixture.store;
  const parent=assistant.acceptQuestion({...personal,prompt:"Private parent"},{manual:true});
  const destination=assistant.append(personal,undefined,"assistant","Shared history");
  const route={destination,mode:"queue" as const,through:assistant.chatPosition(personal,destination)!};
  const submit=(prompt:string)=>threadRuns.reserve({parent:parent.thread,attempt:parent.attempt,model,recipient:model,connection,request:prompt,prompt,route});
  const first=submit("First");
  const question=threadRuns.start(threadRuns.next([],false)!,personal);
  assistant.restarts.steering(question);
  const instruction={parent:parent.thread,attempt:parent.attempt,model,recipient:model,connection,request:"more",prompt:"Include this",route:{...route,mode:"steer" as const}};
  threadRuns.reserve(instruction,first.run!);
  threadRuns.steer(first.run!,personal,question,instruction.prompt,instruction);
  const second=submit("Second");
  assistant.finishQuestion(personal,parent,"Parent done");
  const {requests,service}=await restart(fixture);
  const children=requests.filter(item=>JSON.parse(item.prompt).origin==="thread");
  expect(children.map(item=>JSON.parse(item.prompt).message)).toEqual(["First","Second"]);
  expect(JSON.parse(children[0]!.prompt).followUps).toEqual(["Include this"]);
  expect(children[0]!.system).toContain("Dahlia restarted");
  expect(children[1]!.system).not.toContain("Dahlia restarted");
  expect(children.every(item=>!item.prompt.includes("Private parent"))).toBe(true);
  for (const receipt of [first,second]) {
    expect(fixture.store.threadRuns.read(parent.thread,destination,receipt.run)).toMatchObject({status:"completed",delivery:"notified"});
  }
  expect(service.conversation({...personal,thread:destination}).messages.filter(item=>item.body==="First")).toHaveLength(1);
  expect(service.conversation({...personal,thread:parent.thread}).messages.filter(item=>item.threadOrigin==="notice")).toHaveLength(2);
  expect((await restart(fixture)).requests).toBeEmpty();
});
