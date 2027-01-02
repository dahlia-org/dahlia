import type { ChatClient } from "../../contract/chat-window";
import type { ChatAddress } from "../../contract/chat-queue";
import type { ChatCursor } from "../../contract/chat-progress";
import type { LiveWork } from "../../contract/chat-work";

export type Reply = {text:string;work?:LiveWork;error:string};

export function watchReply(api:Pick<ChatClient,"chatProgress">,{id,scope,thread}:ChatAddress,runId:string,publish:(reply:Reply)=>void) {
  let text="", work:LiveWork|undefined;
  let active = true, timer:ReturnType<typeof setTimeout>, cursor:ChatCursor|undefined;
  async function read() {
    let delay=250;
    try {
      const page=await api.chatProgress({id,scope,thread,cursor});
      if (!active) return;
      if (!page || page.attempt!==runId) {
        cursor=undefined;
        text="";
        work=undefined;
      } else {
        if (work?.revision!==page.work?.revision) work=page.work;
        cursor={attempt:page.attempt,offset:page.offset+page.text.length};
        text=page.offset ? text+page.text : page.text;
        if (page.more) delay=0;
      }
      publish({text,work,error:""});
    } catch (reason) {
      if (!active) return;
      publish({text,work,error:String(reason)});
      delay=1000;
    }
    if (active) timer=setTimeout(()=>void read(),delay);
  }
  void read();
  return ()=>{active=false;clearTimeout(timer);};
}
