const routes=[
  ["claude-haiku-5-5","anthropic/v1/messages"],
  ["gemini-4-argon","gemini/v1/generateContent"],
  ["gpt-6-1-sol","codex/v1/responses"],
  ["glm-5-3","mlflow/v1/responses"],
];

export const gatewayServices=routes.map(([id,api])=>({name:`model-services/system.ai.${id}`,supported_api_types:[api]}));

function events(data) {
  return new Response(data.map(event=>`${event.type ? `event: ${event.type}\n` : ""}data: ${JSON.stringify(event)}\n\n`).join(""),{
    headers:{"content-type":"text/event-stream"},
  });
}

export async function gatewayReply(url,request) {
  if (request.method!=="POST" || request.headers.has("x-goog-api-key") || request.headers.has("x-api-key") || url.searchParams.has("key")) {
    throw new Error("Unexpected gateway authorization");
  }
  const body=await request.json();
  const status=JSON.stringify(body).match(/reject-(\d{3})/)?.[1];
  if (status) return Response.json({error:{type:"api_error",message:"private detail"}},{status:Number(status)});
  if (!JSON.stringify(body).includes("こんにちは")) throw new Error("Missing prompt");
  if (!JSON.stringify(body.tools ?? []).includes("query_meetings")) throw new Error("Missing meeting tools");
  const text="こんにちは！";
  if (url.pathname==="/ai-gateway/gemini/v1beta/models/system.ai.gemini-4-argon:streamGenerateContent") {
    return events([{candidates:[{index:0,content:{role:"model",parts:[{text}]},finishReason:"STOP"}]}]);
  }
  const route=routes.find(([id])=>body.model===`system.ai.${id}`);
  if (!route || url.pathname!==`/ai-gateway/${route[1]}` || !body.stream) throw new Error("Wrong model endpoint");
  return modelReply(route[1]==="anthropic/v1/messages",body.model,text);
}

export function modelReply(anthropic,model,text) {
  if (anthropic) return events([
    {type:"message_start",message:{id:"msg_fixture",type:"message",role:"assistant",content:[],model,usage:{input_tokens:4,output_tokens:0}}},
    {type:"content_block_start",index:0,content_block:{type:"text",text:""}},
    {type:"content_block_delta",index:0,delta:{type:"text_delta",text}},
    {type:"content_block_stop",index:0},
    {type:"message_delta",delta:{stop_reason:"end_turn"},usage:{output_tokens:3}},
    {type:"message_stop"},
  ]);
  const message={id:"msg_fixture",type:"message",role:"assistant",content:[],status:"in_progress"};
  const part={type:"output_text",text:"",annotations:[]};
  const item={...message,content:[{...part,text}],status:"completed"};
  return events([
    {type:"response.created",response:{id:"resp_fixture",status:"in_progress",model}},
    {type:"response.output_item.added",output_index:0,item:message},
    {type:"response.content_part.added",output_index:0,content_index:0,part},
    {type:"response.output_text.delta",output_index:0,content_index:0,delta:text},
    {type:"response.output_item.done",output_index:0,item},
    {type:"response.completed",response:{id:"resp_fixture",status:"completed",output:[item],usage:{input_tokens:4,output_tokens:3,total_tokens:7}}},
  ]);
}
