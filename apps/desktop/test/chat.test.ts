import { expect, test } from "bun:test";
import { exportText } from "../src/main/library";
import { browserLogin } from "../src/platform/pi";
import type { AssistantProvider } from "../src/contract/provider";
import { LibraryFixture } from "./fixtures/library";
import { assistantRequests } from "./fixtures/assistant";
import { earlierPage, laterPage, latest } from "../src/ui/chat/history";
import { isOwnMessage } from "../src/ui/chat/thread-origin";
import { matchingThreads } from "../src/ui/chat/thread-selection";

test("only personal messages omit the visible speaker, not requests relayed as user turns",()=>{
  expect(isOwnMessage({role:"user"})).toBe(true);
  expect(isOwnMessage({role:"assistant"})).toBe(false);
  expect(isOwnMessage({role:"user",threadOrigin:"request"})).toBe(false);
  expect(isOwnMessage({role:"assistant",threadOrigin:"answer"})).toBe(false);
  expect(isOwnMessage({role:"assistant",threadOrigin:"notice"})).toBe(false);
  expect(isOwnMessage({role:"assistant",agentTurn:"greeting"})).toBe(false);
  expect(isOwnMessage({role:"assistant",agentTurn:"notice"})).toBe(false);
});

test("chat history title search respects width, case, word order and archive placement",()=>{
  const first = {id:"first",title:"Ｄａｈｌｉａ 議事録",archived:false};
  const archived = {...first,id:"archived",archived:true};
  const other = {...first,id:"other",title:"Dahlia"};
  expect(matchingThreads([archived,other,first],"議事録  DAHLIA")).toEqual({chat:[first],settled:[],archived:[archived]});
  expect(matchingThreads([other,first]," ").chat).toEqual([other,first]);
});

test("fixed history returns to the exact adjacent page until latest is requested",()=>{
  using fixture = new LibraryFixture();
  const {store,id,other} = fixture;
  const chat = store.assistant;
  const thread = chat.append({id},undefined,"user","0");
  for (let index=1;index<83;index++) {
    if (index===45) chat.append({id:other},undefined,"user","unrelated");
    chat.append({id},thread,"assistant",String(index));
  }
  const read = (page:typeof latest)=>chat.conversations({id},thread,page.before);
  const end = read(latest);
  chat.append({id},thread,"user","new");
  const middle = earlierPage(latest,end)!;
  const first = earlierPage(middle,read(middle))!;
  expect(read(first).messages).toHaveLength(3);
  expect(earlierPage(first,read(first))).toBeUndefined();
  const back = laterPage(first)!;
  expect(read(back)).toEqual(read(middle));
  const frozen = laterPage(back)!;
  expect(read(frozen).messages).toEqual(end.messages);
  expect(laterPage(frozen)).toBeUndefined();
  expect([first,back,frozen].flatMap(page=>read(page).messages.map(item=>item.body))).toEqual(Array.from({length:83},(_,index)=>String(index)));
  expect(read(latest).messages.at(-1)?.body).toBe("new");
});

test("retry runs the last failed question once without duplicating the prompt or consuming another thread", async()=>{
  using fixture = new LibraryFixture();
  const {store,id,other} = fixture;
  const requests:string[] = [];
  const api = assistantRequests(store,async input=>{
    requests.push(input.prompt);
    if (requests.length===1) throw new Error("offline");
    return "成功";
  });
  const thread = store.assistant.append({id},undefined,"user","前の質問");
  store.assistant.append({id},thread,"assistant","前の回答");
  await api.sendChat({id,thread,prompt:"確認"});
  await Bun.sleep(0);
  const page = await api.conversations({id,thread});
  const retry = page.failure!.retry!;
  expect(retry.position).toBeGreaterThan(0);
  await expect(api.retryChat({id:other,thread,...retry})).rejects.toThrow();
  await expect(api.retryChat({id,thread,...retry,position:retry.position-1})).rejects.toThrow();
  expect(await api.retryChat({id,thread,...retry})).toBe(thread);
  await expect(api.retryChat({id,thread,...retry})).rejects.toThrow();
  await Bun.sleep(0);
  expect(requests).toHaveLength(2);
  expect(requests[1]).toBe(requests[0]);
  const completed = await api.conversations({id,thread});
  expect(completed.messages.map(item=>item.body)).toEqual(["前の質問","前の回答","確認","成功"]);
  expect(completed.failure).toBeUndefined();
});

test("a grant, new question, or archive prevents replay of the previous model request",async()=>{
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const target = {id:"",scope:"personal"} as const;
  const api = assistantRequests(store,async()=>{throw new Error("offline");});
  const thread = await api.sendChat({...target,prompt:"検索",searchMeetings:true});
  await Bun.sleep(0);
  const input = {...target,thread};
  const granted = await api.conversations(input);
  expect(granted.failure?.retry).toBeUndefined();
  await expect(api.retryChat({...input,position:granted.last!,attempt:"unused"})).rejects.toThrow();
  await api.sendChat({...input,prompt:"質問"});
  await Bun.sleep(0);
  const retry = (await api.conversations(input)).failure!.retry!;
  expect(retry.position).toBeGreaterThan(0);
  await api.updateThread({...input,archived:true});
  await expect(api.retryChat({...input,...retry})).rejects.toThrow();
  await api.updateThread({...input,archived:false});
  store.assistant.append(target,thread,"user","別の質問");
  expect((await api.conversations(input)).failure).toBeUndefined();
  await expect(api.retryChat({...input,...retry})).rejects.toThrow();
});

test("conversation pages are stable across appends and isolated by target",()=>{
  using fixture = new LibraryFixture();
  const {store, id, other} = fixture;
  const chat = store.assistant;
  const thread = chat.append({id},undefined,"user","0");
  for (let index=1;index<=40;index++) chat.append({id},thread,"assistant",String(index));
  const page = chat.conversations({id},thread);
  expect(page.messages).toHaveLength(40);
  expect(page.messages[0].body).toBe("1");
  expect(page.messages.at(-1)?.body).toBe("40");
  chat.append({id},thread,"user","41");
  const older = chat.conversations({id},thread,page.before);
  expect(older.messages.map(item=>item.body)).toEqual(["0"]);
  expect(older.before).toBeUndefined();
  expect(()=>chat.conversations({id:other},thread,page.before)).toThrow("会話");
  expect(()=>chat.conversations({id},thread,1.5)).toThrow("位置");
});

test("meeting tools are read-only, scoped to one request and recheck trash on each call",async()=>{
  using fixture = new LibraryFixture();
  const {store, id} = fixture;
  const grants:Parameters<AssistantProvider["complete"]>[0]["tools"][]=[];
  const api=assistantRequests(store, async ({tools})=>{
    grants.push(tools);
    if (tools) {
      expect(await tools.execute("query_meetings",{})).toContain("朝会");
      expect(tools.execute("get_meetings",{meeting_ids:[id]})).not.toContain("予算");
      expect(()=>tools.execute("get_screenshot",{meeting_id:id})).toThrow();
      expect(()=>tools.execute("update_meeting_summary",{meeting_id:id,base:null,body:"wrong"})).toThrow();
      expect(()=>tools.execute("query_meetings",{trash:true})).toThrow();
      store.library.organize({id,trashed:true});
      expect(()=>tools.execute("get_meetings",{meeting_ids:[id]})).toThrow();
      expect(await tools.execute("query_meetings",{})).not.toContain("朝会");
    }
    return "回答";
  });
  await expect(api.sendChat({id,prompt:"質問",searchMeetings:true})).rejects.toThrow("会議検索");
  const input={id:"",scope:"personal",operation:"chat",prompt:"最近の会議は？"} as const;
  const thread=await api.generate({...input,searchMeetings:true});
  expect(()=>grants[0]!.execute("query_projects",{})).toThrow();
  await api.generate({...input,thread});
  expect(grants).toHaveLength(2);
  expect(grants[1]).toBeUndefined();
});

test("external calls require one decision for the active conversation and stop on interruption",async()=>{
  using fixture = new LibraryFixture();
  const {store, id} = fixture;
  const external={host:"fixture.cloud.databricks.com",service:"system.ai.google_drive"};
  const decisions=Promise.withResolvers<boolean[]>();
  const api=assistantRequests(store, async input=>{
    if (!input.external) return "通常";
    const pending=["read","write","later"].map(name=>input.external!.review(name,{title:"朝会"}));
    decisions.resolve(await Promise.all(pending));
    return "中止後には保存しない";
  });
  const input={id,external,prompt:"送信"};
  await expect(api.generate({...input,operation:"summary",base:null})).rejects.toThrow("手動");
  await expect(api.sendChat({...input,external:{...external,service:"invalid"}})).rejects.toThrow("サービス");
  const thread=await api.sendChat(input);
  const current=async()=>(await api.conversations({id,thread})).review!;
  const first=await current();
  if (first.kind!=="external") throw new Error("Expected external confirmation");
  expect(first).toMatchObject({...external,name:"read",remainingReviews:2});
  expect(JSON.parse(first.arguments)).toEqual({title:"朝会"});
  expect((await api.conversations({id})).review).toBeUndefined();
  const decision={id,thread,review:first.id,allow:true};
  expect(()=>api.reviewTool({...decision,thread:"other"})).toThrow();
  await api.reviewTool(decision);
  expect(()=>api.reviewTool(decision)).toThrow();
  const second=await current();
  expect(second.remainingReviews).toBe(1);
  await api.reviewTool({...decision,review:second.id,allow:false});
  const last=await current();
  expect(last.remainingReviews).toBeUndefined();
  await api.interrupt({id,thread,runId:(await api.conversations({id,thread})).runId!});
  expect(await decisions.promise).toEqual([true,false,false]);
  expect(()=>api.reviewTool({...decision,review:last.id})).toThrow();
  await Bun.sleep(0);
  await api.generate({id,thread,operation:"chat",prompt:"継続"});
  expect((await api.conversations({id,thread})).messages.map(item=>item.body)).toEqual(["送信","継続","通常"]);
});

test("meeting references send only the reviewed content once and reject stale or trashed sources",async()=>{
  using fixture = new LibraryFixture();
  const {store, id} = fixture;
  const prompts:string[]=[];
  const api=assistantRequests(store, async input=>{prompts.push(input.prompt);return "回答";});
  const reference={id,kind:"summary" as const};
  const saved=store.documents.save({...reference,base:null,body:"今回の要約"});
  const {digest}=await api.previewReference(reference);
  const target={id:"",scope:"personal" as const};
  const input={...target,prompt:"質問",references:[{...reference,digest}]};
  const thread=await api.generate({...input,operation:"chat"});
  expect(prompts[0]).toContain("朝会");
  expect(prompts[0]).toContain("今回の要約");
  expect(prompts[0]).not.toContain("予算");
  const previous = (await api.conversations({...target, thread})).messages;
  expect(previous.map(message => message.body)).toEqual(["質問", "回答"]);
  await api.generate({...target,thread,prompt:"続き",operation:"chat"});
  expect(previous[1]?.work?.[0]).toMatchObject({count:0,duration:expect.any(Number)});
  const history=previous.map(({role,body,created})=>({role,body,created}));
  expect(JSON.parse(prompts[1]!)).toEqual({context: {history}, request: "続き"});
  await expect(api.sendChat({...input,references:Array(6).fill(input.references[0])})).rejects.toThrow("5件");
  store.documents.save({...reference,base:saved.current,body:"差し替え"});
  await expect(api.sendChat(input)).rejects.toThrow("選び直し");
  store.library.organize({id,trashed:true});
  await expect(api.sendChat(input)).rejects.toThrow("参照できない");
  expect(prompts).toHaveLength(2);
  expect((await api.conversations(target)).threads).toHaveLength(1);
});

test("Docs export pins the current summary and full reviewed transcript without unrelated context",async()=>{
  using fixture = new LibraryFixture();
  const {store, id} = fixture;
  const prompts:Parameters<AssistantProvider["complete"]>[0][]=[];
  const api=assistantRequests(store, async input=>{prompts.push(input);return "確認済み";});
  store.preferences.save({...store.preferences.read(),profile:"個人情報",instructions:"個別の指示"});
  const key={id,kind:"summary" as const};
  const summary=store.documents.save({...key,base:null,body:"報告"}).current!;
  const {recording} = store.beginRecording(id);
  const lines=Array.from({length:201},(_,index)=>({source:"mic" as const,startMs:index*20,endMs:index*20+10,text:`発話${index}`}));
  store.recordings.saveTranscript(recording,lines);
  store.recordings.finish(recording,"finished");
  const transcript=(await api.previewReference({id,kind:"transcript"})).digest;
  const input={id,summary,transcript,external:{host:"fixture.cloud.databricks.com",service:"system.ai.google_drive"}};
  expect(()=>api.shareSummary({...input,external:{...input.external,service:"system.ai.google_calendar"}})).toThrow("Google Drive");
  const defaults=store.preferences.read();
  for (const provider of ["Codex","Claude"]) {
    store.preferences.save({...defaults,provider});
    await expect(api.sendChat({id,external:input.external,prompt:"送信"})).rejects.toThrow("Pi");
    await expect(api.shareSummary(input)).rejects.toThrow("Pi");
  }
  expect(prompts).toHaveLength(0);
  store.preferences.save(defaults);
  const thread=await api.shareSummary(input);
  expect(thread).toBeTruthy();
  const sent=prompts[0]!;
  expect(sent.external?.service).toBe(input.external.service);
  expect(sent.tools).toBeUndefined();
  const {context}=JSON.parse(sent.prompt);
  expect(context).toEqual({folder:"朝会 - 1970/01/01 09:00 JST",document:"朝会 - 1970/01/01 09:00 JST - Notes by Dahlia",
    summary:"報告",transcript:exportText(store,{id,format:"text"})});
  expect(context.transcript).toContain("発話200");
  expect(sent.system+sent.prompt).not.toMatch(/予算|個人情報|個別の指示/);
  expect(sent.system).toContain("two tabs");
  expect(()=>api.shareSummary({...input,summary:"other"})).toThrow("変わりました");
  store.recordings.saveTranscript(recording,lines.slice(0,2));
  expect(()=>api.shareSummary(input)).toThrow("変わりました");
  store.library.organize({id,trashed:true});
  expect(()=>api.shareSummary(input)).toThrow("参照できない");
  expect(prompts.length).toBe(1);
});

test("browser authentication only opens the expected provider's authorization page",()=>{
  const host="fixture.cloud.databricks.com";
  const login=`https://${host}/oidc/v1/authorize`;
  expect(browserLogin(host,login)).toBe(login);
  expect(()=>browserLogin(host,login.replace("fixture","other"))).toThrow();
  expect(()=>browserLogin(host,login.replace("fixture","foo@fixture"))).toThrow();
  const address="https://claude.ai/oauth/authorize?state=test";
  expect(browserLogin("anthropic",address)).toBe(address);
  expect(()=>browserLogin("openai-codex",address)).toThrow();
  for (const url of ["http://claude.ai/oauth/authorize","https://claude.ai.example.org/oauth/authorize","https://claude.ai/other"]) {
    expect(()=>browserLogin("anthropic",url)).toThrow();
  }
});

test("chat acknowledges persisted input, isolates partial text and never commits an interrupted answer",async()=>{
  using fixture = new LibraryFixture();
  const {store, id, other} = fixture;
  const reply = Promise.withResolvers<string>();
  const api = assistantRequests(store, async (_input,_signal,delta)=>{
    delta?.("前半"); delta?.("後半");
    return reply.promise;
  });
  const thread = await api.sendChat({id,prompt:"質問"});
  const progress=await api.chatProgress({id,thread});
  expect(progress).toMatchObject({text:"前半後半",offset:0,more:false});
  const cursor={attempt:progress!.attempt,offset:4};
  expect(await api.chatProgress({id,thread,cursor})).toMatchObject({text:"",offset:4});
  expect(await api.chatProgress({id:other,thread})).toBeNull();
  expect(await api.chatProgress({id,thread:"other"})).toBeNull();
  expect((await api.conversations({id,thread})).messages).toHaveLength(1);
  api.interrupt({id,thread,runId:(await api.conversations({id,thread})).runId!});
  expect(await api.chatProgress({id,thread,cursor})).toBeNull();
  reply.resolve("遅延応答");
  await Bun.sleep(0);
  expect(await api.conversations({id,thread})).toMatchObject({running:false,failure:{status:"cancelled"},messages:[{body:"質問"}]});
  expect(await api.chatProgress({id,thread})).toBeNull();
});

test("chat context and history are confined to this meeting and thread", async()=>{
  using fixture = new LibraryFixture();
  const {store, id, other} = fixture;
  const project = store.library.project({name:"開発",instructions:"客観的に"});
  store.library.organize({id,projectId: project});
  const api = assistantRequests(store, async input=>{
    expect(input.system).toContain("客観的に");
    expect(input.prompt).toContain("予算");
    expect(input.prompt).not.toContain("夕会");
    return "回答";
  });
  const request = {id,operation:"chat",prompt:"質問"} as const;
  const thread = await api.generate(request);
  expect((await api.conversations({id,thread})).messages.map(item=>item.body)).toEqual(["質問","回答"]);
  await expect(api.generate({...request,id:other,thread})).rejects.toThrow();
  expect((await api.conversations({id:other})).threads).toHaveLength(0);
});
