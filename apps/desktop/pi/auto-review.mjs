import { isGateway, triageAPI, triageModel } from "../src/contract/gateway.ts";
import { ModelRuntime } from "@earendil-works/pi-coding-agent";
import { registerGatewayModels } from "./gateway.mjs";

const unavailable={decision:"ask",cause:"unavailable"};

export function reviewBranch(entries,restored) {
  return entries.flatMap(entry=>{
    if (entry.type!=="message") return [];
    if (entry.message.role!=="user") return [entry];
    const {content}=entry.message;
    const text=typeof content==="string" ? content : content.filter(part=>part.type==="text").map(part=>part.text).join("\n");
    const reference=value=>({type:"message",message:{role:"toolResult",toolName:"dahlia_context",content:[{type:"text",text:value}]}});
    if (restored.has(entry.id)) return [reference(text)];
    try {
      const {request,context}=JSON.parse(text);
      if (typeof request==="string" && context && typeof context==="object") {
        return [reference(JSON.stringify(context)),{type:"message",message:{role:"user",content:request}}];
      }
    } catch { return [reference(text)]; }
    return [reference(text)];
  });
}

export function reviewerEffort({cost}) {
  if (![cost?.input,cost?.output].every(price=>Number.isFinite(price) && price>0)) return "high";
  return cost.input>=2 || cost.output>=10 ? "low" : "high";
}

async function triageSettings({workspaces,modelRuntime},{triageHost:host,tool},triageKey) {
  if (!isGateway(host) || !workspaces.has(host)) return null;
  try {
    const apiKey=workspaces.get(host).managed ? triageKey : (await modelRuntime.getAuth(host))?.auth?.apiKey;
    if (typeof apiKey!=="string" || !apiKey || apiKey.startsWith("!") || /[^\x21-\x7e]/.test(apiKey)) return null;
    return {enabled:true,model:triageModel,endpoint:`https://${host}/ai-gateway/${triageAPI}`,apiKey,tools:[tool]};
  } catch { return null; }
}

async function assess(context,{action,apiKey,unity,triageKey}) {
  const {session,cwd,signal}=context;
  const {review,configured}=await import(process.env.DAHLIA_PI_AUTO_REVIEW);
  if (typeof configured!=="function" || typeof review!=="function") return unavailable;
  let modelRuntime=context.modelRuntime;
  let selected;
  if (unity) {
    if (!isGateway(unity.host) || !unity.apiKey) return unavailable;
    // A review must not replace the conversation's credential for the same host.
    modelRuntime=await ModelRuntime.create({modelsPath:null,allowModelNetwork:false});
    registerGatewayModels(modelRuntime,unity.host,[{name:unity.service}],true);
    selected=modelRuntime.getModels().find(item=>item.provider===unity.host && item.id===unity.service);
    apiKey=unity.apiKey;
  } else {
    selected=action.model && context.catalog.find(item=>item.provider===action.model.provider && item.id===action.model.model);
  }
  if (!selected) return unavailable;
  if (apiKey) await modelRuntime.setRuntimeApiKey(selected.provider,apiKey);
  signal.throwIfAborted();
  const triage=await triageSettings(context,action,triageKey);
  signal.throwIfAborted();
  const sessionManager={getBranch:()=>reviewBranch(session.sessionManager.getBranch(),context.restored)};
  const verdict=await review({model:selected,modelRegistry:modelRuntime,cwd,signal,sessionManager},action.tool,action.input,{
    settings:{model:null,effort:reviewerEffort(selected),triage,log:false},
  });
  if (verdict.tooLarge) return {decision:"ask",cause:"tooLarge"};
  if (verdict.risk==="unknown") return unavailable;
  if (verdict.outcome==="allow" && verdict.risk!=="critical") return {decision:"allow"};
  return {decision:"deny",reason:`AI review declined this action (${verdict.risk} risk): ${verdict.reason} Do not retry or work around it. Tell the user why and how to switch this chat to Always ask and ask again.`};
}

export function enableReviews(context) {
  const controller=new AbortController();
  const {signal}=controller;
  async function receive(message) {
    const reviewResult=message?.reviewRequest;
    if (!Number.isSafeInteger(reviewResult)) return;
    const scope=new AbortController();
    const verdict=await assess({...context,signal:AbortSignal.any([signal,scope.signal])},message)
      .catch(()=>unavailable).finally(()=>scope.abort());
    if (!signal.aborted && process.connected) process.send({reviewResult,verdict});
  }
  process.on("message",receive);
  return ()=>{
    process.off("message",receive);
    controller.abort();
  };
}
