import { expect, test } from "bun:test";
import { matchingCommands } from "../src/ui/chat/QuestionField";
import { assistantRequests } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";

const target = {scope:"personal",id:""} as const;

test("a fresh session survives retry and reopen without leaking earlier turns to chat or learning",async()=>{
  using fixture = new LibraryFixture();
  const calls:string[] = [];
  const api = assistantRequests(fixture.store,async({prompt})=>{
    calls.push(prompt);
    if (calls.length===2) throw new Error("offline");
    if (calls.length===5) return JSON.stringify({name:"agenda",description:"議題",instructions:"手順"});
    return `回答${calls.length}`;
  });
  const thread = await api.generate({...target,operation:"chat",prompt:"以前の質問"});
  const selected = {...target,thread};
  await api.sendChat({...selected,prompt:"新しい質問",freshSession:true});
  await Bun.sleep(0);
  const {failure} = await api.conversations(selected);
  await api.retryChat({...selected,...failure!.retry!});
  await Bun.sleep(0);
  await api.generate({...selected,operation:"chat",prompt:"その続き"});
  await api.learn({...selected,prompt:"/learn 議題"});
  for (const call of calls.slice(1)) {
    expect(call).not.toContain("以前の質問");
    expect(call).not.toContain("回答1");
  }
  for (const call of calls.slice(1,3)) expect(JSON.parse(call).context.history).toEqual([]);
  expect(calls[4]).toContain("新しい質問");
  expect(calls[4]).toContain("回答4");
  const {assistant} = fixture.reopen();
  const {messages} = assistant.conversations(target,thread);
  expect(messages.map(item=>item.body)).toEqual(["以前の質問","回答1","新しい質問","回答3","その続き","回答4"]);
  expect(messages.filter(item=>item.freshSession).map(item=>item.body)).toEqual(["新しい質問"]);
  expect(assistant.modelHistory(target,thread).map(item=>item.body)).toEqual(["新しい質問","回答3","その続き","回答4"]);
});

test("only accepted questions advance the session and archived or unrelated threads cannot provide history",async()=>{
  using fixture = new LibraryFixture();
  const {assistant} = fixture.store;
  const api = assistantRequests(fixture.store,async()=>{throw new Error("unexpected call");});
  const thread = assistant.append(target,undefined,"user","original");
  const selected = {...target,thread};
  for (const prompt of ["", " /clear ", "/clear hello"]) {
    await expect(api.sendChat({...selected,prompt,freshSession:true})).rejects.toThrow("質問");
  }
  expect(assistant.modelHistory(target,thread).map(item=>item.body)).toEqual(["original"]);
  expect(()=>assistant.modelHistory({id:fixture.id},thread)).toThrow();
  await api.updateThread({...selected,archived:true});
  expect(()=>assistant.modelHistory(target,thread)).toThrow();
  await expect(api.sendChat({...selected,prompt:"later",freshSession:true})).rejects.toThrow();
  expect(assistant.conversations(target,thread).messages).toHaveLength(1);
});

test("page boundaries and resets in other threads never change the 40-message session window",()=>{
  using fixture = new LibraryFixture();
  const {assistant} = fixture.store;
  const thread = assistant.append(target,undefined,"user","older");
  assistant.acceptQuestion({...target,thread,prompt:"boundary",freshSession:true},{});
  for (let index=1;index<=42;index++) assistant.append(target,thread,"assistant",String(index));
  assistant.acceptQuestion({...target,prompt:"other",freshSession:true},{});
  const latest = assistant.conversations(target,thread);
  const earlier = assistant.conversations(target,thread,latest.before);
  expect(earlier.messages[1]?.freshSession).toBe(true);
  expect(assistant.modelHistory(target,thread)).toEqual(latest.messages);
  assistant.acceptQuestion({...target,thread,prompt:"newer",freshSession:true},{});
  expect(assistant.modelHistory(target,thread).map(item=>item.body)).toEqual(["newer"]);
});

test("slash completions match normalized skill labels and stop once arguments start",()=>{
  const choices = Array.from({length:55},(_,index)=>({name:`agenda-${index}`,label:`議題 ${index}`}));
  expect(matchingCommands("/",choices)).toHaveLength(50);
  expect(matchingCommands("/ＡＧＥＮＤＡ-５４",choices)[0]?.name).toBe("/skill:agenda-54");
  expect(matchingCommands("/議題",choices)[0]?.name).toBe("/skill:agenda-0");
  expect(matchingCommands("/cl",choices)[0]?.name).toBe("/clear");
  for (const input of ["","/learn ","/skill:agenda-1\n質問","質問 /cl"]) expect(matchingCommands(input,choices)).toEqual([]);
});
