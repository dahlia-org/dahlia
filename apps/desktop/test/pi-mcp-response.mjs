const server="system.ai.google_drive";
const uri="fixture://notes/meeting";
const name="note.updated";
const calls=[];
let firstRead;

export function mcpReply({method,id,params}) {
  const reply=result=>Response.json({jsonrpc:"2.0",id,result});
  calls.push(method);
  switch (method) {
    case "initialize":
      if (!params.capabilities.elicitation?.url || params.capabilities.elicitation.form) break;
      return reply({protocolVersion:"2025-11-25",capabilities:{tools:{},resources:{}},serverInfo:{name:"fixture",version:"1"}});
    case "tools/list": return reply({tools:[{name:"write_note",inputSchema:{type:"object",properties:{}}}]});
    case "resources/list": return reply(params?.cursor==="page2" ? {resources:[{uri,name:"meeting"}]} : {resources:[],nextCursor:"page2"});
    case "resources/read":
      if (params.uri!==uri) break;
      if (firstRead===undefined) {
        firstRead=id;
        return Response.json({jsonrpc:"2.0",id,error:{code:-32042,message:"Approval needed",data:{
          elicitations:[{mode:"url",url:"https://fixture.example/allow",message:"Review access"}],
        }}});
      }
      if (id===firstRead) break;
      return reply({contents:[{uri,text:"meeting notes"}]});
    case "server/discover": return reply({capabilities:{extensions:{"io.modelcontextprotocol/events":{}}}});
    case "events/list": return reply({events:[{name}]});
    case "events/stream": return Response.json({jsonrpc:"2.0",id,error:{code:-32026,message:"Unsupported"}});
    case "events/poll":
      if (params.name!==name || params.cursor!=="prior" || params.arguments.uri!==uri) break;
      return reply({events:[{eventId:"note1",name,timestamp:"t",data:{text:"changed"}}],cursor:"next",nextPollMs:60000});
  }
  throw new Error(`Unexpected mock MCP request: ${method}`);
}

export function readerReply(messages,tools,chunk) {
  const results=messages.filter(item=>item.role==="tool");
  const index=results.length;
  const contents=results.map(({content})=>typeof content==="string" ? content : content.map(part=>part.text).join(""));
  const subscription_id=index>=5 ? JSON.parse(contents[4]).subscription_id : undefined;
  const steps=[
    ["list_mcp_resources",{server},"page2"],
    ["list_mcp_resources",{server,cursor:"page2"},uri],
    ["read_mcp_resource",{server,uri},"meeting notes"],
    ["list_mcp_events",{server},name],
    ["subscribe_mcp_events",{server,name,arguments:{uri},cursor:"prior"},"subscription_id"],
    ["read_mcp_events",{subscription_id,limit:1,wait_seconds:0},"changed"],
    ["unsubscribe_mcp_events",{subscription_id},'"cancelled":true'],
  ];
  const expected=new Set(["external_0","external_1",...steps.map(([tool])=>tool)]);
  if (tools.length!==expected.size || !tools.every(tool=>expected.has(tool.function.name))) throw new Error("Unexpected interactive toolset");
  if (index===6 && JSON.stringify(messages).includes("購読中に解除")) {
    if (!contents[5].includes("Service changed") || contents[5].includes("note1") || calls.at(-1)!=="events/poll") throw new Error("Revoked events reached the model");
    return [chunk({content:"接続が変わりました"}),chunk({},"stop")];
  }
  if (index && !contents[index-1].includes(steps[index-1][2])) throw new Error(`Unexpected MCP result ${index}: ${contents[index-1]}`);
  if (index===steps.length) {
    if (calls.join()!=="initialize,tools/list,resources/list,resources/list,resources/read,resources/read,server/discover,events/list,events/stream,events/poll") throw new Error(`Unexpected methods: ${calls}`);
    return [chunk({content:"更新を確認"}),chunk({},"stop")];
  }
  const [tool,args]=steps[index];
  return [chunk({role:"assistant",tool_calls:[{index:0,id:`mcp_${index}`,type:"function",function:{name:tool,arguments:JSON.stringify(args)}}]}),chunk({},"tool_calls")];
}
