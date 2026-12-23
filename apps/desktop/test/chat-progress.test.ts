import { expect, test } from "bun:test";
import { progressPage, type ChatCursor } from "../src/contract/chat-progress";
import type { Delta } from "../src/contract/provider";
import { assistantRequests } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";

test("preview pages reassemble long replies without splitting emoji or trusting an invalid offset",()=>{
  const text="文".repeat(16_383)+"🌸"+"続き".repeat(20_000);
  let result="";
  for (;;) {
    const page=progressPage("first",text,{attempt:"first",offset:result.length});
    expect(page.text.length).toBeLessThanOrEqual(16_384);
    expect(page.text).toBe(new TextDecoder().decode(new TextEncoder().encode(page.text)));
    result+=page.text;
    if (!page.more) break;
  }
  expect(result).toBe(text);
  for (const offset of [-1,1.5,16_384,Number.MAX_SAFE_INTEGER]) {
    expect(progressPage("first",text,{attempt:"first",offset}).offset).toBe(0);
  }
  expect(progressPage("first","文\ud83c").text).toBe("文");
  expect(progressPage("first","文🌸",{attempt:"first",offset:1}).text).toBe("🌸");
});

test("polling transfers only new text, while revisiting or starting the next turn resets the cursor",async()=>{
  using fixture=new LibraryFixture();
  const {id,store}=fixture;
  let reply=Promise.withResolvers<string>();
  let add:Delta|undefined;
  const api=assistantRequests(store,async(_input,_signal,delta)=>{add=delta;return reply.promise;});
  const thread=await api.sendChat({id,prompt:"最初"});
  const block="議事録の確認です".repeat(32);
  let cursor:ChatCursor|undefined;
  let bytes=0;
  for (let index=0;index<400;index++) {
    add!(block);
    const page=await api.chatProgress({id,thread,cursor});
    expect(page?.text).toBe(block);
    bytes+=Buffer.byteLength(JSON.stringify(page));
    cursor={attempt:page!.attempt,offset:page!.offset+page!.text.length};
  }
  expect(bytes).toBeLessThan(400_000);
  expect(await api.chatProgress({id,thread})).toMatchObject({offset:0,more:true});
  reply.resolve("完了");
  await Bun.sleep(0);
  expect(await api.chatProgress({id,thread,cursor})).toBeNull();
  reply=Promise.withResolvers<string>();
  await api.sendChat({id,thread,prompt:"次"});
  add!("続き");
  const next=await api.chatProgress({id,thread,cursor});
  expect(next).toMatchObject({offset:0,text:"続き",more:false});
  expect(next?.attempt).not.toBe(cursor?.attempt);
  reply.resolve("続きです");
  await Bun.sleep(0);
});
