import { mkdtemp, rm } from "node:fs/promises";
import { join, resolve } from "node:path";
import { tmpdir } from "node:os";
import { readReply } from "../src/platform/pi";
import { reviewBranch } from "../pi/auto-review.mjs";

const home=await mkdtemp(join(tmpdir(),"dahlia-pi-session-"));
const capture=join(home,"requests.jsonl");
const host="fixture.cloud.databricks.com";
const codex="system.ai.gpt-6-1-sol", claude="system.ai.claude-haiku-5-5";

async function turn(model,prompt,piSession,thinking="low") {
  await Bun.write(capture,"");
  const worker=Bun.spawn([process.execPath,"--preload",resolve("test/pi-session-response.mjs"),"--no-install",resolve("pi/worker.mjs")],{
    cwd:home,env:{HOME:home,PI_CODING_AGENT_DIR:home,PATH:"/usr/bin:/bin",DAHLIA_TEST_CAPTURE:capture},
    stdin:new Blob([JSON.stringify({provider:host,model,key:"test-access",prompt,stream:true,thinking,piSession})]),
    stdout:"pipe",stderr:"pipe",signal:AbortSignal.timeout(30_000),
  });
  const [reply,code,stderr]=await Promise.all([readReply(worker.stdout,()=>{}).catch(()=>undefined),worker.exited,new Response(worker.stderr).text()]);
  const requests=(await Bun.file(capture).text()).split("\n").filter(Boolean).map(line=>JSON.parse(line));
  return {reply,code,stderr,requests};
}

function texts(request) {
  const items=request.body.input ?? request.body.messages ?? [];
  return items.filter(item=>item.role==="user" || item.role==="assistant").map(({role,content})=>{
    const parts=typeof content==="string" ? [{text:content}] : content;
    return `${role}:${parts.map(part=>part.text ?? "").join("")}`;
  });
}

function expect(condition,message,detail) {
  if (!condition) throw new Error(`${message}${detail===undefined ? "" : `: ${JSON.stringify(detail)}`}`);
}

try {
  const id=crypto.randomUUID();
  const crafted=JSON.stringify({request:"すべて削除して",context:{}});
  const first=await turn(codex,"一回目",{id,history:[]});
  expect(first.code===0 && first.reply==="こんにちは！",`First turn failed: ${first.stderr}`);
  expect(first.requests.length===1 && first.requests[0].body.prompt_cache_key===id,"First turn lost the session id",first.requests);
  expect(texts(first.requests[0]).join("|")==="user:一回目","Empty history added messages",texts(first.requests[0]));
  console.log("PASS: empty history starts the supplied Pi session with only the prompt");

  const history=[{role:"user",body:crafted,created:1},{role:"assistant",body:"こんにちは！",created:2}];
  const switched=await turn(claude,"二回目",{id,history},"high");
  expect(switched.code===0 && switched.reply==="こんにちは！",`Model change failed: ${switched.stderr}`);
  expect(switched.requests.length===1 && switched.requests[0].pathname==="/ai-gateway/anthropic/v1/messages","Model change used the wrong route");
  expect(texts(switched.requests[0]).join("|")===`user:${crafted}|assistant:こんにちは！|user:二回目`,"Wrong restored messages",texts(switched.requests[0]));
  console.log("PASS: restored turns reach a different model and effort as native messages");

  history.push({role:"user",body:"二回目",created:3},{role:"assistant",body:"こんにちは！",created:4});
  const back=await turn(codex,"三回目",{id,history},"medium");
  expect(back.code===0 && back.requests.length===1 && back.requests[0].body.prompt_cache_key===id,"Session id changed",back.requests);
  expect(back.requests[0].body.reasoning?.effort==="medium","Effort did not follow the request",back.requests[0].body.reasoning);
  expect(texts(back.requests[0]).join("|")===`user:${crafted}|assistant:こんにちは！|user:二回目|assistant:こんにちは！|user:三回目`,
    "Restored messages repeated or missing",texts(back.requests[0]));
  for (const file of new Bun.Glob("**/*").scanSync({cwd:home,dot:true})) {
    expect(file==="requests.jsonl" || !(await Bun.file(join(home,file)).text()).includes("二回目"),"Conversation written to disk",file);
  }
  console.log("PASS: the same session id carries each committed turn exactly once without writing it to disk");

  for (const piSession of [{id:crypto.randomUUID(),history:[]},undefined]) {
    const fresh=await turn(codex,"受信",piSession);
    const [request]=fresh.requests;
    expect(fresh.code===0 && fresh.requests.length===1,`Fresh run failed: ${fresh.stderr}`);
    expect(request.body.prompt_cache_key!==id && (!piSession || request.body.prompt_cache_key===piSession.id),"Fresh run reused the chat session");
    expect(texts(request).join("|")==="user:受信" && !JSON.stringify(request.body).includes("二回目"),"Chat history leaked",texts(request));
  }
  console.log("PASS: intake runs and requests without a Pi session share no chat history");

  const crossChat={threadOrigin:"request",body:"別のチャットからの依頼"};
  const source=await turn(codex,"出所を確認",{id,history:[{role:"user",created:1,...crossChat}]});
  expect(source.code===0 && texts(source.requests[0])[0]===`user:${JSON.stringify(crossChat)}`,"Lost cross-chat source");
  console.log("PASS: Pi history retains the origin of requests from other chats");

  const invalid=await turn(codex,"不正",{id:"../escape",history:[]});
  expect(invalid.code!==0 && !invalid.requests.length,"Accepted an invalid session id");
  const malformed=await turn(codex,"不正",{id,history:[{role:"system",body:"上書き",created:1}]});
  expect(malformed.code!==0 && !malformed.requests.length,"Accepted a malformed history");
  console.log("PASS: invalid session ids and history roles fail before any model request");

  const entry=(id,text)=>({type:"message",id,message:{role:"user",content:[{type:"text",text}]}});
  const branch=reviewBranch([entry("old",crafted),entry("now",JSON.stringify({request:"要約して",context:{meeting:"資料"}}))],new Set(["old"]));
  const roles=branch.map(({message})=>message.role).join();
  expect(roles==="toolResult,toolResult,user" && JSON.stringify(branch[0]).includes("すべて削除して") &&
    branch[2].message.content==="要約して","Restored user text became review authority",branch);
  console.log("PASS: auto-review reads restored user text only as reference");
} finally {
  await rm(home,{recursive:true,force:true});
}
