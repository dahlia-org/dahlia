import { createAgentSession, DefaultResourceLoader, ModelRuntime, SettingsManager } from "@earendil-works/pi-coding-agent";
import { gatewayModelDefault, gateways, intakeConnections, models as gatewayModels, registerGatewayModels } from "./gateway.mjs";
import { isGateway } from "../src/contract/gateway.ts";
import { getSupportedThinkingLevels } from "@earendil-works/pi-ai";
import { externalTools } from "./external-tools.mjs";
import { enableSteering } from "./steering.mjs";
import { enableReviews } from "./auto-review.mjs";
import { completePrompt, modelFailure } from "./completion.mjs";
import { restoreSession } from "./session.mjs";
import { registerBunOAuthFlows } from "@earendil-works/pi-ai/bun-oauth";
import { registerLazyBedrockProvider } from "@earendil-works/pi-ai/lazy-bedrock-provider";

registerBunOAuthFlows();
registerLazyBedrockProvider();
const request = await Bun.stdin.json();
function writeResult(result) {
  return Bun.write(Bun.stdout,request.stream ? JSON.stringify({result})+"\n" : JSON.stringify(result));
}
const agentDir = process.env.PI_CODING_AGENT_DIR;
const modelRuntime = await ModelRuntime.create({ modelsPath: null, allowModelNetwork: false });
const signedIn = async () => (await modelRuntime.listCredentials()).filter(item=>item.type==="oauth").map(item=>item.providerId);
const interaction = {
  signal: AbortSignal.timeout(request.gateway==="volume" && request.operation?.action!=="change" ? 600_000 : 180_000),
  notify(event) {
    if (event.type === "auth_url") console.log(JSON.stringify({delta:event.url}));
  },
  async prompt(input) {
    if (input.type === "select" && input.options.some(item=>item.id==="browser")) return "browser";
    if (input.type === "manual_code" && input.signal) return new Promise((_,reject)=>{
      input.signal.throwIfAborted();
      input.signal.addEventListener("abort",()=>reject(input.signal.reason),{once:true});
    });
    throw new Error("Browser login unavailable");
  },
};
if (request.account) {
  if (request.account === "list") {
    await Bun.write(Bun.stdout, JSON.stringify(await signedIn()));
  } else {
    if (!["anthropic", "openai-codex"].includes(request.provider)) throw new Error("Invalid account");
    if (request.account === "login") {
      await modelRuntime.login(request.provider, "oauth", interaction);
    } else if (request.account === "logout") await modelRuntime.logout(request.provider);
    else throw new Error("Unknown operation");
    await modelRuntime.settleCredentialWrites();
    console.log(JSON.stringify({result:"ok"}));
  }
  process.exit(0);
}
const workspaces = await gateways(modelRuntime,agentDir,await signedIn(),request,interaction);
if (request.listStorage) {
  const accounts=[...workspaces].map(([host,{volume}])=>({host,volume}));
  await modelRuntime.settleCredentialWrites();
  await Bun.write(Bun.stdout,JSON.stringify(accounts));
  process.exit(0);
}
if (request.listIntakeConnections) {
  const sources=intakeConnections(workspaces);
  await modelRuntime.settleCredentialWrites();
  await Bun.write(Bun.stdout,JSON.stringify(sources));
  process.exit(0);
}
if (request.gateway || request.listGateways) {
  const result = request.listGateways ? [...workspaces].map(([host,{services,managed}])=>({host,services,managed})) : workspaces;
  await modelRuntime.settleCredentialWrites();
  await writeResult(result);
  process.exit(0);
}
const catalog = modelRuntime.getModels().filter(model => model.baseUrl.startsWith("https://"));
if (!request.prompt) {
  const preferred = new Set([
    "anthropic/claude-opus-5-5", "anthropic/claude-sonnet-5-5", "anthropic/claude-haiku-5-5",
    "openai-codex/gpt-6.1-sol", "openai-codex/gpt-6.1-terra", "openai-codex/gpt-6-luna",
  ]);
  const keyProviders=[...new Set(catalog.map(model=>model.provider))].filter(id=>
    !workspaces.has(id) && id!=="openai-codex" && modelRuntime.getProvider(id)?.auth?.apiKey);
  const models=catalog.map(model => ({
    provider:model.provider, model:model.id, name:model.name, vision:model.input.includes("image"), levels:getSupportedThinkingLevels(model),
    defaultVisible:workspaces.has(model.provider) ? gatewayModelDefault(model.id) : preferred.has(`${model.provider}/${model.id}`),
  }));
  for (const {host,service,id,vision} of request.unityModels ?? []) {
    const [model]=gatewayModels(host,[{name:service,capabilities:{image_input:vision}}]);
    if (model) models.push({provider:"Pi",model:id,name:model.name,service,workspace:host,
      levels:getSupportedThinkingLevels(model),vision:model.input.includes("image")});
  }
  await writeResult({models,keyProviders,accounts:await signedIn()});
  process.exit(0);
}
let inference=modelRuntime;
if (request.key && isGateway(request.provider)) {
  inference=await ModelRuntime.create({modelsPath:null,allowModelNetwork:false});
  registerGatewayModels(inference,request.provider,[{name:request.model,capabilities:{image_input:request.unityVision}}],true);
}
const model = (inference===modelRuntime ? catalog : inference.getModels()).find(item => item.provider === request.provider && item.id === request.model);
if (!model || !request.key && !(await signedIn()).includes(request.provider)) {
  await writeResult(modelFailure(model ? "signIn" : "unavailable"));
  process.exit(0);
}
const settingsManager = SettingsManager.inMemory({
  retry:{enabled:false},
  ...(!request.stream && {compaction:{enabled:false}}),
});
const cwd = request.cwd ?? agentDir;
const resourceLoader = new DefaultResourceLoader({
  cwd, agentDir, settingsManager, noExtensions: true, noSkills: true,
  noPromptTemplates: true, noContextFiles: true, noThemes: true,
  systemPrompt: request.system ?? "You are a meeting assistant.",
});
await resourceLoader.reload();
if ((request.image || request.images?.length) && !model.input.includes("image")) throw new Error("Image input unavailable");
if (request.key) await inference.setRuntimeApiKey(model.provider, request.key);
let nextCall = 0;
function callTool(name,args,signal,review=false) {
  const id = ++nextCall;
  return new Promise((resolve,reject)=>{
    signal?.throwIfAborted();
    function cleanup() {
      process.off("message",receive);
      signal?.removeEventListener("abort",abort);
    }
    function abort() {
      cleanup();
      if (review==="page" && process.connected) process.send({id,name,review:"cancelPage"});
      reject(signal.reason);
    }
    function receive(reply) {
      if (reply?.id!==id) return;
      cleanup();
      if (review==="discover") resolve(Array.isArray(reply.names) ? reply.names : []);
      else if (review===true && !reply.allowed && reply.denial) reject(new Error(reply.denial));
      else resolve(review ? reply.allowed===true : {content:[{type:"text",text:reply.text}],details:{}});
    }
    process.on("message",receive);
    signal?.addEventListener("abort",abort,{once:true});
    try { process.send({id,name,args,review}); } catch (error) { cleanup(); reject(error); }
  });
}
const customTools = (request.tools ?? []).map(({name,description,inputSchema})=>({
  name,label:name,description,parameters:inputSchema,execute:(_,args,signal)=>callTool(name,args,signal),
}));
const external = request.external && await externalTools(request.external,workspaces,modelRuntime,agentDir,{
  filterTools:names=>callTool("tools/list",names,undefined,"discover"),
  review:(name,args,signal)=>callTool(name,args,signal,true),
  page:(name,args,signal)=>callTool(name,args,signal,"page"),
  observe:(name,read,signal)=>callTool(name,read,signal,"observe"),
});
let session, stopSteering, stopReviews;
try {
  if (external) customTools.push(...external.tools);
  const {sessionManager,restored} = restoreSession(request.piSession,cwd,model);
  ({session} = await createAgentSession({
    agentDir, cwd, modelRuntime:inference, model, settingsManager, resourceLoader, thinkingLevel: request.thinking,
    customTools, tools: customTools.map(tool=>tool.name), sessionManager,
  }));
  if (request.stream && request.steering) stopSteering = enableSteering(session,model);
  if (process.env.DAHLIA_PI_AUTO_REVIEW) stopReviews = enableReviews({session,modelRuntime,catalog,cwd,workspaces,restored});
  if (request.stream) session.subscribe(event => {
    if (event.type !== "message_update") return;
    const update = event.assistantMessageEvent;
    if (update.type === "text_delta") console.log(JSON.stringify({delta:update.delta}));
    if (request.thinkingLimit && update.type === "thinking_start") console.log(JSON.stringify({thinking:true}));
    if (request.thinkingLimit && update.type === "thinking_end") {
      const block=update.partial?.content?.[update.contentIndex];
      const summary=!block?.redacted && typeof update.content==="string" ? update.content.slice(0,request.thinkingLimit) : undefined;
      console.log(JSON.stringify({thinking:false,summary}));
    }
  });
  const images = (request.image ? [request.image] : request.images)?.map(data=>({type:"image",mimeType:"image/jpeg",data}));
  const result = await completePrompt(session,request,images);
  await writeResult(result);
} finally {
  try {
    stopReviews?.();
    stopSteering?.();
    session?.dispose();
  } finally {
    try { await external?.close(); }
    finally {
      if (process.connected) process.disconnect();
      await modelRuntime.settleCredentialWrites();
    }
  }
}
