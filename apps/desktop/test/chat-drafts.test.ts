import { expect,test } from "bun:test";
import { ChatDrafts } from "../src/main/chat-drafts";
import { newDraftAddress, type DraftChange } from "../src/contract/chat-draft";
import { isDraftKey, readDraftText, writeDraftText } from "../src/ui/chat/draft-text";
import { draftDirectory, draftFromKey, draftPreview, readDraftPreviews, retainedDraft } from "../src/ui/chat/draft-directory";

test("a single trip checks markers once per owner and keeps detached or attachment-only drafts",async()=>{
  const attached=newDraftAddress(),temporary=newDraftAddress(),detached=newDraftAddress();
  const requests:string[]=[];
  const keep=retainedDraft({chatDraftMarkers:async ({id})=>{
    requests.push(id);
    return [{thread:attached,attached:true},{thread:temporary,attached:false,temporary:true},{thread:"",attached:false,temporary:false}];
  }},"workspace",chat=>chat.thread===detached);
  expect(await keep({id:"one",thread:detached})).toBe(true);
  expect(requests).toEqual([]);
  expect(await keep({id:"one",thread:attached})).toBe(true);
  expect(await keep({id:"one",thread:temporary})).toBe(true);
  expect(await keep({id:"one",thread:""})).toBe(false);
  expect(await keep({id:"two",thread:""})).toBe(false);
  expect(requests).toEqual(["one","two"]);
});

test("draft previews read only the owner's unsent keys and survive older keys or a damaged sibling",()=>{
  const prefix="chat:personal:workspace";
  const first=newDraftAddress(),second=newDraftAddress(),damaged=newDraftAddress();
  const value=JSON.stringify({prompt:"  Next\n\nstep  ",fresh:false});
  const data=new Map([[`${prefix}:`,"Old"],[`${prefix}:${first}:draft`,value],
    [`${prefix}:${second}:draft`,JSON.stringify({prompt:"",fresh:true})],[`${prefix}:${damaged}:draft`,"{"],
    [`${prefix}:thread:draft`,value],[`${prefix}-other:${first}:draft`,value],[`${prefix}:draft:bogus:draft`,value]]);
  const keys=[...data.keys()];
  const reads:string[]=[];
  const storage={key:(index:number)=>keys[index] ?? null,length:keys.length,getItem:(key:string)=>{reads.push(key);return data.get(key) ?? null;}};
  const all=readDraftPreviews(storage,prefix);
  expect([...all]).toEqual([["","Old"],[first,"Next step"],[second,""],[damaged,""]]);
  expect(reads).not.toContain(`${prefix}:thread:draft`);
  expect(reads).not.toContain(`${prefix}-other:${first}:draft`);
  expect(draftFromKey(prefix,`${prefix}::fresh`)).toBe("");
  expect(draftFromKey(prefix,`${prefix}:${first}:draft`)).toBe(first);
  expect(draftPreview({prompt:"🌼".repeat(81),fresh:false})).toBe("🌼".repeat(80));
  data.delete(`${prefix}:${first}:draft`);
  reads.length=0;
  const updated=readDraftPreviews(storage,prefix,all,first);
  expect(updated.has(first)).toBe(false);
  expect(updated.get(second)).toBe("");
  expect(reads.every(key=>key.startsWith(`${prefix}:${first}`))).toBe(true);
});

test("an empty editor cannot create endless drafts and a recovery marker suppresses stale previews",()=>{
  const first=newDraftAddress(),second=newDraftAddress();
  const previews=new Map([[first,"old"],[second,"stale"]]);
  const markers=[{thread:second,attached:false,temporary:true},{thread:"",attached:true}];
  const empty={empty:true,preview:"",attached:false,temporary:false};
  const list=draftDirectory(previews,markers,first,empty);
  expect(list.canCreate).toBe(false);
  expect(list.items.map(row=>[row.thread,row.preview])).toEqual([[second,""],["",""]]);
  const typing=draftDirectory(previews,markers,first,{...empty,empty:false,preview:"live"});
  expect(typing.canCreate).toBe(true);
  expect(typing.items.find(row=>row.thread===first)?.preview).toBe("live");
  expect(draftDirectory(previews,[{thread:first,attached:false,temporary:false}],"saved").items.map(row=>row.thread)).toEqual([second]);
  expect(draftDirectory(new Map(),[],"saved").canCreate).toBe(true);
  expect(draftDirectory(new Map(),[],undefined).canCreate).toBe(false);
});

test("the draft and /clear move together, including legacy drafts and a failed write",()=>{
  const key="chat:personal:workspace:";
  const old={prompt:'{"prompt":"plain user text","fresh":false}',fresh:true};
  const data=new Map([[key,old.prompt],[`${key}:fresh`,"true"]]);
  let full=true;
  const storage={
    getItem:(name:string)=>data.get(name) ?? null,
    removeItem:(name:string)=>data.delete(name),
    setItem:(name:string,value:string)=>{if (full) throw new Error("quota");data.set(name,value);},
  };
  expect(readDraftText(storage,key)).toEqual(old);
  const next={prompt:"edited",fresh:false};
  expect(()=>writeDraftText(storage,key,next)).toThrow("quota");
  expect(readDraftText(storage,key)).toEqual(old);
  full=false;
  writeDraftText(storage,key,next);
  expect(data.size).toBe(1);
  expect([...data.keys()].every(name=>isDraftKey(key,name))).toBe(true);
  expect(readDraftText(storage,key)).toEqual(next);
  full=true;
  expect(()=>writeDraftText(storage,key,old)).toThrow("quota");
  expect(readDraftText(storage,key)).toEqual(next);
  full=false;
  writeDraftText(storage,key,{prompt:"",fresh:true});
  expect(readDraftText(storage,key)).toEqual({prompt:"",fresh:true});
  writeDraftText(storage,key,{prompt:"",fresh:false});
  expect(data.size).toBe(0);
});

const target={id:"",scope:"personal",thread:"one"} as const;
function setup(prepare=async ({data}:{data:string})=>data) {
  const drafts=new ChatDrafts(prepare,()=>{});
  const read=()=>drafts.requests.chatDraft(target);
  const change=(change:DraftChange)=>drafts.requests.changeChatDraft({...target,change});
  return {drafts,read,change};
}

test("Bot markers identify attachments under the actual Home independently of the blank editor",async()=>{
  const {drafts}=setup();
  const address={scope:"agent",id:"bot",thread:"home"} as const;
  await drafts.requests.changeChatDraft({...address,change:{action:"prepare",batch:"home",count:1}});
  await drafts.requests.changeChatDraft({...address,change:{action:"append",batch:"home",data:"YWJj"}});
  expect(await drafts.requests.chatDraftMarkers(address)).toMatchObject([{thread:"home",attached:true}]);
});

test("an image batch is atomic and follows its chat, not the current window",async ()=>{
  const {drafts,change,read}=setup();
  await change({action:"prepare",batch:"first",count:2});
  await change({action:"append",batch:"first",data:"YWJj"});
  expect((await read()).images).toBeEmpty();
  expect((await read()).preparing).toBe("first");
  expect(drafts.pending).toBe(true);
  await change({action:"references",references:[{source:{kind:"thread",id:"two"},preview:{body:"selected",title:"title",digest:"one",date:"today"}}]});
  await change({action:"model",choice:{provider:"mock",model:"local"}});
  await change({action:"append",batch:"first",data:"ZGVm"});
  expect((await read()).images).toEqual(["YWJj","ZGVm"]);
  expect((await read()).references[0].preview.body).toBe("selected");
  expect((await read()).choice?.model).toBe("local");
  expect(await drafts.requests.chatDraft({...target,thread:"two"})).toEqual({images:[],references:[]});
  await change({action:"remove",index:0});
  expect((await read()).images).toEqual(["ZGVm"]);
  await change({action:"clear"});
  expect(drafts.pending).toBe(false);
  expect(await read()).toEqual({images:[],references:[]});
});

test("cancel or clear suppresses a delayed image without changing the replacement batch",async ()=>{
  const held=Promise.withResolvers<string>();
  const {change,read}=setup(async ({data})=>data==="slow" ? held.promise : data);
  await change({action:"prepare",batch:"old",count:1});
  const first=change({action:"append",batch:"old",data:"slow"});
  await change({action:"cancel",batch:"old"});
  await change({action:"prepare",batch:"next",count:1});
  await change({action:"append",batch:"next",data:"YWJj"});
  held.resolve("ZGVm");
  await first;
  expect((await read()).images).toEqual(["YWJj"]);
  expect(()=>change({action:"prepare",batch:"large",count:10})).toThrow("10");
});

test("unsent badges reveal only in-progress or attached materials for the same owner's new chat",async ()=>{
  const {drafts}=setup();
  const address={...target,thread:""};
  const change=(change:DraftChange)=>drafts.requests.changeChatDraft({...address,change});
  const badge=async()=>(await drafts.requests.chatDraftMarkers(target)).some(row=>row.thread==="");
  await change({action:"model",choice:{provider:"mock",model:"small"}});
  expect(await badge()).toBe(false);
  await change({action:"prepare",batch:"sample",count:1});
  expect(await badge()).toBe(true);
  expect(await drafts.requests.chatDraftMarkers({scope:"agent",id:"other"})).toBeEmpty();
  await change({action:"append",batch:"sample",data:"YWJj"});
  expect(await badge()).toBe(true);
  await change({action:"remove",index:0});
  expect(await badge()).toBe(false);
});

test("temporary text and session boundaries follow the draft during a storage outage, not the attachments",async()=>{
  const {drafts}=setup();
  const address={...target,thread:""};
  const text={prompt:"draft",fresh:true};
  const change=(change:DraftChange)=>drafts.requests.changeChatDraft({...address,change});
  await change({action:"recovery",text});
  expect(await drafts.requests.chatDraftMarkers(target)).toEqual([{thread:"",attached:false,temporary:true}]);
  expect((await drafts.requests.chatDraft(target)).recovery).toBeUndefined();
  expect((await drafts.requests.chatDraft({...address,id:"other",scope:"agent"})).recovery).toBeUndefined();
  await change({action:"clear"});
  expect((await drafts.requests.chatDraft(address)).recovery).toEqual(text);
  expect((await setup().drafts.requests.chatDraft(address)).recovery).toBeUndefined();
  await change({action:"recovery",text:null});
  expect(await drafts.requests.chatDraftMarkers(target)).toBeEmpty();
  expect(drafts.pending).toBe(false);
});

test("the directory exposes only owner-scoped draft markers, not recovered text, attachments or existing chats",async()=>{
  const {drafts}=setup();
  const first=newDraftAddress(),second=newDraftAddress();
  const text={prompt:"private",fresh:false};
  for (const thread of [first,second,"one","draft:wrong"]) {
    await drafts.requests.changeChatDraft({...target,thread,change:{action:"recovery",text}});
  }
  await drafts.requests.changeChatDraft({...target,thread:first,change:{action:"references",references:[{
    source:{kind:"thread",id:"two"},preview:{body:"private",title:"title",digest:"one",date:"today"},
  }]}});
  expect(await drafts.requests.chatDraftMarkers(target)).toEqual([
    {thread:first,attached:true,temporary:true},{thread:second,attached:false,temporary:true},
  ]);
  expect(await drafts.requests.chatDraftMarkers({id:target.id,scope:"agent"})).toBeEmpty();
  await drafts.requests.changeChatDraft({...target,thread:second,change:{action:"recovery",text:null}});
  expect(await drafts.requests.chatDraftMarkers(target)).toEqual([{thread:first,attached:true,temporary:true}]);
  expect((await drafts.requests.chatDraft({...target,thread:first})).references).toHaveLength(1);
});

test("empty protected recovery releases the draft, while a failed local clear only suppresses stale text",async()=>{
  const {drafts}=setup();
  const address={...target,thread:newDraftAddress()};
  for (const text of [{prompt:"temporary",fresh:false,protectOriginal:true},{prompt:"",fresh:false,protectOriginal:true}] as const)
    await drafts.requests.changeChatDraft({...address,change:{action:"recovery",text}});
  expect(drafts.pending).toBe(false);
  expect(await drafts.requests.chatDraftMarkers(target)).toBeEmpty();
  await drafts.requests.changeChatDraft({...address,change:{action:"recovery",text:{prompt:"",fresh:false}}});
  expect(drafts.pending).toBe(false);
  expect(await drafts.requests.chatDraftMarkers(target)).toEqual([{thread:address.thread,attached:false,temporary:false}]);
});
