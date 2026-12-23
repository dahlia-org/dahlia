import { expect, test } from "bun:test";
import { chatImageLimits } from "../src/contract/assistant";
import type { Completion } from "../src/contract/provider";
import { assistantService } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";

const personal = {scope:"personal",id:""} as const;
const model = {provider:"fixture",model:"mock"};
const jpeg = (value:number)=>Buffer.from([0xff,0xd8,0xff,0xe0,value,0xff,0xd9]).toString("base64");
const images = {...model,jpegs:[jpeg(1),jpeg(2)]};
const question = {...personal,prompt:"この画像の違いは？",images};

test("chat sends only the selected images once, stores them in order and reads one at a time in the original thread",async()=>{
  using fixture = new LibraryFixture();
  const calls:Completion[] = [];
  const {provider,service} = assistantService(fixture.store,async input=>{calls.push(input);return "回答";});
  provider.models=async()=>[{...model,vision:true}];
  const api=service.requests(()=>{});
  const thread=await api.sendChat(question);
  await Bun.sleep(0);
  await api.sendChat({...personal,thread,prompt:"続き"});
  await Bun.sleep(0);
  expect(calls.map(call=>call.images)).toEqual([images.jpegs,undefined]);
  const {assistant}=fixture.reopen();
  const {messages}=assistant.conversations(personal,thread);
  expect(messages.map(item=>item.images?.count)).toEqual([2,undefined,undefined,undefined]);
  const group=messages[0].images!.group;
  const location={...personal,thread,group,index:0};
  expect(calls[1].prompt).not.toContain(group);
  expect(JSON.stringify(assistant.modelHistory(personal,thread))).not.toContain(group);
  for (const [index,data] of images.jpegs.entries()) {
    expect(Buffer.from(assistant.chatImage({...location,index})).toString("base64")).toBe(data);
    expect(JSON.stringify(messages)).not.toContain(data);
    expect(calls[1].prompt).not.toContain(data);
  }
  const other=assistant.append(personal,undefined,"user","別の会話");
  expect(()=>assistant.chatImage({...location,thread:other})).toThrow();
  expect(()=>assistant.chatImage({id:fixture.id,thread,group,index:0})).toThrow();
  expect(()=>assistant.chatImage({...location,index:2})).toThrow();
});

test("invalid images, commands, destinations and text-only models never accept a question",async()=>{
  using fixture = new LibraryFixture();
  const {provider,service}=assistantService(fixture.store,async()=>{throw new Error("unexpected");});
  const api=service.requests(()=>{});
  provider.models=async()=>[model];
  await expect(api.sendChat(question)).rejects.toThrow("画像に対応");
  provider.models=async()=>[{...model,vision:true}];
  for (const jpegs of [[],Array(chatImageLimits.count+1).fill(jpeg(1)),[""],["aaaa"],[jpeg(1)+"\n"],[jpeg(2),"/9j/AA=="]]) {
    await expect(api.sendChat({...question,images:{...images,jpegs}})).rejects.toThrow();
  }
  await expect(api.sendChat({...question,images:{...images,provider:"other"}})).rejects.toThrow("送信先");
  await expect(api.sendChat({...question,prompt:"/learn memo"})).rejects.toThrow("コマンド");
  await expect(api.prepareChatImage({data:"dGV4dA=="})).rejects.toThrow("PNG");
  await expect(api.prepareChatImage({data:"a".repeat(Math.ceil(chatImageLimits.inputBytes/3)*4+1)})).rejects.toThrow("サイズ");
  expect((await api.conversations(personal)).threads).toHaveLength(0);
});

test("an image failure retains its attachments for viewing but never offers a replay",async()=>{
  using fixture = new LibraryFixture();
  const {provider,service}=assistantService(fixture.store,async()=>{throw new Error("offline");});
  provider.models=async()=>[{...model,vision:true}];
  const api=service.requests(()=>{});
  const thread=await api.sendChat(question);
  await Bun.sleep(0);
  const log=await api.conversations({...personal,thread});
  expect(log.failure?.detail).toContain("offline");
  expect(log.failure?.retry).toBeUndefined();
  expect(log.messages[0].images?.count).toBe(2);
});
