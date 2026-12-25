import { ModelFailure, thinkingLevels, type Model } from "../contract/provider";
import type { Turn } from "../contract/provider";

type Row={model:string;displayName:string;hidden:boolean;inputModalities:string[];supportedReasoningEfforts:{reasoningEffort:string}[]};

async function* readLines(stdout:ReadableStream<Uint8Array>) {
  const reader=stdout.getReader();
  const decoder=new TextDecoder();
  let pending="";
  while (true) {
    const {value,done}=await reader.read();
    if (done) return;
    const lines=(pending+decoder.decode(value,{stream:true})).split("\n");
    pending=lines.pop()!;
    yield* lines;
  }
}

export async function codex(command:string, signal:AbortSignal, turn?:Turn,env?:NodeJS.ProcessEnv) {
  // Older servers may ignore isolatedDynamicTools and expose inherited tools.
  const version=Bun.spawn([command,"--version"],{cwd:"/",env,stdin:"ignore",stdout:"pipe",stderr:"ignore",signal});
  const match=/codex-cli (\d+)\.(\d+)/.exec(await new Response(version.stdout).text());
  if (await version.exited!==0 || !match || (+match[1]===0 && +match[2]<179)) throw new Error("Codex 0.179.0 以降が必要です。");
  const child=Bun.spawn([command,"app-server"],{cwd:"/",env,stdin:"pipe",stdout:"pipe",stderr:"ignore",signal});
  const lines=readLines(child.stdout);
  const failure=new Error("Codex のバージョンとログインを確認してください。");
  function send(value:object) {
    child.stdin.write(JSON.stringify(value)+"\n");
    return child.stdin.flush();
  }
  let id=0, answer="";
  async function receive() {
    const line=await lines.next();
    signal.throwIfAborted();
    if (line.done) throw failure;
    const message=JSON.parse(line.value);
    const {method,params}=message;
    if (method && message.id!=null) {
      if (method!=="item/tool/call" || params.namespace) {
        await send({id:message.id,error:{code:-32601,message:"Unsupported request"}});
      } else {
        const text=await turn?.execute(params.tool,params.arguments);
        await send({id:message.id,result:{success:text!==undefined,contentItems:[{type:"inputText",text:text ?? "Tool unavailable"}]}});
      }
    }
    if (method==="item/agentMessage/delta") turn?.delta?.(params.delta);
    if ((method==="item/started" || method==="item/completed") && params.item.type==="reasoning") {
      const {summary}=params.item;
      turn?.delta?.thinking?.(method==="item/started",Array.isArray(summary) ? summary.filter(line=>typeof line==="string").join("\n") : undefined);
    }
    if (method==="item/completed" && params.item.type==="agentMessage") answer=params.item.text;
    if (method==="turn/completed" && params.turn.status!=="completed") {
      const code=params.turn.error?.codexErrorInfo;
      if (["unauthorized","usageLimitExceeded","contextWindowExceeded","serverOverloaded","badRequest"].includes(code))
        throw new ModelFailure("Codex がリクエストを処理できませんでした。");
      throw failure;
    }
    return message;
  }
  async function request(method:string,params:object) {
    await send({id:++id,method,params});
    while (true) {
      const message=await receive();
      if (!message.method && message.id===id) {
        if (message.error) throw failure;
        return message.result;
      }
    }
  }
  try {
    await request("initialize",{clientInfo:{name:"dahlia",version:"1"},capabilities:{experimentalApi:true}});
    await send({method:"initialized"});
    if (!turn) {
      const models:Model[]=[];
      let cursor:string|undefined;
      do {
        const page=await request("model/list",{cursor});
        for (const row of page.data as Row[]) if (!row.hidden) models.push({
          provider:"Codex",model:row.model,name:row.displayName,vision:row.inputModalities.includes("image"),
          levels:thinkingLevels.filter(level=>row.supportedReasoningEfforts.some(item=>item.reasoningEffort===level)),
        });
        cursor=page.nextCursor;
      } while (cursor);
      return models;
    }
    const {model,thinking,system,prompt,tools}=turn.input;
    turn.check();
    const {thread}=await request("thread/start",{model,baseInstructions:system,ephemeral:true,isolatedDynamicTools:true,
      dynamicTools:tools?.definitions.map(tool=>({type:"function",...tool})) ?? [],environments:[],selectedCapabilityRoots:[],developerInstructions:"Use only the supplied tools."});
    turn.check();
    await request("turn/start",{threadId:thread.id,effort:thinking,input:[{type:"text",text:prompt,text_elements:[]},
      ...turn.images.map(data=>({type:"image",url:"data:image/jpeg;base64,"+data}))]});
    turn.input.onDispatch?.();
    while ((await receive()).method!=="turn/completed") continue;
    return answer;
  } finally {
    child.kill();
    await lines.return();
  }
}
