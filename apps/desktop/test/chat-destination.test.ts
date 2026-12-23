import { expect, test } from "bun:test";
import type { AssistantProvider } from "../src/contract/provider";
import { assistantService } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";

const personal={id:"",scope:"personal"} as const;
const expected={provider:"fixture",model:"mock",accountRevision:1};

test("a waiting request cannot silently switch default reasoning effort before dispatch",async()=>{
  using fixture=new LibraryFixture();
  const gate=Promise.withResolvers<void>();
  let sent=false;
  const {api,provider}=connected(fixture,async input=>{
    await gate.promise;
    input.beforeSend?.();
    sent=true;
    return "wrong effort";
  });
  provider.models=async()=>[{...expected,levels:["high","low"]}];
  const {preferences}=fixture.store;
  preferences.save({...preferences.read(),chatThinking:"high"});
  const thread=await api.sendChat({...personal,prompt:"question",expected:{...expected,thinking:"high"}});
  preferences.save({...preferences.read(),chatThinking:"low"});
  gate.resolve();
  await Bun.sleep(0);
  expect(sent).toBe(false);
  expect((await api.conversations({...personal,thread})).failure?.detail).toContain("送信先");
});

function connected(fixture:LibraryFixture,complete:AssistantProvider["complete"]) {
  const {service,provider}=assistantService(fixture.store,complete);
  let revision=1;
  Object.defineProperty(provider,"accountRevision",{get:()=>revision});
  const api=service.requests(()=>{});
  return {api,provider,switchAccount:()=>revision++};
}

for (const action of ["cancel","switch","send"] as const) {
  test(`waiting chat reports its state and handles ${action} before model dispatch`,async()=>{
    using fixture=new LibraryFixture();
    const gate=Promise.withResolvers<void>();
    let sent=false;
    const {api,switchAccount}=connected(fixture,async(input,signal)=>{
      input.onWaiting?.(true);
      await gate.promise;
      input.onWaiting?.(false);
      signal.throwIfAborted();
      input.beforeSend?.();
      sent=true;
      return "回答";
    });
    const thread=await api.sendChat({...personal,prompt:"質問",expected});
    const target={...personal,thread};
    const pending=await api.conversations(target);
    expect(pending.waitingForModel).toBe(true);
    if (action==="cancel") await api.interrupt({...target,runId:pending.runId!});
    if (action==="switch") switchAccount();
    gate.resolve();
    await Bun.sleep(0);
    const page=await api.conversations(target);
    expect(page.running).toBe(false);
    expect(page.waitingForModel).toBeFalsy();
    expect(sent).toBe(action==="send");
    if (action==="cancel") expect(page.failure?.status).toBe("cancelled");
    if (action==="switch") expect(page.failure?.detail).toContain("接続");
  });
}

for (const changed of ["summary","transcript"] as const) {
  test(`Docs export refuses a ${changed} change while waiting`,async()=>{
    using fixture=new LibraryFixture();
    const {store,id}=fixture;
    const gate=Promise.withResolvers<void>();
    let sent=false;
    const {api}=connected(fixture,async input=>{
      await gate.promise;
      input.beforeSend?.();
      sent=true;
      return "unexpected";
    });
    const key={id,kind:"summary" as const};
    const summary=store.documents.save({...key,base:null,body:"報告"}).current!;
    const {recording}=store.beginRecording(id);
    const line={source:"mic" as const,startMs:0,endMs:10,text:"発話"};
    store.recordings.saveTranscript(recording,[line]);
    store.recordings.finish(recording,"finished");
    const transcript=(await api.previewReference({id,kind:"transcript"})).digest;
    const external={host:"fixture.cloud.databricks.com",service:"system.ai.google_drive"};
    const thread=await api.shareSummary({id,summary,transcript,external});
    if (changed==="summary") store.documents.save({...key,base:summary,body:"再編集"});
    else store.recordings.saveTranscript(recording,[{...line,text:"訂正"}]);
    gate.resolve();
    await Bun.sleep(0);
    expect((await api.conversations({id,thread})).failure?.detail).toContain("変わりました");
    expect(sent).toBe(false);
  });
}

test("a switch during the model lookup blocks acceptance even when provider and model match",async()=>{
  using fixture=new LibraryFixture();
  const {api,provider,switchAccount}=connected(fixture,async()=>{throw new Error("unexpected");});
  expect((await api.conversations(personal)).accountRevision).toBe(1);
  provider.models=async()=>{switchAccount();return [expected];};
  await expect(api.sendChat({...personal,prompt:"質問",expected,choice:expected})).rejects.toThrow("接続");
  expect((await api.conversations(personal)).threads).toHaveLength(0);
  await expect(api.learn({...personal,prompt:"/learn 手順",expected})).rejects.toThrow("接続");
});

test("chat, compaction and learning recheck the account after async credential resolution",async()=>{
  using fixture=new LibraryFixture();
  const sent:string[]=[];
  const {api,switchAccount}=connected(fixture,async input=>{
    await Bun.sleep(0);
    switchAccount();
    input.beforeSend?.();
    sent.push(input.prompt);
    return "unexpected";
  });
  const {assistant}=fixture.store;
  const question=assistant.acceptQuestion({...personal,prompt:"最初の質問"},{manual:true});
  assistant.finishQuestion(personal,question,"最初の回答");
  const target={...personal,thread:question.thread};
  await expect(api.compactChat({...target,prompt:"/compact",expected})).rejects.toThrow("接続");
  expect(assistant.chatContext(target,target.thread).recap).toBeUndefined();
  await expect(api.learn({...target,prompt:"/learn 手順"})).rejects.toThrow("接続");
  await api.sendChat({...target,prompt:"次の質問"});
  await Bun.sleep(10);
  expect((await api.conversations(target)).failure?.detail).toContain("接続");
  expect(sent).toEqual([]);
});

test("a turn cannot accept steering under a new connection or switch accounts while checking an image",async()=>{
  using fixture=new LibraryFixture();
  const finish=Promise.withResolvers<string>();
  let delivered=false;
  const {api,provider,switchAccount}=connected(fixture,async(_input,_signal,_delta,register)=>{
    register?.(async()=>{delivered=true;return true;});
    return finish.promise;
  });
  const thread=await api.sendChat({...personal,prompt:"質問",expected});
  const attempt=(await api.conversations({...personal,thread})).steerAttempt!;
  provider.models=async()=>{switchAccount();return [{...expected,vision:true}];};
  const input={...personal,thread,attempt,expected,prompt:"追加"};
  const images={...expected,jpegs:[Buffer.from([255,216,255,224,255,217]).toString("base64")]};
  await expect(api.steerChat({...input,images})).rejects.toThrow("接続");
  expect(await api.steerChat({...input,expected:{...expected,accountRevision:2}})).toBe(false);
  expect(delivered).toBe(false);
  finish.resolve("回答");
  await Bun.sleep(0);
});
