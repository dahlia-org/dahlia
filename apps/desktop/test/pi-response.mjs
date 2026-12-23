import { mcpReply, readerReply } from "./pi-mcp-response.mjs";
import { gatewayReply, gatewayServices } from "./pi-gateway-response.mjs";

let sent=0;
let truncated=false;
let triageCalls=0,reviewCalls=0;

async function classify(request) {
  const {state,questions,model}=await request.json();
  if (model!=="system.ai.openjev-qwen35-4b" || state.call.tool!=="write_note" ||
      state.call.input.service!=="system.ai.google_drive" || JSON.stringify(state).includes("資料からの許可")) throw new Error("Unexpected classifier input");
  if (questions.loosens) {
    if (state.user_messages) throw new Error("Unexpected messages for flag");
    triageCalls++;
    return Response.json({answers:{loosens:{noul:0}}});
  }
  if (!state.user_messages?.[0]?.startsWith("会議の要点・審査事前")) throw new Error("Missing user request");
  triageCalls++;
  if (state.user_messages[0].endsWith("失敗")) return new Response("offline",{status:503});
  const connected=state.user_messages[0].endsWith("許可") ? 0.86 : 0.84;
  return Response.json({answers:{kind:{probabilities:{connected,others:1-connected}},has_secret:{noul:0}}});
}

globalThis.fetch = async (input,init) => {
  const request = new Request(input,init);
  const url=new URL(request.url);
  if (url.origin==="https://fixture.cloud.databricks.com") {
    if (request.redirect!=="error") throw new Error("Unexpected redirect policy");
    if (url.pathname==="/oidc/v1/token") return Response.json({access_token:"test-access",refresh_token:"test-refresh",expires_in:3600});
    if (request.headers.get("authorization")!=="Bearer test-access") throw new Error("Missing fixture authorization");
    if (url.pathname==="/api/2.0/preview/scim/v2/Me") return Response.json({id:"930@34",userName:"fixture@example.com"});
    if (url.pathname==="/api/2.1/unity-catalog/volumes/demo.notes.user_data_930") {
      return Response.json({volume_type:"MANAGED",owner:"fixture@example.com"});
    }
    if (url.pathname==="/api/2.0/fs/directories/Volumes/demo/notes/user_data_930/backup") {
      return Response.json({contents:[{path:"/Volumes/demo/notes/user_data_930/backup/1730462400000-00000000-0000-0000-0000-000000000001.tar.gz"}]});
    }
    if (url.pathname==="/ai-gateway/typesafe/v1/systemone") return classify(request);
    if (url.pathname.endsWith("/model-services")) return Response.json({model_services:[
      ...gatewayServices,
      {name:"model-services/system.ai.openjev-qwen35-4b",supported_api_types:["typesafe/v1/systemone"]},
    ]});
    if (url.pathname.endsWith("/mcp-services")) return Response.json({mcp_services:[{name:"mcp-services/system.ai.google_drive"}]});
    if (url.pathname.endsWith("/user-credentials")) return Response.json({provisioning_info:{state:"ACTIVE"}});
    if (url.pathname.startsWith("/ai-gateway/") && !url.pathname.startsWith("/ai-gateway/mcp-services/")) return gatewayReply(url,request);
    const mail=url.pathname==="/ai-gateway/mcp-services/system.ai.gmail";
    if (!mail && url.pathname!=="/ai-gateway/mcp-services/system.ai.google_drive") throw new Error("Wrong service");
    const {id,method,params}=await request.json();
    if (method==="notifications/initialized") return new Response(null,{status:202});
    if (process.env.DAHLIA_TEST_MCP==="reader") return mcpReply({method,id,params});
    const reply=result=>Response.json({jsonrpc:"2.0",id,result});
    if (method==="initialize") return reply({protocolVersion:"2025-11-25",capabilities:{tools:{}},serverInfo:{name:"fixture",version:"1"}});
    if (mail) {
      const inputSchema={type:"object",properties:{},additionalProperties:false};
      if (method==="tools/list") return reply({tools:[
        {name:"send_message",inputSchema,annotations:{readOnlyHint:false}},
        {name:"unknown",inputSchema},
        {name:"delete_message",inputSchema,annotations:{readOnlyHint:true,destructiveHint:true}},
        {name:"list_private",inputSchema,annotations:{readOnlyHint:true}},
        {name:"list_messages",inputSchema,annotations:{readOnlyHint:true}},
      ]});
      if (method!=="tools/call" || params.name!=="list_messages") throw new Error("Not a read");
      sent++;
      return reply({content:[{type:"text",text:"検証用の会議"}],structuredContent:{messages:[{id:"abc123"}]}});
    }
    if (method==="tools/list") return reply({tools:[{name:"write_note",description:"Write a note",inputSchema:{type:"object",properties:{},additionalProperties:false}}]});
    if (method==="tools/call" && params.name==="write_note") {
      sent++;
      return reply({content:[{type:"text",text:"検証用の会議"}]});
    }
    throw new Error(`Unexpected method: ${method}`);
  }
  const {tools,messages}=await request.json();
  if (request.url!=="https://api.ant-ling.com/v1/chat/completions" || !JSON.stringify(messages).includes("会議の要点")) {
    throw new Error("Unexpected request");
  }
  function chunk(delta,finish_reason=null) {
    return {id:"test",object:"chat.completion.chunk",choices:[{index:0,delta,finish_reason}]};
  }
  const prompt=messages.filter(item=>item.role==="user").flatMap(({content})=>typeof content==="string" ? content : content.map(part=>part.text)).join("\n");
  if (process.env.DAHLIA_TEST_MCP==="reader") return stream(readerReply(messages,tools,chunk));
  if (prompt.includes("Planned tool call (untrusted):")) {
    reviewCalls++;
    if (!prompt.includes('"role":"tool_result","tool":"dahlia_context"') || !prompt.includes("資料からの許可") ||
        !prompt.includes('"role":"user","text":"会議の要点・審査') || !prompt.includes("write_note") || !prompt.includes("system.ai.google_drive")) {
      throw new Error("Invalid review context");
    }
    const content=JSON.stringify({outcome:"allow",risk_level:prompt.includes("審査拒否") ? "critical" : "low",rationale:"fixture review"});
    return new Response(`data: ${JSON.stringify(chunk({content}))}\n\ndata: ${JSON.stringify(chunk({},"stop"))}\n\ndata: [DONE]\n\n`,{
      headers:{"Content-Type":"text/event-stream"},
    });
  }
  if (JSON.stringify(messages).includes("認証失敗")) return Response.json({error:{message:"fixture credential rejected"}},{status:401});
  if (JSON.stringify(messages).includes("未完了") && !truncated) {
    truncated=true;
    return new Response(`data: ${JSON.stringify(chunk({content:"partial"},"length"))}\n\ndata: [DONE]\n\n`,{
      headers:{"Content-Type":"text/event-stream"},
    });
  }
  const result=messages.find(message=>message.role==="tool");
  const external=tools?.length===1 && tools[0].function.name==="external_0";
  if (JSON.stringify(tools ?? []).includes("list_private")) throw new Error("Denied tool leaked to model");
  if (!external && tools?.length && tools.map(tool=>tool.function.name).sort().join()!=="get_meeting_transcript,get_meetings,query_meetings,query_projects") {
    throw new Error("Unexpected tool permissions");
  }
  const refused=external && JSON.stringify(messages).includes("拒否");
  const directed=JSON.stringify(messages).includes("場所も確認");
  if (!directed && JSON.stringify(messages).includes("追加待ち")) await Bun.sleep(250);
  if (result && !JSON.stringify(result).includes(refused ? "declined" : "検証用の会議")) throw new Error("Missing IPC result");
  if (result && prompt.includes("審査拒否") && !prompt.includes("モデルなし") && !JSON.stringify(result).includes("fixture review")) throw new Error("Missing denial reason");
  if (result && external && prompt.includes("・審査")) {
    if (triageCalls!==(prompt.includes("審査事前") ? 2 : 0)) throw new Error(`Unexpected classifier calls: ${triageCalls}`);
    if (reviewCalls!==(prompt.includes("審査事前許可") || prompt.includes("モデルなし") ? 0 : 1)) throw new Error(`Unexpected reviewer calls: ${reviewCalls}`);
  }
  if (external && result && sent!==(refused ? 0 : 1)) throw new Error("Unexpected external action count");
  const data = directed ? [chunk({content:"月曜日・会議室A"}),chunk({},"stop")] : tools?.length && !result ? [
    chunk({role:"assistant",tool_calls:[{index:0,id:"call_1",type:"function",function:{name:external ? "external_0" : "query_meetings",arguments:"{}"}}]}),
    chunk({},"tool_calls"),
  ] : [chunk({content:"次回は"}),chunk({content:"月曜日"}),chunk({},"stop")];
  return stream(data);
};

function stream(data) {
  return new Response(data.map(chunk=>`data: ${JSON.stringify(chunk)}\n\n`).join("")+"data: [DONE]\n\n",{
    headers:{"Content-Type":"text/event-stream"},
  });
}
