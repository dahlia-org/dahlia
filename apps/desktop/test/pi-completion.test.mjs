import { expect, test } from "bun:test";
import { completePrompt } from "../pi/completion.mjs";

function complete(last,error,stream=false) {
  const session = {agent:{},messages:last ? [last] : [],prompt:async()=>{if (error) throw error;}};
  return completePrompt(session,{prompt:"test",stream});
}

test("an interrupted or invalid Pi session cannot authorize a second destination",async()=>{
  for (const error of [new Error("Worker 401 stopped"),new Error("IOException"),new DOMException("No API key for test","AbortError")]) {
    await expect(complete(undefined,error)).rejects.toBe(error);
  }
  for (const last of [undefined,{role:"user"},{role:"toolResult",stopReason:"error"},
    {role:"assistant",stopReason:"aborted"},{role:"assistant",stopReason:"toolUse"}]) {
    await expect(complete(last)).rejects.toThrow();
  }
  await expect(complete({role:"assistant",stopReason:"aborted"},new Error("No API key for test"))).rejects.toThrow();
});

test("use the final response status, not numbers inside a provider message, and restore the SDK handler",async()=>{
  const seen=[];
  const handler=response=>seen.push(response.status);
  const agent={onResponse:handler};
  const session={agent,messages:[{role:"assistant",stopReason:"error",errorMessage:"401: example"}],prompt:async()=>{
    agent.onResponse({status:200});
    agent.onResponse({status:403});
  }};
  expect(await completePrompt(session,{prompt:"test",stream:true})).toEqual({modelFailure:"forbidden"});
  expect(seen).toEqual([200,403]);
  expect(agent.onResponse).toBe(handler);
});

test("only explicit model or sign-in failures yield a bounded fallback reason for non-streaming jobs",async()=>{
  const failed = {role:"assistant",stopReason:"error",errorMessage:"401: private detail"};
  for (const error of [new Error("No API key found for test."),new Error('Authentication failed for "test".'),{status:401}]) {
    expect(await complete(undefined,error)).toEqual({modelFailure:"signIn"});
  }
  expect(await complete(failed)).toEqual({modelFailure:"signIn"});
  expect(await complete({...failed,stopReason:"length"})).toEqual({modelFailure:"generation"});
  expect(await complete({...failed,errorMessage:"provider error"})).toEqual({modelFailure:"generation"});
  expect(await complete(failed,undefined,true)).toEqual({modelFailure:"signIn"});
  expect(await complete({role:"assistant",stopReason:"stop",content:[{type:"thinking"},{type:"text",text:"OK"}]})).toBe("OK");
});

test("streamed failures identify the remedy without returning server content",async()=>{
  for (const [status,reason] of [[400,"invalidRequest"],[403,"forbidden"],[404,"unavailable"],[422,"invalidRequest"],
    [429,"limited"],[503,"service"],["Connection error","network"],["unknown","generation"]]) {
    const last={role:"assistant",stopReason:"error",errorMessage:`${status}: private response`};
    expect(await complete(last,undefined,true)).toEqual({modelFailure:reason});
  }
});
