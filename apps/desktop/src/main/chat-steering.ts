import type { ChatDestination, ChatInstruction } from "../contract/assistant";
import type { ProviderRuntime, RegisterSteering, Steer } from "../contract/provider";
import type { ChatAttempt } from "../storage/chat-attempts";
import type { Store } from "../storage/store";
import { chatImageBytes } from "./chat-images";
import { chatModel } from "./chat-model";
import { pinChatDestination, type ChatConnection } from "./chat-destination";
import { resolveReferences } from "./references";

export function chatSteering(store: Pick<Store,"assistant"|"preferences"|"library"|"details"|"documents">, runtime:Pick<ProviderRuntime,"models"> & ChatConnection, question:ChatAttempt,
  destination:ChatDestination, signal:AbortSignal, notify:()=>void) {
  let deliver:Steer|undefined;
  let busy=false;
  const register:RegisterSteering=send=>{
    if (signal.aborted) return;
    deliver=send;
    notify();
  };
  return {
    register,
    get attempt() { return deliver && !busy && !signal.aborted ? question.attempt : undefined; },
    async submit(input:ChatInstruction) {
      if (!deliver || busy || signal.aborted || input.thread!==question.thread || input.attempt!==question.attempt) return false;
      if (!input.prompt.trim() || input.prompt.trimStart().startsWith("/") || input.freshSession || input.external || input.searchMeetings || input.followTranscript) return false;
      if (input.expected.agentRevision!==destination.agentRevision || input.expected.accountRevision!==destination.accountRevision ||
          input.expected.memoryRevision!==destination.memoryRevision) return false;
      busy=true;
      notify();
      try {
        const beforeSend=pinChatDestination(store,runtime,input,destination,input.expected);
        const images=input.images && chatImageBytes(input.images,destination);
        if (images) await chatModel(runtime,destination,true);
        if (signal.aborted) return false;
        beforeSend();
        if (input.references && !input.scope && input.references.some(item=>item.kind!=="thread")) throw new Error("個人または Agent のチャットで参照してください。");
        const references=input.references && resolveReferences(store,input.references,input.thread);
        const prompt=JSON.stringify({request:input.prompt,context:{references}});
        store.assistant.restarts.steering(question);
        return await deliver({prompt,images:input.images?.jpegs},()=>{
          store.assistant.acceptInstruction(input,question,images);
          notify();
        });
      } finally {
        busy=false;
        if (!signal.aborted) notify();
      }
    },
  };
}
