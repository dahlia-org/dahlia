import { expect, test } from "bun:test";
import { Database } from "bun:sqlite";
import { join } from "node:path";
import { databaseName } from "../src/storage/store";
import { matchingCommands } from "../src/ui/chat/QuestionField";
import { assistantRequests } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";

const personal={scope:"personal",id:""} as const;
const prompt="/compact 方針を優先";

test("compaction keeps the original log, rolls the recap forward and resets at /clear even on retry",async()=>{
  using fixture=new LibraryFixture();
  const {assistant}=fixture.store;
  const calls:string[]=[];
  let fail=false;
  const api=assistantRequests(fixture.store,async input=>{
    calls.push(input.prompt);
    if (fail) { fail=false;throw new Error("offline"); }
    return `返答${calls.length}`;
  });
  expect(matchingCommands("/com",[])).toHaveLength(0);
  expect(matchingCommands("/com",[],true)[0]?.name).toBe("/compact");
  const thread=assistant.append(personal,undefined,"user","以前の発言");
  const selected={...personal,thread};
  expect(assistant.conversations(personal,thread).canCompact).toBe(false);
  const question=assistant.acceptQuestion({...selected,prompt:"次の話題",freshSession:true},{images:[new Uint8Array([1])]});
  assistant.finishQuestion(personal,question,"いまの方針");
  expect(assistant.conversations(personal,thread).canCompact).toBe(true);
  expect(await api.compactChat({...selected,prompt})).toBe("compacted");
  expect(await api.compactChat({...selected,prompt})).toBe("unchanged");
  expect(calls).toHaveLength(1);
  const first=JSON.parse(calls[0]);
  expect(first.request).toBe("方針を優先");
  expect(first.context.history.map((message:{body:string})=>message.body)).toEqual(["次の話題","いまの方針"]);
  expect(calls[0]).not.toContain("images");
  const {messages}=assistant.conversations(personal,thread);
  expect(messages.map(message=>message.body)).toEqual(["以前の発言","次の話題","いまの方針"]);
  const marker=messages[2].compaction!;
  expect(marker.summary).toBe("返答1");
  expect(marker.before).toBeGreaterThan(marker.after);
  expect(assistant.threadReference(thread).body).not.toContain("返答1");
  await api.generate({...selected,operation:"chat",prompt:"続き"});
  expect(JSON.parse(calls[1]).context).toEqual({history:[],recap:"返答1"});
  await api.compactChat({...selected,prompt});
  const next=JSON.parse(calls[2]).context;
  expect(next.recap).toBe("返答1");
  expect(next.history).toHaveLength(2);
  expect(calls[2]).not.toContain("いまの方針");
  const restored=fixture.reopen();
  expect(restored.assistant.chatContext(personal,thread)).toEqual({history:[],recap:"返答3"});
  expect(restored.assistant.conversations(personal,thread).messages[2].compaction).toEqual(marker);
  const resumed=assistantRequests(restored,async input=>{
    calls.push(input.prompt);
    if (fail) {fail=false;throw new Error("offline");}
    return "再開";
  });
  fail=true;
  await resumed.sendChat({...selected,prompt:"やり直し",freshSession:true});
  await Bun.sleep(0);
  const current=await resumed.conversations(selected);
  expect(current.canCompact).toBe(false);
  await resumed.retryChat({...selected,...current.failure!.retry!});
  await Bun.sleep(0);
  for (const entry of calls.slice(3)) expect(JSON.parse(entry).context).toEqual({history:[]});
  expect(restored.assistant.chatContext(personal,thread).recap).toBeUndefined();
});

test("only the latest 40 messages are compacted, without implicit meeting data, tools or profile",async()=>{
  using fixture=new LibraryFixture();
  const {store,id,other}=fixture;
  const {assistant}=store;
  const thread=assistant.append({id},undefined,"user","初回");
  for (let index=1;index<=43;index++) assistant.append({id},thread,"assistant",`回答${index}`);
  const selected={id,thread,prompt};
  let count=0;
  const api=assistantRequests(store,async input=>{
    count++;
    const {context}=JSON.parse(input.prompt);
    expect(Object.keys(context)).toEqual(["history"]);
    expect(context.history).toHaveLength(40);
    expect(context.history[0].body).toBe("回答4");
    expect(input.system).not.toContain("私の設定");
    expect(input.tools).toBeUndefined();
    expect(input.cwd).toBeUndefined();
    expect(input.images).toBeUndefined();
    return "要約";
  });
  store.preferences.save({...store.preferences.read(),profile:"私の設定"});
  await expect(api.compactChat({...selected,id:other})).rejects.toThrow("会話");
  await expect(api.compactChat({...selected,expected:{provider:"fixture",model:"old"}})).rejects.toThrow("送信先");
  await expect(api.compactChat({...selected,searchMeetings:true})).rejects.toThrow("外して");
  await expect(api.compactChat({...selected,images:{provider:"fixture",model:"mock",jpegs:["image"]}})).rejects.toThrow("外して");
  await expect(api.compactChat({...selected,references:[{kind:"thread",id:thread,digest:"x"}]})).rejects.toThrow("外して");
  await expect(api.sendChat(selected)).rejects.toThrow("圧縮");
  expect(await api.compactChat(selected)).toBe("compacted");
  expect(count).toBe(1);
  store.library.organize({id,trashed:true});
  await expect(api.compactChat(selected)).rejects.toThrow("復元");
});

test("cancelled, stale and expanded recaps never replace the context",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const thread=store.assistant.append(personal,undefined,"assistant","元の方針");
  const selected={...personal,thread,prompt};
  for (const reason of ["cancel","stale","long"]) {
    const started=Promise.withResolvers<void>();
    const deferred=Promise.withResolvers<string>();
    const api=assistantRequests(store,async()=>{started.resolve();return deferred.promise;});
    const result=api.compactChat(selected);
    await started.promise;
    expect(await api.conversations(selected)).toMatchObject({running:true,compacting:true,activeThread:thread});
    await expect(api.sendChat({...selected,prompt:"追記"})).rejects.toThrow("進行中");
    if (reason==="cancel") await api.interrupt({...selected,runId:(await api.conversations(selected)).runId!});
    if (reason==="stale") store.assistant.append(personal,thread,"assistant","変更");
    deferred.resolve(reason==="long" ? "長文".repeat(500) : "短文");
    await expect(result).rejects.toThrow();
    expect((await api.conversations(selected)).running).toBe(false);
    expect(store.assistant.chatContext(personal,thread).recap).toBeUndefined();
  }
});

test("upgrading v40 preserves existing messages without inserting a recap",()=>{
  using fixture=new LibraryFixture();
  const thread=fixture.store.assistant.append(personal,undefined,"assistant","履歴");
  fixture.store.close();
  const old=new Database(join(fixture.root,databaseName));
  old.exec("DROP INDEX session_boundaries; ALTER TABLE messages DROP COLUMN compaction; PRAGMA user_version=40");
  old.close();
  const restored=fixture.reopen();
  expect(restored.assistant.chatContext(personal,thread).history.map(message=>message.body)).toEqual(["履歴"]);
  expect(restored.assistant.conversations(personal,thread).messages[0].compaction).toBeUndefined();
});
