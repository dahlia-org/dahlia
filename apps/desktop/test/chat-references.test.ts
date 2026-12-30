import { expect, test } from "bun:test";
import { emptyMemory } from "../src/contract/assistant";
import { previewReference } from "../src/main/references";
import { assistantRequests, automaticModel } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";

const personal={scope:"personal",id:""} as const;

test("a meeting chat receives only the reviewed text through the selected hit, once",async()=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  const chat=store.assistant;
  const prompts:string[]=[];
  const api=assistantRequests(store,async input=>{prompts.push(input.prompt);return "回答";});
  const thread=chat.append(personal,undefined,"user","計画");
  chat.append(personal,thread,"assistant","区切りの前");
  const question=chat.acceptQuestion({...personal,thread,prompt:"次回",freshSession:true},{images:[new Uint8Array([1,2])]});
  chat.finishQuestion(personal,question,"次の候補日");
  chat.append(personal,thread,"user","非公開の続き");
  const [hit]=(await api.searchChats({surface:"references",query:"候補日"})).items;
  const source={kind:"thread",id:thread,position:hit.position} as const;
  const preview=await api.previewReference(source);
  expect(preview).toMatchObject({title:"計画",count:2,limited:false,body:"User: 次回\n\nAssistant: 次の候補日"});
  chat.append(personal,thread,"assistant","選択後の返信");
  const destination=await api.generate({id,operation:"chat",prompt:"確認",references:[{...source,digest:preview.digest}]});
  const {context}=JSON.parse(prompts[0]);
  expect(context.references).toEqual([{kind:"thread",title:preview.title,date:preview.date,body:preview.body}]);
  expect(context.meeting).toContain("朝会");
  await api.generate({id,thread:destination,operation:"chat",prompt:"続き"});
  expect(prompts[1]).not.toContain("候補日");
  expect(JSON.parse(prompts[1]).context.references).toBeUndefined();
  expect(fixture.reopen().assistant.conversations({id},destination).messages.map(item=>item.body)).toEqual(["確認","回答","続き","回答"]);
});

test("references reject mismatched positions, self, duplicates, source changes and trash before acceptance",async()=>{
  using fixture=new LibraryFixture();
  const {store,id,other}=fixture;
  const chat=store.assistant;
  const api=assistantRequests(store,async()=>{throw new Error("unexpected send");});
  const thread=chat.append({id},undefined,"user","調査");
  const unrelated=chat.append({id:other},undefined,"user","その他");
  const source={kind:"thread",id:thread} as const;
  const snapshot={...source,digest:previewReference(store,source).digest};
  const input={...personal,prompt:"比較",references:[snapshot]};
  for (const position of [0,-1,1.5,chat.conversations({id:other},unrelated).last!]) {
    expect(()=>previewReference(store,{...source,position})).toThrow("発言");
  }
  await expect(api.sendChat({id,thread,prompt:"比較",references:[snapshot]})).rejects.toThrow("別の会話");
  await expect(api.sendChat({...input,references:[snapshot,snapshot]})).rejects.toThrow("一度だけ");
  chat.append({id},thread,"assistant","更新");
  await expect(api.sendChat(input)).rejects.toThrow("選び直し");
  const latest={...source,digest:previewReference(store,source).digest};
  await api.updateThread({id,thread,title:"変更"});
  await expect(api.sendChat({...input,references:[latest]})).rejects.toThrow("選び直し");
  store.library.organize({id,trashed:true});
  await expect(api.sendChat(input)).rejects.toThrow("参照できない");
  expect((await api.searchChats({surface:"references",query:""})).items.map(hit=>hit.thread)).toEqual([unrelated]);
  expect(chat.conversations(personal).threads).toHaveLength(0);
});

test("long conversations take only whole recent turns or a bounded Unicode excerpt of the last turn",()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const chat=store.assistant;
  const thread=chat.append(personal,undefined,"user","start");
  for (let index=1;index<=40;index++) chat.append(personal,thread,"assistant",`reply ${index}`);
  const source={kind:"thread",id:thread} as const;
  const recent=previewReference(store,source);
  expect(recent.count).toBe(40);
  expect(recent.limited).toBe(true);
  expect(recent.body.startsWith("Assistant: reply 1\n")).toBe(true);
  chat.append(personal,thread,"user","🌱".repeat(50000));
  const long=previewReference(store,source);
  expect(long.body.length).toBeLessThanOrEqual(80000);
  expect(long.body.endsWith("🌱…")).toBe(true);
  expect(long.count).toBe(1);
  expect(long.limited).toBe(true);
  chat.append(personal,thread,"assistant","最新");
  expect(previewReference(store,source)).toMatchObject({body:"Assistant: 最新",count:1,limited:true});
});

test("a referenced dialogue is excluded from memory and a failed send cannot replay it",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const chat=store.assistant;
  const id=chat.saveAgent({...automaticModel,id:"",name:"係",soul:"役割",skills:[],memory:emptyMemory,dreaming:true,paused:false,revision:0});
  const agent={id,scope:"agent"} as const;
  const source={kind:"thread",id:chat.append(personal,undefined,"user","対象")} as const;
  const references=[{...source,digest:previewReference(store,source).digest}];
  const api=assistantRequests(store,async input=>{
    if (JSON.parse(input.prompt).request==="失敗") throw new Error("offline");
    return "完了";
  });
  const thread=await api.generate({...agent,operation:"chat",prompt:"個人情報"});
  await api.generate({...agent,thread,operation:"chat",prompt:"調査",references});
  await api.generate({...agent,thread,operation:"chat",prompt:"続き"});
  expect(chat.memoryReview(Date.now()+1000)).toBeUndefined();
  const failed=await api.sendChat({...personal,prompt:"失敗",references});
  await Bun.sleep(0);
  const {failure}=chat.conversations(personal,failed);
  expect(failure).toBeDefined();
  expect(failure?.retry).toBeUndefined();
});
