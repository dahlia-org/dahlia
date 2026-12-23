import { expect, test } from "bun:test";
import type { Steer } from "../src/contract/provider";
import { PiSteering } from "../src/platform/pi-steering";
import { assistantService } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";

const personal={id:"",scope:"personal"} as const;
const expected={provider:"fixture",model:"mock"};

test("only a consumed instruction joins the active turn, with its own persisted label and image",async()=>{
  using fixture=new LibraryFixture();
  const reply=Promise.withResolvers<string>();
  const delivered=Promise.withResolvers<()=>void>();
  const acknowledgement=Promise.withResolvers<boolean>();
  const images={...expected,jpegs:[Buffer.from([255,216,255,224,255,217]).toString("base64")]};
  const {service,provider}=assistantService(fixture.store,async(_input,_signal,_delta,register)=>{
    register?.(async(message,consumed)=>{
      expect(JSON.parse(message.prompt).request).toBe("次の一手も");
      expect(message.images).toEqual(images.jpegs);
      delivered.resolve(consumed);
      return acknowledgement.promise;
    });
    return reply.promise;
  });
  provider.models=async()=>[{...expected,vision:true}];
  const api=service.requests(()=>{});
  const thread=await api.sendChat({...personal,prompt:"質問"});
  const target={...personal,thread};
  const page=await api.conversations(target);
  expect(page.followUp).toBe("queue");
  expect(page.steerAttempt).toBeTruthy();
  const request={...target,attempt:page.steerAttempt!,prompt:"次の一手も",expected,images};
  for (const change of [{attempt:"old"},{thread:"other"},{prompt:"/learn"},{freshSession:true as const},{searchMeetings:true}]) {
    expect(await api.steerChat({...request,...change})).toBe(false);
  }
  const result=api.steerChat(request);
  const consume=await delivered.promise;
  expect(await api.steerChat(request)).toBe(false);
  expect((await api.conversations(target)).messages).toHaveLength(1);
  consume();
  acknowledgement.resolve(true);
  expect(await result).toBe(true);
  reply.resolve("回答");
  await Bun.sleep(0);
  expect(await api.steerChat(request)).toBe(false);
  const {assistant}=fixture.reopen();
  const {messages}=assistant.conversations(personal,thread);
  expect(messages.map(item=>[item.body,item.steer])).toEqual([["質問",undefined],["次の一手も",true],["回答",undefined]]);
  expect(messages[1].images?.count).toBe(1);
  expect(assistant.modelHistory(personal,thread).map(item=>item.body)).toEqual(["質問","次の一手も","回答"]);
});

test("steering cannot change destinations, add tool permissions or retry only the last instruction",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const reply=Promise.withResolvers<string>();
  const {service}=assistantService(store,async(_input,_signal,_delta,register)=>{
    register?.(async(_message,consumed)=>{consumed();return true;});
    return reply.promise;
  });
  const api=service.requests(()=>{});
  store.preferences.save({...store.preferences.read(),followUp:"steer"});
  const thread=await api.sendChat({...personal,prompt:"質問"});
  const target={...personal,thread};
  const {followUp,steerAttempt}=await api.conversations(target);
  expect(followUp).toBe("steer");
  const input={...target,prompt:"追加",attempt:steerAttempt!,expected};
  await expect(api.steerChat({...input,expected:{...expected,model:"other"}})).rejects.toThrow("送信先");
  expect(await api.steerChat(input)).toBe(true);
  reply.reject(new Error("offline"));
  await Bun.sleep(0);
  const {failure}=await api.conversations(target);
  expect(failure?.status).toBe("failed");
  expect(failure?.retry).toBeUndefined();
  store.preferences.save({...store.preferences.read(),model:"changed"});
  await expect(api.sendChat({...target,prompt:"保留",expected,choice:null})).rejects.toThrow("送信先");
  await expect(api.learn({...target,prompt:"/learn",expected})).rejects.toThrow("送信先");
  expect((await api.conversations(target)).messages).toHaveLength(2);
});

test("the Pi bridge distinguishes unconsumed, consumed and uncertain deliveries",async()=>{
  let submit:Steer|undefined;
  let saved=0;
  const channel=new PiSteering(send=>{submit=send;},()=>{});
  expect(channel.receive({steering:"ready"})).toBe(true);
  const send=()=>submit!({prompt:"追加"},()=>saved++);
  const first=send();
  expect(channel.receive({steering:"consumed",sequence:2})).toBe(false);
  expect(await send()).toBe(false);
  expect(channel.receive({steering:"declined",sequence:1})).toBe(true);
  expect(await first).toBe(false);
  const second=send();
  expect(channel.receive({steering:"consumed",sequence:2})).toBe(true);
  expect(await second).toBe(true);
  const third=send();
  channel.end(true);
  expect(await third).toBe(false);
  expect(await send()).toBe(false);
  const interrupted=new PiSteering(send=>{submit=send;},()=>{});
  interrupted.receive({steering:"ready"});
  const last=send();
  interrupted.end(false);
  await expect(last).rejects.toThrow("履歴");
  expect(saved).toBe(1);
});
