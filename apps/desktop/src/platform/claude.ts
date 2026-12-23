import { createSdkMcpServer, query, type Options, type SDKUserMessage } from "@anthropic-ai/claude-agent-sdk";
import { CallToolRequestSchema, ListToolsRequestSchema } from "@modelcontextprotocol/sdk/types.js";
import { ModelFailure } from "../contract/provider";
import type { Turn } from "../contract/provider";

export async function claude(command:string,signal:AbortSignal,turn?:Turn,env?:NodeJS.ProcessEnv) {
  const abortController=new AbortController();
  const cancel=()=>abortController.abort();
  const options:Options={pathToClaudeCodeExecutable:command,cwd:"/",env,abortController,persistSession:false,
    tools:[],strictMcpConfig:true,settingSources:[],settings:{disableAllHooks:true},permissionMode:"dontAsk",includePartialMessages:true};
  const tools=turn?.input.tools;
  if (turn && tools?.definitions.length) {
    const server=createSdkMcpServer({name:"dahlia"});
    server.instance.server.registerCapabilities({tools:{}});
    server.instance.server.setRequestHandler(ListToolsRequestSchema,async()=>({tools:tools.definitions}));
    server.instance.server.setRequestHandler(CallToolRequestSchema,async({params})=>{
      const text=await turn.execute(params.name,params.arguments ?? {});
      return {isError:text===undefined,content:[{type:"text",text:text ?? "Tool unavailable"}]};
    });
    options.mcpServers={dahlia:server};
    options.allowedTools=tools.definitions.map(tool=>"mcp__dahlia__"+tool.name);
  }
  async function* messages():AsyncGenerator<SDKUserMessage> {
    if (!turn) return;
    turn.check();
    turn.input.onDispatch?.();
    yield {type:"user",parent_tool_use_id:null,session_id:"",message:{role:"user",content:[
      {type:"text",text:turn.input.prompt},...turn.images.map(data=>({type:"image",source:{type:"base64",media_type:"image/jpeg",data}} as const)),
    ]}};
  }
  if (turn) {
    const {model,system,thinking}=turn.input;
    options.model=model;
    options.systemPrompt=system;
    if (thinking && thinking!=="off" && thinking!=="minimal") options.effort=thinking;
  }
  signal.throwIfAborted();
  const session=query({prompt:messages(),options});
  signal.addEventListener("abort",cancel,{once:true});
  try {
    if (!turn) return (await session.supportedModels()).filter(row=>row.value).map(row=>({
      provider:"Claude",model:row.value,name:row.displayName,levels:row.supportedEffortLevels,vision:true,
    }));
    let modelError=false;
    for await (const event of session) {
      if (event.type==="assistant" && event.error && event.error!=="unknown") modelError=true;
      if (event.type==="stream_event" && event.event.type==="content_block_delta" && event.event.delta.type==="text_delta")
        turn.delta?.(event.event.delta.text);
      if (event.type==="result") {
        if (event.subtype==="success" && !event.is_error) return event.result;
        if (modelError) throw new ModelFailure("Claude のモデルとログインを確認してください。");
        break;
      }
    }
    throw new Error("Claude の実行を完了できませんでした。");
  } finally {
    signal.removeEventListener("abort",cancel);
    session.close();
  }
}
