import type { ChatTarget } from "../../src/contract/assistant";
import type { CalendarEntry, CalendarRange } from "../../src/contract/calendar";
import type { Completion } from "../../src/contract/provider";
import { Calendar } from "../../src/main/calendar";
import type { AppleCalendarWriter } from "../../src/platform/calendar-writer";
import { assistantService } from "./assistant";
import type { LibraryFixture } from "./library";

export const personal={scope:"personal",id:""} as const;
const start=Date.now()+60_000;
export const entry:CalendarEntry={event:"PrivateID",series:"SeriesID",calendarID:"CalendarID",start,end:start+3600000,title:"Planning",
  description:"<img src='fake'>",location:"Room A",participants:"Alex",url:"https://meet.google.com/test",response:"accepted"};
export const model={provider:"test",model:"special"};

export function calendarChat({store}:LibraryFixture,read=async (_range?:CalendarRange,_signal?:AbortSignal)=>[entry],writer?:AppleCalendarWriter,changed?:()=>void) {
  const calendar=new Calendar(store,async(range,signal)=>({entries:await read(range,signal),missing:[]}),()=>{},()=>false);
  store.preferences.save({...store.preferences.read(),calendar:true});
  const received=Promise.withResolvers<Completion>();
  const reply=Promise.withResolvers<string>();
  const {service,provider}=assistantService(store,async input=>{
    input.beforeSend?.();
    received.resolve(input);
    return reply.promise;
  },undefined,()=>calendar.conversationSource(writer,changed));
  const api=service.requests(key=>store.requireMeeting(key));
  async function begin(target:ChatTarget=personal) {
    const thread=await api.sendChat({...target,prompt:"Check availability",choice:model});
    const input=await received.promise;
    const tools=input.tools!;
    const address={...target,thread};
    const state=()=>api.conversations(address);
    const review=async()=>{
      await Bun.sleep(0);
      const proposal=(await state()).review;
      if (proposal?.kind!=="calendar" && proposal?.kind!=="calendarEdit") throw new Error("Missing calendar review");
      return proposal;
    };
    const decide=(id:string,allow=true)=>api.reviewTool({...address,review:id,allow});
    const interrupt=async()=>api.interrupt({...address,runId:(await state()).runId!});
    const finish=async()=>{reply.resolve("OK");await Bun.sleep(0);};
    return {input,tools,address,state,review,decide,interrupt,finish};
  }
  return {api,calendar,begin,reply,received,provider};
}
