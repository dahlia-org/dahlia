import { expect } from "bun:test";
import type { AssistantProvider, Completion, ToolAccess } from "../../src/contract/provider";
import { assistantService } from "./assistant";
import type { LibraryFixture } from "./library";

export const personal={id:"",scope:"personal"} as const;

export async function until(check:()=>boolean) {
  for (let index=0;index<100 && !check();index++) await Bun.sleep(2);
  expect(check()).toBe(true);
}

export async function begin(fixture:LibraryFixture,respond:AssistantProvider["complete"]=async()=>"Done") {
  const parent=Promise.withResolvers<string>();
  const granted=Promise.withResolvers<ToolAccess>();
  const requests:Completion[]=[];
  const {store}=fixture;
  const {service,provider}=assistantService(store,async(input,signal,delta,register)=>{
    if (!input.background) {
      granted.resolve(input.tools!);
      return parent.promise;
    }
    requests.push(input);
    input.beforeSend?.();
    return respond(input,signal,delta,register);
  });
  const api=service.requests(()=>{});
  const thread=await api.sendChat({...personal,prompt:"Private parent message"});
  const address={...personal,thread};
  const tools=await granted.promise;
  const state=()=>service.conversation(address);
  async function decide(allow=true) {
    await until(()=>!!state().review);
    const review=state().review!;
    await api.reviewTool({...address,review:review.id,allow});
    return review;
  }
  async function approve(name:string,args:object) {
    const pending=tools.execute(name,args);
    await decide();
    return JSON.parse(await pending);
  }
  async function finish() {
    parent.resolve("Parent finished");
    await until(()=>!service.busy);
    await Bun.sleep(0);
  }
  return {store,api,service,provider,thread,address,state,requests,tools,decide,approve,finish};
}
