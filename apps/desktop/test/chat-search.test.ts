import { expect, test } from "bun:test";
import { initial } from "./fixtures/agent-conversation";
import { assistantRequests } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";
import { earlierPage, laterPage, matchedPage } from "../src/ui/chat/history";

const personal={id:"",scope:"personal"} as const;

test("a message match opens on the right page without pulling intervening turns or changing the latest session",async()=>{
  using fixture=new LibraryFixture();
  const {assistant}=fixture.store;
  const thread=assistant.append(personal,undefined,"user","開始");
  for (let index=1;index<=98;index++) {
    if (index===41) assistant.append(personal,undefined,"user","別の会話");
    assistant.append(personal,thread,"assistant",`報告 #${index}。`);
  }
  const [hit]=(await assistant.searchChats({query:"開始 #17。"})).items;
  const match=matchedPage(hit.position);
  const read=(page:typeof match)=>assistant.conversations(personal,thread,page.before);
  expect(read(match).messages.at(-1)?.body).toBe("報告 #17。");
  const next=laterPage(match,read(match).nextBefore)!;
  expect(read(next).messages.at(0)?.body).toBe("報告 #18。");
  expect(read(next).messages.at(-1)?.body).toBe("報告 #57。");
  expect(read(earlierPage(next,read(next))!).messages).toEqual(read(match).messages);
  expect(assistant.modelHistory(personal,thread).at(-1)?.body).toBe("報告 #98。");
});

test("thread search combines literal normalized terms across titles and visible messages, not across threads",async()=>{
  using fixture=new LibraryFixture();
  const {assistant,library}=fixture.store;
  const meetingResults=library.search({query:"予算"});
  const thread=assistant.append(personal,undefined,"user","説明を依頼");
  assistant.update({...personal,thread,title:"Ｄａｈｌｉａ 経営"});
  assistant.append(personal,thread,"assistant","来期の見通しを報告します");
  assistant.append(personal,thread,"user",'資料は "A" AND (B)*');
  assistant.append(personal,undefined,"user","来期の見通し");
  const result=await assistant.searchChats({query:'"A" DAHLIA 見通し'});
  expect(result.items).toHaveLength(1);
  expect(result.items[0]).toMatchObject({thread,target:personal,excerpt:'資料は "A" AND (B)*',matchText:'"A"'});
  expect(result.items[0].position).toBe(assistant.conversations(personal,thread).last!);
  expect((await assistant.searchChats({query:"dahlia"})).items[0]).toMatchObject({matchText:"Ｄａｈｌｉａ",position:undefined});
  expect((await assistant.searchChats({query:"経営 報告 (B)*"})).items.map(item=>item.thread)).toEqual([thread]);
  expect((await assistant.searchChats({query:"予算"})).items).toEqual([]);
  expect(library.search({query:"予算"})).toEqual(meetingResults);
});

test("the chat index updates titles, turns and placement and respects owner, trash, project and updated bounds",async()=>{
  using fixture=new LibraryFixture();
  const {assistant,library}=fixture.store;
  const meeting={id:fixture.id};
  const agent={id:assistant.saveAgent(initial),scope:"agent"} as const;
  const thread=assistant.append(meeting,undefined,"user","今期の計画");
  const project=library.project({name:"開発",instructions:""});
  library.organize({...meeting,projectId: project});
  const search=(query:string)=>assistant.searchChats({query});
  expect((await search("四半期")).items).toEqual([]);
  assistant.update({...meeting,thread,title:"四半期の進捗"});
  expect((await search("四半期")).items[0].thread).toBe(thread);
  assistant.update({...meeting,thread,title:"新しい会話名"});
  expect((await search("四半期")).items).toEqual([]);
  assistant.append(meeting,thread,"assistant","次の一手はここから");
  assistant.append(agent,undefined,"user","次の一手も考える");
  const individual=assistant.append(personal,undefined,"user","次の一手の検討");
  assistant.update({...meeting,thread,archived:true});
  const query="次の一手";
  expect((await search(query)).items).toHaveLength(3);
  const [hit]=(await assistant.searchChats({query,project})).items;
  expect(hit).toMatchObject({thread,target:meeting,label:"朝会",archived:true});
  expect((await assistant.searchChats({query,target:agent})).items.map(item=>item.target)).toEqual([agent]);
  expect((await assistant.searchChats({query,target:personal})).items.map(item=>item.thread)).toEqual([individual]);
  expect((await assistant.searchChats({query,project,until:hit.updated})).items).toEqual([]);
  expect((await assistant.searchChats({query,project,from:hit.updated})).items).toHaveLength(1);
  library.organize({...meeting,trashed:true});
  expect((await search(query)).items).toHaveLength(2);
  library.organize({...meeting,trashed:false});
  expect((await fixture.reopen().assistant.searchChats({query})).items).toHaveLength(3);
});

test("indexing is interruptible, continues on the next query and never blocks the next message until completion",async()=>{
  using fixture=new LibraryFixture();
  const {assistant}=fixture.store;
  const api=assistantRequests(fixture.store,async()=>"ok");
  for (let index=0;index<100;index++) assistant.append(personal,undefined,"user",`資料 ${index} ${"long notes".repeat(120)}`);
  const pending=api.searchChats({query:"long",surface:"sidebar"});
  const added=assistant.append(personal,undefined,"user","追加の資料");
  const latest=api.searchChats({query:"追加の資料",surface:"sidebar"});
  await expect(pending).rejects.toThrow();
  expect((await latest).items.map(row=>row.thread)).toEqual([added]);
  const rows=[];
  for (const offset of [0,40,80]) {
    const result=await api.searchChats({query:"資料",offset});
    expect(result.more).toBe(offset!==80);
    rows.push(...result.items.map(item=>item.thread));
  }
  expect(new Set(rows).size).toBe(101);
  const refresh={query:"資料",surface:"sidebar",limit:80} as const;
  const first=await api.searchChats(refresh);
  expect(first.items.map(item=>item.thread)).toEqual(rows.slice(0,80));
  expect(first.more).toBe(true);
  const tail=await api.searchChats({...refresh,offset:80});
  expect(tail.items.map(item=>item.thread)).toEqual(rows.slice(80));
  expect(tail.more).toBe(false);
  for (const limit of [0,1.5,101]) await expect(api.searchChats({...refresh,limit})).rejects.toThrow("検索条件");
  await expect(api.searchChats({...refresh,surface:"references"})).rejects.toThrow("検索条件");
  await expect(api.searchChats({query:"資料",offset:-1})).rejects.toThrow("検索条件");
  await expect(api.searchChats({query:Array.from({length:17},(_,index)=>index).join(" ")})).rejects.toThrow("16");
});
