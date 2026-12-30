import { emptyMemory } from "../../src/contract/assistant";
import type { ModelChoice, ProviderRuntime, ToolAccess } from "../../src/contract/provider";
import type { Store } from "../../src/storage/store";
import type { WorkerChannel } from "../../src/main/worker-steering";
import { assistantService, automaticModel } from "./assistant";

export const initial = {id:"",name:"Tracker",soul:"Track actions",skills:[],memory:emptyMemory,dreaming:true,
  paused:true,revision:0};

type Options = {choice?:ModelChoice; models?:ProviderRuntime["models"];workerChannel?:WorkerChannel};

export async function conversation(store:Store, id = store.assistant.saveAgent(initial), options:Options={}) {
  if (!store.assistant.botModel(id)) store.assistant.saveModels(id,{unattended:{expected:null,choice:options.choice ?? automaticModel.unattended.choice}});
  const grant = Promise.withResolvers<{tools:ToolAccess; system:string}>();
  const reply = Promise.withResolvers<string>();
  const {service,provider} = assistantService(store,async input=>{
    if (!input.tools) throw new Error("Missing tools");
    grant.resolve({tools:input.tools,system:input.system});
    return reply.promise;
  },undefined,undefined,options.workerChannel);
  if (options.models) provider.models = options.models;
  const api = service.requests(()=>{});
  const target = {id,scope:"agent" as const};
  const thread = await api.sendChat({...target,prompt:"Set this up",choice:options.choice});
  const {tools,system} = await grant.promise;
  const review = async () => (await api.conversations({...target,thread})).review;
  const decide = (review:string,allow=true) => api.reviewTool({...target,thread,review,allow});
  const finish = async () => { reply.resolve("Done"); await Bun.sleep(0); };
  const approve = async (name:string,args:object) => {
    const pending = tools.execute(name,args);
    await decide((await review())!.id);
    return JSON.parse(await pending);
  };
  return {id,target,thread,tools,system,review,decide,api,finish,approve,service};
}
